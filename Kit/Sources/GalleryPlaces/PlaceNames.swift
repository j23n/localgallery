import Foundation
import GalleryModel

/// Names places after the nearest town, from a list that comes with the app.
/// No place ever leaves the device for it.
public final class PlaceNames: Sendable {
    public static let shared = PlaceNames(Bundle.module.url(forResource: "towns", withExtension: "bin", subdirectory: "Towns"))

    private let towns: Towns?
    private let cache = Cache()

    /// - Parameter file: a list from `Kit/tools/towns.py`. Without one, places have no names.
    init(_ file: URL?) { towns = file.flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }.flatMap(Towns.init) }

    /// Such as `Grainau, Germany` or `Near Grainau, Germany`; nil when no town
    /// is around, as at sea.
    public func name(of place: Place) -> String? { names(of: place)?.name }

    /// The name with what the town is called in other languages, for a search:
    /// `Cologne` and `Colonia` find `Köln, Germany`.
    public func searchText(for place: Place) -> String? {
        names(of: place).map { ([$0.name] + $0.others).joined(separator: "\n") }
    }

    /// The nearest town and its country, apart.
    public func town(at place: Place) -> TownName? { names(of: place)?.town }

    private struct Names {
        var name: String
        var others: [String]
        var town: TownName
    }

    private func names(of place: Place) -> Names? {
        // To about 100 m, so that the photos of one spot are looked up once.
        let place = Place(latitude: (place.latitude * 1000).rounded() / 1000, longitude: (place.longitude * 1000).rounded() / 1000)
        return cache.names(of: place) {
            guard let (town, distance) = towns?.nearest(to: place) else { return nil }
            let country = Locale.current.localizedString(forRegionCode: town.country)
            let name = [town.name, country].compactMap { $0 }.joined(separator: ", ")
            return Names(
                name: distance > 5 ? "Near \(name)" : name, others: town.otherNames,
                town: TownName(town: town.name, country: country, countryCode: town.country, number: town.number))
        }
    }

    /// The screens ask again and again.
    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var known: [Place: Names?] = [:]

        func names(of place: Place, _ find: () -> Names?) -> Names? {
            if let names = lock.withLock({ known[place] }) { return names }
            let names = find()
            lock.withLock { known[place] = .some(names) }
            return names
        }
    }
}

/// The town that a place belongs to or is near to.
public struct TownName: Hashable, Sendable {
    public var town: String
    /// In the person's language.
    public var country: String?
    /// Such as `DE`.
    public var countryCode: String
    /// Tells towns with the same name apart. Another version of the list has
    /// other numbers, so nothing may keep it.
    public var number: Int

    public init(town: String, country: String?, countryCode: String, number: Int = 0) {
        self.town = town
        self.country = country
        self.countryCode = countryCode
        self.number = number
    }
}

/// The list of towns, read in place. Its layout is in `Kit/tools/towns.py`.
struct Towns: Sendable {
    struct Town: Equatable {
        var name: String
        var country: String
        /// What it's called in other languages, in larger towns.
        var otherNames: [String] = []
        /// Its place in the list.
        var number = 0
    }

    private static let cells = 64800, recordSize = 16
    private let data: Data
    private let count: Int
    private let records: Int
    private let names: Int

    /// Nil when it isn't a whole list.
    init?(_ data: Data) {
        self.data = data.startIndex == 0 ? data : Data(data)
        records = 8 + 4 * (Self.cells + 1)
        guard data.count >= records, data.prefix(4) == Data("TWN1".utf8) else { return nil }
        count = Int(data.dropFirst(4).withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) })
        names = records + Self.recordSize * count
        guard data.count >= names, start(of: Self.cells) == count else { return nil }
    }

    private func number<T: FixedWidthInteger>(at offset: Int, as type: T.Type) -> T {
        data.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }

    private func start(of cell: Int) -> Int { min(Int(number(at: 8 + 4 * cell, as: UInt32.self)), count) }

    /// The town that a place belongs to, and how many kilometers it is from the
    /// town's edge.
    ///
    /// In a city that's the city and not one of its districts, which are in the
    /// list too. Elsewhere it's the town whose edge is nearest, up to 50 km away.
    func nearest(to place: Place) -> (town: Town, distance: Double)? {
        guard abs(place.latitude) <= 90, abs(place.longitude) <= 180 else { return nil }
        let reach = 50.0, latitude = place.latitude * .pi / 180
        // A degree of latitude is 111 km everywhere, one of longitude gets shorter to the poles.
        let wide = min(180, reach / (111 * max(0.001, cos(latitude))))
        let rows = Self.row(place.latitude - reach / 111)...Self.row(place.latitude + reach / 111)
        let columns = wide >= 180 ? 0...359 : Int((place.longitude - wide).rounded(.down)) + 180...Int((place.longitude + wide).rounded(.down)) + 180

        var city: (record: Int, radius: Double)?
        var nearest: (record: Int, distance: Double)?
        for row in rows {
            for column in columns {
                let cell = row * 360 + (column + 360) % 360, first = start(of: cell), end = max(first, start(of: cell + 1))
                for record in first..<end {
                    let offset = records + Self.recordSize * record
                    let radius = Double(number(at: offset + 8, as: UInt16.self)) / 10
                    let north = Double(number(at: offset, as: Int32.self)) / 1e5
                    // Most are farther to the north or south alone than the
                    // nearest so far. That's quick to see.
                    guard abs(north - place.latitude) * 111 - radius <= max(0, nearest?.distance ?? reach) else { continue }
                    let distance = Self.kilometers(
                        latitude, place.longitude, north * .pi / 180, Double(number(at: offset + 4, as: Int32.self)) / 1e5) - radius
                    if distance <= 0, radius > city?.radius ?? 0 { city = (record, radius) }
                    if distance < nearest?.distance ?? reach { nearest = (record, distance) }
                }
            }
        }
        if let city { return (town(city.record), 0) }
        return nearest.map { (town($0.record), $0.distance) }
    }

    private static func row(_ latitude: Double) -> Int { min(179, max(0, Int(latitude.rounded(.down)) + 90)) }

    /// Latitudes in radians, longitudes in degrees.
    private static func kilometers(_ latitude1: Double, _ longitude1: Double, _ latitude2: Double, _ longitude2: Double) -> Double {
        let a = sin((latitude2 - latitude1) / 2), b = sin((longitude2 - longitude1) * .pi / 360)
        return 12742 * asin(min(1, sqrt(a * a + cos(latitude1) * cos(latitude2) * b * b)))
    }

    private func town(_ record: Int) -> Town {
        let offset = records + Self.recordSize * record
        let start = min(names + Int(number(at: offset + 12, as: UInt32.self)), data.count)
        let end = data[start...].firstIndex(of: 0) ?? data.count
        let names = String(decoding: data[start..<end], as: UTF8.self).split(separator: "\t").map(String.init)
        return Town(
            name: names.first ?? "", country: String(decoding: data[offset + 10..<offset + 12], as: UTF8.self), otherNames: Array(names.dropFirst()),
            number: record)
    }
}
