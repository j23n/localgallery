import Foundation

/// The part of a picture that fills a widget.
public struct WidgetCrop: Hashable, Sendable {
    /// WidgetKit draws nothing when a picture has more pixels. The number
    /// isn't documented; it's from the error message of a small iPhone.
    public static let mostPixels = 700_000.0

    /// The longest side to shrink the whole picture to first.
    public var longestSide: Int
    /// What to cut out of it then, from the top left.
    public var x, y, width, height: Int

    /// - Parameters:
    ///   - picture: the picture's size in pixels.
    ///   - widget: the widget's size in pixels.
    public init(picture: (width: Int, height: Int), widget: (width: Double, height: Double)) {
        let picture = (width: Double(max(1, picture.width)), height: Double(max(1, picture.height)))
        var goal = (width: max(1, widget.width), height: max(1, widget.height))
        let tooMany = (goal.width * goal.height / Self.mostPixels).squareRoot()
        if tooMany > 1 { goal = (goal.width / tooMany, goal.height / tooMany) }
        // A small picture isn't enlarged; the widget does that.
        let scale = min(1, max(goal.width / picture.width, goal.height / picture.height))
        let shrunk = (width: (picture.width * scale).rounded(), height: (picture.height * scale).rounded())
        longestSide = max(1, Int(max(shrunk.width, shrunk.height)))
        let fit = min(shrunk.width / goal.width, shrunk.height / goal.height)
        width = min(Int(shrunk.width), max(1, Int(goal.width * fit)))
        height = min(Int(shrunk.height), max(1, Int(goal.height * fit)))
        x = (Int(shrunk.width) - width) / 2
        // Faces are more often in the upper half.
        y = Int(Double(Int(shrunk.height) - height) * 0.35)
    }
}
