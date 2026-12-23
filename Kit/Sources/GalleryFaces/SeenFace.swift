/// A face in a picture, in pixels.
struct SeenFace: Hashable, Sendable {
    var x, y, width, height: Double
    /// From 0 to 1.
    var confidence: Double
    /// The eye, the tip of the nose and the corner of the mouth, first those
    /// on the picture's left: eye, eye, nose, mouth, mouth.
    var points: [Point]

    init(x: Double, y: Double, width: Double, height: Double, confidence: Double, points: [Point]) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.confidence = confidence
        self.points = points
    }

    /// What two faces have in common, as a part of what they cover together.
    func overlap(_ other: SeenFace) -> Double {
        let wide = min(x + width, other.x + other.width) - max(x, other.x)
        let high = min(y + height, other.y + other.height) - max(y, other.y)
        guard wide > 0, high > 0 else { return 0 }
        return wide * high / (width * height + other.width * other.height - wide * high)
    }

    /// Below that, YuNet sees faces in clouds and leaves.
    static let leastConfidence = 0.7

    /// Whether it's more than somebody far in the background.
    func isLargeEnough(in picture: Pixels) -> Bool { max(width, height) >= 0.02 * Double(max(picture.width, picture.height)) }

    /// Whether there's enough of it to tell who it is.
    var isClear: Bool { min(width, height) >= 32 && confidence >= 0.8 }

    /// Where these models want the five points, in a picture of 112 by 112.
    static let places = [
        Point(38.2946, 51.6963), Point(73.5318, 51.5014), Point(56.0252, 71.7366), Point(41.5493, 92.3655), Point(70.7299, 92.2041),
    ]

    /// The face level and in the middle, 112 by 112, as the models want it.
    func straight(in picture: Pixels) -> Pixels? {
        Similarity(from: points, to: Self.places).map { picture.drawn($0, width: 112, height: 112) }
    }
}
