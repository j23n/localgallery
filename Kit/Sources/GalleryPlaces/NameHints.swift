import GalleryModel

/// The towns that texts name, such as albums and files. Many small towns share
/// their name with a person or a thing, so a name alone isn't enough.
///
/// The limits come from 6,600 groups of photos with a shared title, by 670
/// people. A town where they had other photos was right for 95 %, whatever its
/// size. Of the others it was right for 90 % of the large ones and about 60 % of
/// the smaller ones, when the title was only the town's name. Among other words,
/// it was right for 40 %.
struct NameHints {
    private let texts: [String: FoundTown]
    /// A part of Berlin, but more often an album of one.
    private static let usual: Set<String> = ["wedding"]

    /// - Parameter known: where the library's other photos were taken.
    init(_ texts: Set<String>, known: Visited, towns: (Set<String>) -> [String: [FoundTown]]) {
        let split = texts.map { (text: $0, words: TownSearch.plain($0).split(separator: " ")) }
        /// Up to three words that may be a town's name.
        func name(_ words: [Substring], _ start: Int, _ count: Int) -> String? {
            guard start + count <= words.count else { return nil }
            let name = words[start..<start + count].joined(separator: " ")
            return name.count >= 4 ? name : nil
        }
        var names: Set<String> = []
        for (_, words) in split { for start in words.indices { for count in 1...3 { if let name = name(words, start, count) { names.insert(name) } } } }
        let called = names.isEmpty ? [:] : towns(names)

        self.texts = split.reduce(into: [:]) { result, item in
            var best: (town: FoundTown, isKnown: Bool, score: Double)?
            for start in item.words.indices {
                for count in [3, 2, 1] {
                    guard let name = name(item.words, start, count), let all = called[name], let largest = all.first else { continue }
                    let near = all.first { known.isNear($0.place) }, town = near ?? largest
                    let isAll = count == item.words.count, isMain = TownSearch.plain(town.town.town) == name
                    if near != nil || (isAll && !Self.usual.contains(name) && (town.radius > 4 || (isMain && town.radius > 1))) {
                        let score = town.radius * Double(1 + count)
                        if (near == nil ? 0 : 1, score) > (best?.isKnown == true ? 1 : 0, best?.score ?? 0) { best = (town, near != nil, score) }
                    }
                    break
                }
            }
            result[item.text] = best?.town
        }
    }

    subscript(text: String) -> FoundTown? { texts[text] }
}

/// Where a library's photos were taken, to see quickly whether one was nearby.
struct Visited {
    private struct Cell: Hashable { var latitude: Int, longitude: Int }
    private static let reach = 10.0
    private var cells: [Cell: [Place]] = [:]

    init(_ places: some Sequence<Place>) {
        // To about 100 m. One of many photos from a spot is enough.
        let spots = Set(places.lazy.map { Place(latitude: ($0.latitude * 1000).rounded() / 1000, longitude: ($0.longitude * 1000).rounded() / 1000) })
        for spot in spots { cells[Self.cell(spot), default: []].append(spot) }
    }

    func isNear(_ place: Place) -> Bool {
        let cell = Self.cell(place)
        for latitude in cell.latitude - 1...cell.latitude + 1 {
            for longitude in cell.longitude - 1...cell.longitude + 1 {
                if cells[Cell(latitude: latitude, longitude: longitude)]?.contains(where: { $0.kilometers(to: place) < Self.reach }) == true { return true }
            }
        }
        return false
    }

    /// A quarter of a degree: more than the reach, except close to the poles.
    private static func cell(_ place: Place) -> Cell {
        Cell(latitude: Int((place.latitude * 4).rounded(.down)), longitude: Int((place.longitude * 4).rounded(.down)))
    }
}
