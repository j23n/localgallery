import Foundation
import GalleryModel

/// A town of the list.
public struct FoundTown: Hashable, Identifiable, Sendable {
    public var place: Place
    public var town: TownName
    /// In kilometers.
    var radius: Double

    public var id: Int { town.number }
}

/// The towns of the list by their names, also those in other languages.
/// Accents and capitals make no difference.
public final class TownSearch: Sendable {
    private let towns: Towns
    private let country: @Sendable (String) -> String?
    /// In the list's order.
    private let names: [(text: String, record: Int32)]

    init(_ towns: Towns, country: @escaping @Sendable (String) -> String?) {
        (self.towns, self.country) = (towns, country)
        var names: [(text: String, record: Int32)] = []
        towns.eachName { record, name in names.append((Self.plain(name), Int32(record))) }
        self.names = names
    }

    /// The towns whose name starts with a text, the largest first.
    public func towns(startingWith text: String, limit: Int = 20) -> [FoundTown] {
        let text = Self.plain(text)
        guard !text.isEmpty else { return [] }
        var found: [Int32: Bool] = [:]
        for name in names where name.text.utf8.starts(with: text.utf8) {
            found[name.record] = found[name.record] ?? false || name.text.utf8.count == text.utf8.count
        }
        // One with exactly that name comes before a larger one that only starts with it.
        let sorted = found.map { (isWhole: $1, radius: towns.spot(Int($0)).radius, record: $0) }
            .sorted { ($0.isWhole ? 0 : 1, -$0.radius, $0.record) < ($1.isWhole ? 0 : 1, -$1.radius, $1.record) }
        return sorted.prefix(limit).map { town(Int($0.record)) }
    }

    /// The towns that have exactly these names, the largest first.
    func towns(called wanted: Set<String>) -> [String: [FoundTown]] {
        var found: [String: [FoundTown]] = [:]
        for name in names where wanted.contains(name.text) { found[name.text, default: []].append(town(Int(name.record))) }
        return found.mapValues { $0.sorted { ($1.radius, $0.id) < ($0.radius, $1.id) } }
    }

    private func town(_ record: Int) -> FoundTown {
        let town = towns.town(record), spot = towns.spot(record)
        return FoundTown(
            place: spot.place, town: TownName(town: town.name, country: country(town.country), countryCode: town.country, number: record),
            radius: spot.radius)
    }

    /// Small letters without accents, and one space for everything else.
    static func plain(_ text: String) -> String {
        var text = text
        return text.withUTF8 { plain(UnsafeRawBufferPointer($0)) }
    }

    private static func plain(_ bytes: UnsafeRawBufferPointer) -> String {
        guard bytes.allSatisfy({ $0 < 128 }) else {
            let text = String(decoding: bytes, as: UTF8.self).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            return text.split { !$0.isLetter }.joined(separator: " ")
        }
        // Most names are like this, and it's ten times as fast.
        var letters: [UInt8] = []
        letters.reserveCapacity(bytes.count)
        for byte in bytes {
            let small = byte | 0x20
            if small >= 97, small <= 122 { letters.append(small) } else if let last = letters.last, last != 32 { letters.append(32) }
        }
        if letters.last == 32 { letters.removeLast() }
        return String(decoding: letters, as: UTF8.self)
    }
}
