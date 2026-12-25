import Foundation
import GalleryModel

extension SampleLibrary {
    /// 50,000 photos of the drawn ones over and over, in 250 places, and 300
    /// albums, one of them with 15,000 photos. Shows whether a page keeps up
    /// with a large library.
    public static func large(render: @escaping PictureRenderer) -> SampleLibrary {
        SampleLibrary(content: .large(photos: 50_000, albums: 300, largest: 15_000), render: render)
    }

    /// Sends a new state every few seconds, as while the app looks at photos.
    public func keepChanging() async {
        while (try? await Task.sleep(for: .seconds(3))) != nil { countDown() }
    }
}

extension SampleContent {
    static func large(photos count: Int, albums: Int, largest: Int) -> SampleContent {
        var content = drawn()
        let drawn = content.state.photos
        let last = day(2026, 6, 1), apart = 12 * 365 * 86_400 / Double(count)
        for number in 0..<count {
            let original = drawn[number % drawn.count]
            var photo = original.copy(id: "\(original.id)-\(number)")
            let date = last.addingTimeInterval(-Double(number) * apart)
            photo.taken = CaptureDate(date: date, offset: 7200)
            photo.added = date
            photo.isFavorite = number % 40 == 0
            // Its versions and faces belong to the original.
            photo.edits = []
            photo.shownEdit = nil
            photo.faces = []
            if number % 4 > 0 { photo.place = place(number / 60 % 250) }
            content.pictures[photo.id] = content.pictures[original.id]
            content.state.photos.append(photo)
        }
        let new = content.state.photos.dropFirst(drawn.count).map(\.id)
        for number in 0..<albums {
            let size = number == 0 ? largest : 120
            let photos = (0..<size).map { new[(number * 977 + $0 * (number == 0 ? 1 : 131)) % new.count] }
            let order = "z\(1000 + number)"
            content.state.albums.append(
                Album(id: id("album", "large-\(number)"), name: "Album \(number + 1)", order: order, photos: photos))
        }
        content.state.tagging.look = LookState(done: drawn.count, ready: count)
        content.state.photos.sort { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }
        return content
    }

    /// Spread over Europe, each in another town.
    private static func place(_ number: Int) -> Place {
        Place(latitude: 40 + Double(number % 25) * 0.6, longitude: 2 + Double(number / 25) * 1.8)
    }
}
