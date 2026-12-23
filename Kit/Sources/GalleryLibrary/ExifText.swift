import Foundation
import GalleryModel

/// What cameras write as text in EXIF and QuickTime files.
enum ExifText {
    /// `2026:07:01 12:00:00` with an offset such as `+02:00`. Without one, the
    /// clock's time counts as UTC, so that every device that imports the file
    /// writes the same.
    static func date(_ text: String, offset: String?) -> CaptureDate? {
        let parts = text.split(whereSeparator: { " T".contains($0) })
        guard parts.count == 2 else { return nil }
        let day = parts[0].replacingOccurrences(of: ":", with: "-"), time = parts[1].prefix(8)
        var zone = offset.map { $0 == "Z" ? "+00:00" : $0 } ?? "+00:00"
        // QuickTime leaves out the colon.
        if zone.count == 5 { zone.insert(":", at: zone.index(zone.startIndex, offsetBy: 3)) }
        guard let date = CaptureDate(text: "\(day)T\(time)\(zone)") ?? CaptureDate(text: "\(day)T\(time)+00:00") else { return nil }
        // Cameras without a clock write zeros or 1970.
        return date.date.timeIntervalSince1970 > 86400 ? date : nil
    }

    /// The date of a QuickTime file, such as `2026-07-01T12:00:00+0200`.
    static func quickTimeDate(_ text: String) -> CaptureDate? {
        guard text.count > 19 else { return nil }
        return date(String(text.prefix(19)), offset: String(text.dropFirst(19)))
    }

    /// ISO 6709, such as `+48.1372+011.5755+520.000/`.
    static func place(_ text: String) -> Place? {
        var numbers: [Double] = [], current = ""
        for character in text {
            if "+-/".contains(character) {
                if let number = Double(current) { numbers.append(number) }
                current = character == "/" ? "" : String(character)
            } else { current.append(character) }
        }
        if let number = Double(current) { numbers.append(number) }
        guard numbers.count >= 2 else { return nil }
        return place(latitude: numbers[0], longitude: numbers[1])
    }

    /// Nil for impossible places, and for 0, 0, which files have when the
    /// place wasn't known.
    static func place(latitude: Double, longitude: Double) -> Place? {
        guard abs(latitude) <= 90, abs(longitude) <= 180, latitude != 0 || longitude != 0 else { return nil }
        return Place(latitude: latitude, longitude: longitude)
    }

    /// `Apple iPhone 17`, but `Canon EOS R5` instead of `Canon Canon EOS R5`.
    static func camera(make: String?, model: String?) -> String? {
        let make = make?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", model = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if model.isEmpty { return make.isEmpty ? nil : make }
        return make.isEmpty || make == "Apple" || model.lowercased().hasPrefix(make.lowercased()) ? model : make + " " + model
    }
}
