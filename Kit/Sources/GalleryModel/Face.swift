import Foundation

/// A face on a photo, found by the app or marked by the person.
public struct Face: Identifiable, Hashable, Sendable {
    /// Only unique within its photo.
    public let id: String
    public var area: FaceArea
    public var person: EntityID?
    /// Whether the app gave it its name, and nobody has said yes to it.
    public var isGuess: Bool

    public init(id: String, area: FaceArea, person: EntityID? = nil, isGuess: Bool = false) {
        self.id = id
        self.area = area
        self.person = person
        self.isGuess = isGuess
    }

    /// The ID for a face that the person marks.
    public static func newID() -> String { String(UUID().uuidString.lowercased().prefix(8)) }
}

/// One face on one photo.
public struct FaceRef: Hashable, Sendable {
    public var photo: EntityID
    public var face: Face.ID

    public init(photo: EntityID, face: Face.ID) {
        self.photo = photo
        self.face = face
    }
}

/// Faces without a name that look like one person.
public struct FaceGroup: Identifiable, Hashable, Sendable {
    public var id: FaceRef
    /// Those that look most like the others first.
    public var faces: [FaceRef]
    /// Who it may be.
    public var likely: EntityID?

    public init(id: FaceRef, faces: [FaceRef], likely: EntityID? = nil) {
        self.id = id
        self.faces = faces
        self.likely = likely
    }
}

/// How the app finds faces itself.
public struct FaceFinding: Hashable, Sendable {
    /// The person's choice, for the whole library. Nil until they're asked.
    public var isOn: Bool?
    /// The photos it still has to look at.
    public var waiting: Int
    /// Whether this device can look at all.
    public var isPossible: Bool
    /// How far it is, while it looks at photos that were here before.
    public var progress: LookProgress?

    public init(isOn: Bool? = nil, waiting: Int = 0, isPossible: Bool = false, progress: LookProgress? = nil) {
        self.isOn = isOn
        self.waiting = waiting
        self.isPossible = isPossible
        self.progress = progress
    }
}

/// Who is on a photo: someone the library knows, or someone new.
public enum PersonChoice: Hashable, Sendable {
    case known(EntityID)
    /// The person's app picks the ID with `Person.newID()`.
    case new(id: EntityID, name: String, contact: ContactLink? = nil)
}

/// A part of a picture, as fractions of its size from its top left. A face's
/// area is one of the original the right way up, whatever version is shown.
public struct FaceArea: Hashable, Sendable {
    public var x, y, width, height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    /// The part of it that's in the picture. Nil when there's nothing.
    public var inside: FaceArea? {
        let left = max(0, x), top = max(0, y), right = min(1, x + width), bottom = min(1, y + height)
        return right > left && bottom > top ? FaceArea(x: left, y: top, width: right - left, height: bottom - top) : nil
    }

    /// What two areas have in common, as a part of what they cover together: 0 to 1.
    public func overlap(with other: FaceArea) -> Double {
        let wide = min(x + width, other.x + other.width) - max(x, other.x)
        let high = min(y + height, other.y + other.height) - max(y, other.y)
        guard wide > 0, high > 0 else { return 0 }
        let common = wide * high
        return common / (width * height + other.width * other.height - common)
    }

    /// A square around a face with some room, for a portrait. It stays in the
    /// picture, so a face near the edge isn't in its middle.
    ///
    /// - Parameters:
    ///   - aspect: the picture's width divided by its height.
    ///   - hasText: whether a text covers its lower part. Then the face is
    ///     smaller and higher up.
    public func portrait(aspect: Double, hasText: Bool = false) -> FaceArea {
        // In units of the picture's height.
        let side = min(max(width * aspect, height) * (hasText ? 1.8 : 1.6), aspect, 1)
        let wide = side / aspect
        let midY = hasText ? midY + side * 0.17 : midY
        return FaceArea(x: min(max(midX - wide / 2, 0), 1 - wide), y: min(max(midY - side / 2, 0), 1 - side), width: wide, height: side)
    }
}

/// How a version shows its original: turned, straightened and cropped. It
/// finds the place of a face in the version, and the other way around.
public struct PictureFrame: Hashable, Sendable {
    /// The version's width divided by its height.
    public let aspect: Double
    private let turns: Int
    private let radians: Double
    private let crop: EditSteps.Crop
    /// The width of the turned picture divided by its height, before the crop.
    private let turned: Double
    /// How much straightening enlarges it, to leave no empty corners.
    private let scale: Double

    public init(width: Int, height: Int, steps: EditSteps = EditSteps()) {
        turns = (((steps.angle?.turns ?? 0) % 4) + 4) % 4
        radians = (steps.angle?.degrees ?? 0) * .pi / 180
        crop = steps.crop ?? EditSteps.Crop(x: 0, y: 0, width: 1, height: 1)
        let original = Double(width) / Double(height)
        turned = turns % 2 == 0 ? original : 1 / original
        scale = abs(cos(radians)) + abs(sin(radians)) * max(turned, 1 / turned)
        aspect = turned * crop.width / crop.height
    }

    /// Where an area of the original is in this version. Nil when its middle is cut off.
    public func shown(_ area: FaceArea) -> FaceArea? {
        let (x, y): (Double, Double) =
            switch turns {
            case 1: (1 - area.midY, area.midX)
            case 2: (1 - area.midX, 1 - area.midY)
            case 3: (area.midY, 1 - area.midX)
            default: (area.midX, area.midY)
            }
        let straight = rotate(x, y, by: radians, scale: scale)
        let middle = ((straight.x - crop.x) / crop.width, (straight.y - crop.y) / crop.height)
        guard (0...1).contains(middle.0), (0...1).contains(middle.1) else { return nil }
        let size = turns % 2 == 0 ? (area.width, area.height) : (area.height, area.width)
        let width = size.0 * scale / crop.width, height = size.1 * scale / crop.height
        return FaceArea(x: middle.0 - width / 2, y: middle.1 - height / 2, width: width, height: height)
    }

    /// The area of the original that's at a place in this version.
    public func original(_ area: FaceArea) -> FaceArea {
        let straight = (area.midX * crop.width + crop.x, area.midY * crop.height + crop.y)
        let (x, y) = rotate(straight.0, straight.1, by: -radians, scale: 1 / scale)
        let middle: (Double, Double) =
            switch turns {
            case 1: (y, 1 - x)
            case 2: (1 - x, 1 - y)
            case 3: (1 - y, x)
            default: (x, y)
            }
        let wide = area.width * crop.width / scale, high = area.height * crop.height / scale
        let size = turns % 2 == 0 ? (wide, high) : (high, wide)
        return FaceArea(x: middle.0 - size.0 / 2, y: middle.1 - size.1 / 2, width: size.0, height: size.1)
    }

    /// Clockwise about the middle of the turned picture.
    private func rotate(_ x: Double, _ y: Double, by radians: Double, scale: Double) -> (x: Double, y: Double) {
        // In units of the picture's height, where both directions are alike.
        let right = (x - 0.5) * turned, down = y - 0.5
        let sine = sin(radians) * scale, cosine = cos(radians) * scale
        return ((right * cosine - down * sine) / turned + 0.5, right * sine + down * cosine + 0.5)
    }
}

extension Photo {
    /// How the shown version shows the original. Nil when nobody knows: a
    /// finished picture from another app doesn't say what was done to it.
    public var frame: PictureFrame? {
        guard width > 0, height > 0 else { return nil }
        guard let shown else { return PictureFrame(width: width, height: height) }
        guard let steps = shown.steps, shown.base == nil else { return nil }
        return PictureFrame(width: width, height: height, steps: steps)
    }
}
