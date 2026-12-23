import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import GalleryModel
import ImageIO

/// Applies an edit's steps with Core Image. The editor, the comparisons and the
/// library's own thumbnails all go through here, so they look the same.
enum Renderer {
    /// Many threads can draw with one context at a time.
    private struct Shared: @unchecked Sendable { let context = CIContext(options: [.cacheIntermediates: false]) }
    private static let shared = Shared()
    private static var context: CIContext { shared.context }

    static let jpeg: PictureRenderer = { base, steps, longestSide in
        guard let image = Renderer.image(from: base) else { throw LibraryError.failed("This picture can’t be read.") }
        let result = apply(steps, to: image, longestSide: longestSide)
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        let space = colorSpace(for: image)
        guard let data = context.jpegRepresentation(of: result, colorSpace: space, options: [quality: 0.85]) else {
            throw LibraryError.failed("This edit can’t be drawn.")
        }
        return data
    }

    /// The picture the right way up, with its corner at zero.
    static func image(from data: Data) -> CIImage? {
        CIImage(data: data, options: [.applyOrientationProperty: true])?.atOrigin
    }

    static func bitmap(_ steps: EditSteps, of image: CIImage, longestSide: Int) -> Bitmap? {
        let result = apply(steps, to: image, longestSide: longestSide)
        return context.createCGImage(result, from: result.extent, format: .RGBA8, colorSpace: colorSpace(for: image))
            .map { Bitmap(image: $0) }
    }

    /// The picture's own, so that strong colors stay. In gray, a picture would
    /// lose what the steps color.
    private static func colorSpace(for image: CIImage) -> CGColorSpace {
        let own = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        return own ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }

    static func apply(_ steps: EditSteps, to image: CIImage, longestSide: Int) -> CIImage {
        var result = image
        if let angle = steps.angle { result = turn(result, angle) }
        if let crop = steps.crop { result = self.crop(result, crop) }
        result = shrink(result, to: longestSide)
        let extent = result.extent
        if let light = steps.light { result = self.light(result, light) }
        if let color = steps.color { result = self.color(result, color) }
        if let mono = steps.mono { result = saturate(result, 1 - mono.strength) }
        return result.cropped(to: extent)
    }

    private static func turn(_ image: CIImage, _ angle: EditSteps.Angle) -> CIImage {
        let orientation: CGImagePropertyOrientation =
            switch ((angle.turns % 4) + 4) % 4 {
            case 1: .right
            case 2: .down
            case 3: .left
            default: .up
            }
        let turned = image.oriented(orientation).atOrigin
        guard angle.degrees != 0 else { return turned }
        // Straightens about the middle and enlarges just enough to leave no
        // empty corners. Core Image counts angles the other way around.
        let radians = -angle.degrees * .pi / 180
        let size = turned.extent.size
        let sine = abs(sin(radians))
        let scale = abs(cos(radians)) + sine * max(size.width / size.height, size.height / size.width)
        let transform = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
            .rotated(by: radians)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -size.width / 2, y: -size.height / 2)
        return turned.transformed(by: transform).cropped(to: turned.extent)
    }

    private static func crop(_ image: CIImage, _ crop: EditSteps.Crop) -> CIImage {
        let size = image.extent.size
        // Core Image counts from the bottom, a crop from the top.
        let rect = CGRect(
            x: crop.x * size.width, y: (1 - crop.y - crop.height) * size.height,
            width: crop.width * size.width, height: crop.height * size.height
        ).integral.intersection(image.extent)
        return rect.width >= 1 && rect.height >= 1 ? image.cropped(to: rect).atOrigin : image
    }

    private static func shrink(_ image: CIImage, to longestSide: Int) -> CIImage {
        let longest = max(image.extent.width, image.extent.height)
        guard longest > CGFloat(longestSide) else { return image }
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = image.clampedToExtent()
        filter.scale = Float(CGFloat(longestSide) / longest)
        filter.aspectRatio = 1
        let scale = CGFloat(longestSide) / longest
        let rect = CGRect(
            x: 0, y: 0, width: max(1, (image.extent.width * scale).rounded()),
            height: max(1, (image.extent.height * scale).rounded()))
        return (filter.outputImage ?? image).cropped(to: rect)
    }

    private static func light(_ image: CIImage, _ light: EditSteps.Light) -> CIImage {
        var result = image
        if light.exposure != 0 {
            let filter = CIFilter.exposureAdjust()
            filter.inputImage = result
            filter.ev = Float(light.exposure * 2)
            result = filter.outputImage ?? result
        }
        if light.contrast != 0 {
            let filter = CIFilter.colorControls()
            filter.inputImage = result
            filter.contrast = Float(1 + light.contrast * 0.5)
            filter.saturation = 1
            filter.brightness = 0
            result = filter.outputImage ?? result
        }
        if light.highlights != 0 || light.shadows != 0 {
            let filter = CIFilter.toneCurve()
            filter.inputImage = result
            filter.point0 = CGPoint(x: 0, y: 0)
            filter.point1 = CGPoint(x: 0.25, y: 0.25 + light.shadows * 0.12)
            filter.point2 = CGPoint(x: 0.5, y: 0.5)
            filter.point3 = CGPoint(x: 0.75, y: 0.75 + light.highlights * 0.12)
            filter.point4 = CGPoint(x: 1, y: 1)
            result = filter.outputImage ?? result
        }
        return result
    }

    private static func color(_ image: CIImage, _ color: EditSteps.Color) -> CIImage {
        var result = image
        if color.warmth != 0 {
            let filter = CIFilter.colorMatrix()
            filter.inputImage = result
            filter.rVector = CIVector(x: 1 + color.warmth * 0.18, y: 0, z: 0, w: 0)
            filter.gVector = CIVector(x: 0, y: 1 + color.warmth * 0.03, z: 0, w: 0)
            filter.bVector = CIVector(x: 0, y: 0, z: 1 - color.warmth * 0.22, w: 0)
            filter.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
            filter.biasVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            result = filter.outputImage ?? result
        }
        return color.saturation == 0 ? result : saturate(result, 1 + color.saturation)
    }

    private static func saturate(_ image: CIImage, _ amount: Double) -> CIImage {
        let filter = CIFilter.colorControls()
        filter.inputImage = image
        filter.saturation = Float(max(0, amount))
        filter.contrast = 1
        filter.brightness = 0
        return filter.outputImage ?? image
    }
}

extension CIImage {
    fileprivate var atOrigin: CIImage {
        extent.origin == .zero
            ? self : transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
    }
}
