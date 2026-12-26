import Foundation

/// How a grid sorts its photos.
public struct PhotoOrder: Hashable, Sendable {
    public enum Key: String, Hashable, Sendable, CaseIterable {
        /// The order that the person gave an album.
        case album
        case taken, added, size, name
    }

    public var key: Key
    /// Oldest, smallest or A first. Says nothing for an album's own order.
    public var isAscending: Bool

    /// - Parameter isAscending: nil for how the key starts out: names from A to
    ///   Z, and the newest or the largest first.
    public init(_ key: Key, isAscending: Bool? = nil) {
        self.key = key
        self.isAscending = isAscending ?? (key == .name)
    }

    /// The order of `LibraryState.photos`.
    public static let newestFirst = PhotoOrder(.taken)
}

extension PhotoOrder {
    /// To keep it: `size`, or `size.ascending` when it isn't how the key starts out.
    public var text: String { self == PhotoOrder(key) ? key.rawValue : "\(key.rawValue).\(isAscending ? "ascending" : "descending")" }

    public init?(text: String) {
        let parts = text.split(separator: ".")
        guard let key = parts.first.flatMap({ Key(rawValue: String($0)) }) else { return nil }
        switch parts.dropFirst() {
        case []: self.init(key)
        case ["ascending"]: self.init(key, isAscending: true)
        case ["descending"]: self.init(key, isAscending: false)
        default: return nil
        }
    }
}

extension Array where Element == Photo {
    /// Photos with the same name or size go by the date they were taken.
    public func sorted(by order: PhotoOrder) -> [Photo] {
        switch order.key {
        case .album: self
        case .taken: sorted(by: \.sortDate, order.isAscending)
        case .added: sorted(by: \.added, order.isAscending)
        case .size: sorted(by: \.originalBytes, order.isAscending)
        case .name: sorted(by: \.nameToSort, order.isAscending)
        }
    }

    private func sorted<Value: Comparable>(by value: (Photo) -> Value, _ isAscending: Bool) -> [Photo] {
        // Reads each value once, and moves only these: a photo is large, and a
        // sort compares each of them many times.
        let keys = indices.map { (value: value(self[$0]), date: self[$0].sortDate, place: $0) }
        let sorted = keys.sorted { a, b in
            if a.value != b.value { return a.value < b.value }
            if a.date != b.date { return a.date < b.date }
            return self[a.place].id < self[b.place].id
        }
        return isAscending ? sorted.map { self[$0.place] } : sorted.reversed().map { self[$0.place] }
    }
}

extension Photo {
    /// The name without upper case and accents, and with the length of each
    /// number before it, so that `IMG_9` comes before `IMG_10`.
    fileprivate var nameToSort: String {
        let isPlain = name.utf8.allSatisfy { $0 < 0x80 }
        let name = isPlain ? name.lowercased() : name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var result: [UInt8] = [], number: [UInt8] = []
        result.reserveCapacity(name.utf8.count + 4)
        func endNumber() {
            guard !number.isEmpty else { return }
            let digits = number.drop { $0 == UInt8(ascii: "0") }
            result.append(UInt8(ascii: "0") + UInt8(Swift.min(digits.count, 64)))
            result += digits
            number.removeAll(keepingCapacity: true)
        }
        for byte in name.utf8 {
            if (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) {
                number.append(byte)
            } else {
                endNumber()
                result.append(byte)
            }
        }
        endNumber()
        return String(decoding: result, as: UTF8.self)
    }
}

/// How the groups of similar photos are sorted.
public enum SimilarOrder: String, Hashable, Sendable, CaseIterable {
    case newest, oldest, most, fewest
}

extension Array where Element == SimilarGroup {
    /// - Returns: the groups of a `LibraryState`, which has the newest first, in
    ///   another order. Of those with as many photos, the newest comes first.
    public func sorted(by order: SimilarOrder) -> [SimilarGroup] {
        func byCount(_ isBefore: (Int, Int) -> Bool) -> [SimilarGroup] {
            enumerated().sorted { a, b in
                let (first, second) = (a.element.photos.count, b.element.photos.count)
                return first == second ? a.offset < b.offset : isBefore(first, second)
            }.map(\.element)
        }
        return switch order {
        case .newest: self
        case .oldest: reversed()
        case .most: byCount(>)
        case .fewest: byCount(<)
        }
    }
}
