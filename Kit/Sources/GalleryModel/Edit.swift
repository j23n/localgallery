import Foundation

/// One saved version of a photo.
public struct PhotoEdit: Identifiable, Hashable, Codable, Sendable {
    /// Stands for the original among a review's options. It's no entry in `Photo.edits`.
    public static let original: EditID = "original"

    public let id: EditID
    /// Nil for a finished picture from another app, which has no steps. It can
    /// be shown or edited further, but not combined or adjusted.
    public var steps: EditSteps?
    /// The finished picture the steps start from; nil starts from the original.
    public var base: EditID?
    public var author: Author
    /// Whether another app made a Live Photo's video for its finished picture.
    public var isLive: Bool
    /// That of a finished picture's file, such as `jpg`. Nil when it's the same
    /// as the original's.
    public var fileExtension: String?

    public init(id: EditID, steps: EditSteps?, base: EditID? = nil, author: Author, isLive: Bool = false, fileExtension: String? = nil) {
        self.id = id
        self.steps = steps
        self.base = base
        self.author = author
        self.isLive = isLive
        self.fileExtension = fileExtension
    }
}

/// The device that made a change, and when.
public struct Author: Hashable, Codable, Sendable {
    public var device: String
    public var deviceKind: Device.Kind
    public var date: Date

    public init(device: String, deviceKind: Device.Kind, date: Date) {
        self.device = device
        self.deviceKind = deviceKind
        self.date = date
    }
}

/// What an edit does to its base picture, one optional step of each kind. They
/// apply in the order they're declared in. Encoded, it's an object keyed by the
/// step's name; use `encoded()`, which every device writes the same way.
public struct EditSteps: Hashable, Codable, Sendable {
    /// The part to keep, as fractions of the turned picture from its top left.
    public struct Crop: Hashable, Codable, Sendable {
        public var x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    public struct Angle: Hashable, Codable, Sendable {
        /// Quarter turns clockwise, 0 to 3.
        public var turns: Int
        /// Straightening in degrees clockwise, -45 to 45.
        public var degrees: Double
        public init(turns: Int = 0, degrees: Double = 0) {
            self.turns = turns
            self.degrees = degrees
        }
    }

    /// Each from -1 to 1; 0 changes nothing.
    public struct Light: Hashable, Codable, Sendable {
        public var exposure, contrast, highlights, shadows: Double
        public init(exposure: Double = 0, contrast: Double = 0, highlights: Double = 0, shadows: Double = 0) {
            self.exposure = exposure
            self.contrast = contrast
            self.highlights = highlights
            self.shadows = shadows
        }
    }

    /// Each from -1 to 1; 0 changes nothing.
    public struct Color: Hashable, Codable, Sendable {
        public var warmth, saturation: Double
        public init(warmth: Double = 0, saturation: Double = 0) {
            self.warmth = warmth
            self.saturation = saturation
        }
    }

    /// Black and white.
    public struct Mono: Hashable, Codable, Sendable {
        /// 0 to 1.
        public var strength: Double
        public init(strength: Double = 1) { self.strength = strength }
    }

    public var angle: Angle?
    public var crop: Crop?
    public var light: Light?
    public var color: Color?
    public var mono: Mono?

    public init(
        angle: Angle? = nil, crop: Crop? = nil, light: Light? = nil, color: Color? = nil, mono: Mono? = nil
    ) {
        self.angle = angle
        self.crop = crop
        self.light = light
        self.color = color
        self.mono = mono
    }

    public enum Name: String, Hashable, Sendable, CaseIterable { case angle, crop, light, color, mono }

    /// The steps that are there.
    public var names: [Name] {
        Name.allCases.filter {
            switch $0 {
            case .angle: angle != nil
            case .crop: crop != nil
            case .light: light != nil
            case .color: color != nil
            case .mono: mono != nil
            }
        }
    }

    public var isEmpty: Bool { names.isEmpty }

    /// Without the steps that change nothing, which would get in the way of combining.
    public var cleaned: EditSteps {
        var steps = self
        if steps.angle == Angle() { steps.angle = nil }
        if steps.crop == Crop(x: 0, y: 0, width: 1, height: 1) { steps.crop = nil }
        if steps.light == Light() { steps.light = nil }
        if steps.color == Color() { steps.color = nil }
        if steps.mono?.strength == 0 { steps.mono = nil }
        return steps
    }

    /// Turned a quarter clockwise, with the same part of the picture in the crop.
    public var turned: EditSteps {
        var steps = self
        let angle = angle ?? Angle()
        steps.angle = Angle(turns: (angle.turns + 1) % 4, degrees: angle.degrees)
        if let crop {
            steps.crop = Crop(x: 1 - crop.y - crop.height, y: crop.x, width: crop.height, height: crop.width)
        }
        return steps
    }

    /// Both edits' steps in one, or nil when they differ in the same step.
    public func combined(with other: EditSteps) -> EditSteps? {
        func pick<Step: Equatable>(_ a: Step?, _ b: Step?) -> (ok: Bool, step: Step?) {
            guard let a, let b else { return (true, a ?? b) }
            return (a == b, a)
        }
        let angle = pick(angle, other.angle)
        let crop = pick(crop, other.crop)
        let light = pick(light, other.light)
        let color = pick(color, other.color)
        let mono = pick(mono, other.mono)
        guard angle.ok, crop.ok, light.ok, color.ok, mono.ok else { return nil }
        // A crop is a part of the turned picture, so it means nothing after
        // somebody else's turn.
        if self.angle != other.angle, self.crop != nil || other.crop != nil { return nil }
        return EditSteps(angle: angle.step, crop: crop.step, light: light.step, color: color.step, mono: mono.step)
    }

    public func encoded() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    public init(encoded text: String) throws {
        self = try JSONDecoder().decode(EditSteps.self, from: Data(text.utf8))
    }
}

/// Makes a JPEG from a base picture's data, the steps, and the longest side in pixels.
public typealias PictureRenderer = @Sendable (_ base: Data, _ steps: EditSteps, _ longestSide: Int) async throws -> Data
