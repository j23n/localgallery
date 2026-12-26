import CoreGraphics
import CoreText
import Foundation
import GalleryModel
import GalleryPlaces
import SwiftUI

/// A spot on a map with the picture that stands for it.
struct MapPin: Equatable, Identifiable {
    var spot: PhotoSpot
    var picture: PictureKey

    var id: EntityID { spot.id }

    /// Nil when its newest photo isn't there anymore.
    init?(_ spot: PhotoSpot, _ photos: [EntityID: Photo]) {
        guard let photo = photos[spot.id] else { return nil }
        self.spot = spot
        picture = PictureKey(photo, size: .thumb)
    }
}

/// Draws a pin as one picture: the newest photo of a spot in a white frame, and
/// how many there are. A map moves many of them at once, and single views with
/// a shadow and a round shape each make it stutter.
enum PinPicture {
    /// The least distance between two pins, in points.
    static let distance = 72.0
    /// The size of the picture. The pin is in the middle, with room around it
    /// for the number and the shadow.
    static let side: CGFloat = 80

    private static let pin = CGRect(x: 10, y: 10, width: 60, height: 60)

    /// Shows a gray pin while the photo isn't there yet, unless there's a pin already.
    @MainActor static func load(
        _ pin: MapPin, from pictures: PictureCache, scale: CGFloat, isEmpty: Bool, show: (Bitmap) -> Void
    ) async {
        let count = pin.spot.photos.count
        if isEmpty, pictures.cached(pin.picture) == nil {
            let gray = await drawn(nil, count: count, scale: scale)
            if let gray, !Task.isCancelled { show(gray) }
        }
        guard let photo = try? await pictures.bitmap(pin.picture) else { return }
        let picture = await drawn(photo, count: count, scale: scale)
        if let picture, !Task.isCancelled { show(picture) }
    }

    /// Off the main actor.
    private static func drawn(_ photo: Bitmap?, count: Int, scale: CGFloat) async -> Bitmap? {
        draw(photo, count: count, scale: scale)
    }

    static func draw(_ photo: Bitmap?, count: Int, scale: CGFloat) -> Bitmap? {
        guard let context = CGContext.picture(width: side, height: side, scale: scale) else { return nil }
        context.saveGState()
        // A shadow doesn't scale with the rest.
        context.setShadow(
            offset: CGSize(width: 0, height: -scale), blur: 6 * scale, color: CGColor(gray: 0, alpha: 0.35))
        context.fill(pin, radius: 12, .white)
        context.restoreGState()

        let inner = pin.insetBy(dx: 3, dy: 3)
        context.saveGState()
        context.fill(inner, radius: 9, Design.grouped)
        if let image = photo?.image {
            context.addPath(CGPath(roundedRect: inner, cornerWidth: 9, cornerHeight: 9, transform: nil))
            context.clip()
            context.interpolationQuality = .high
            let width = CGFloat(image.width), height = CGFloat(image.height)
            let filling = max(inner.width / width, inner.height / height)
            let size = CGSize(width: width * filling, height: height * filling)
            context.draw(
                image,
                in: CGRect(
                    x: inner.midX - size.width / 2, y: inner.midY - size.height / 2, width: size.width,
                    height: size.height))
        }
        context.restoreGState()

        if count > 1 { write(count, in: context) }
        return context.makeImage().map { Bitmap(image: $0) }
    }

    /// At the upper right corner. A long number grows to the left.
    private static func write(_ count: Int, in context: CGContext) {
        guard let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, 11, nil) else { return }
        let text = NSAttributedString(
            string: count.formatted(.number.notation(.compactName)),
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): Design.ink.fixed,
            ])
        let line = CTLineCreateWithAttributedString(text)
        let length = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let width = max(20, length + 12)
        let badge = CGRect(x: pin.maxX + 8 - width, y: pin.maxY - 12, width: width, height: 20)
        context.fill(badge, radius: 10, Design.accent)
        context.textPosition = CGPoint(x: badge.midX - length / 2, y: badge.midY - CTFontGetCapHeight(font) / 2)
        CTLineDraw(line, context)
    }
}

/// Draws the part of the world in a frame, with coasts and borders.
enum WorldPicture {
    /// Off the main actor.
    static func drawn(_ frame: MapFrame, scale: CGFloat) async -> Bitmap? { draw(frame, scale: scale) }

    static func draw(_ frame: MapFrame, scale: CGFloat) -> Bitmap? {
        guard let context = CGContext.picture(width: frame.width, height: frame.height, scale: scale) else { return nil }
        context.setFillColor(Design.sea.fixed)
        context.fill(CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        // North is up.
        context.translateBy(x: 0, y: frame.height)
        context.scaleBy(x: 1, y: -1)
        context.setLineJoin(.round)

        let lines = CGMutablePath()
        for line in WorldOutline.shared.lines(in: frame) {
            lines.addLines(between: line)
            lines.closeSubpath()
        }
        context.addPath(lines)
        context.setStrokeColor(Design.coast.opacity(0.55).fixed)
        context.setLineWidth(2.6)
        context.strokePath()
        // Over the inner half of the coasts, which leaves the borders thin.
        context.addPath(lines)
        context.setFillColor(Design.land.fixed)
        context.setLineWidth(0.9)
        context.drawPath(using: .fillStroke)
        return context.makeImage().map { Bitmap(image: $0) }
    }
}

extension CGContext {
    /// For a picture of this size in points.
    fileprivate static func picture(width: CGFloat, height: CGFloat, scale: CGFloat) -> CGContext? {
        let context = CGContext(
            data: nil, width: Int((width * scale).rounded(.up)), height: Int((height * scale).rounded(.up)),
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.scaleBy(x: scale, y: scale)
        return context
    }

    fileprivate func fill(_ rect: CGRect, radius: CGFloat, _ color: Color) {
        setFillColor(color.fixed)
        addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        fillPath()
    }
}

extension Color {
    /// The palette is the same everywhere.
    fileprivate var fixed: CGColor { resolve(in: EnvironmentValues()).cgColor }
}
