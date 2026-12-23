import Automerge
import Foundation
import GalleryModel
import SyncKit

/// Albums and folders from another app.
extension SyncedLibrary {
    /// Places from another app sort before those that this app gives, which
    /// start with the time.
    private static let placePrefix = "00000000000000-"
    private static func place(_ index: Int) -> String {
        let number = String(index)
        return placePrefix + String(repeating: "0", count: max(0, 6 - number.count)) + number
    }

    /// Makes the albums and folders that aren't here, and renames the others.
    /// - Parameter album: only this one, with the folders it's in.
    /// - Returns: their documents here, without those that were deleted here.
    func makeAlbums(_ albums: [OutsideAlbum], for album: OutsideAlbum.ID?) async throws -> [String: DocumentID] {
        var wanted = Set(albums.map(\.id))
        if let album {
            let parents = Dictionary(albums.map { ($0.id, $0.parent) }, uniquingKeysWith: { first, _ in first })
            wanted = []
            var next: String? = album
            while let id = next, wanted.insert(id).inserted { next = parents[id] ?? nil }
        }
        var result: [String: DocumentID] = [:], steps: [Step] = []
        for (index, item) in albums.enumerated() where wanted.contains(item.id) {
            guard let id = Layout.albumID(outside: item.id) else { continue }
            let isNew = catalog.albums[id.description] == nil
            if isNew, try await isUsedUp(id) { continue }
            let source = StoredAlbumSource(name: item.name, order: Self.place(index), parent: item.parent.flatMap { result[$0]?.description })
            result[item.id] = id
            steps.append((id, { document in
                let old = document.string("source").flatMap { StoredAlbumSource(text: $0) }
                guard source != old else { return }
                if old == nil || document.string("name") == old?.name { try document.put("name", source.name) }
                if old == nil || document.string("order") == old?.order { try document.put("order", source.order) }
                if old == nil || document.string("parent") == old?.parent { try document.set("parent", source.parent) }
                if old == nil { try document.put("kind", item.kind.rawValue) }
                try document.put("source", source.text())
            }))
        }
        guard !steps.isEmpty else { return result }
        try await engine.edit(steps)
        try await refresh(steps.map(\.id))
        return result
    }

    /// Puts photos into the albums they're in in the other app, and takes them
    /// out of those they left there. What the person did here stays.
    ///
    /// - Parameters:
    ///   - photos: with their IDs in the other app and here.
    ///   - places: for each photo there, its albums and its place in each.
    ///   - albums: the documents of the albums that this run is about.
    func file(_ photos: [(photo: String, id: String)], places: [String: [String: Int]], albums: [String: DocumentID]) async throws {
        var changes: [DocumentID: [(photo: String, place: String?)]] = [:], notes: [Step] = []
        for (photo, id) in photos {
            guard let old = catalog.photos[id]?.sources[photo], let document = DocumentID(id) else { continue }
            let wanted = places[photo] ?? [:], before = Set(old.albums)
            let new = Set(wanted.keys).subtracting(before), left = before.filter { albums[$0] != nil && wanted[$0] == nil }
            guard !new.isEmpty || !left.isEmpty else { continue }
            for album in new { if let target = albums[album], let index = wanted[album] { changes[target, default: []].append((id, Self.place(index))) } }
            for album in left { if let target = albums[album] { changes[target, default: []].append((id, nil)) } }
            let now = before.union(new).subtracting(left).sorted()
            notes.append((document, { document in
                guard var source = StoredSource.all(in: document)[photo] else { return }
                source.albums = now
                try source.write(to: document, as: photo)
            }))
        }
        guard !notes.isEmpty else { return }
        let steps: [Step] = changes.sorted { $0.key.description < $1.key.description }.map { album, photos in
            (album, { document in
                guard let map = document.map("photos") else { return }
                for (photo, place) in photos {
                    let here = document.string(photo, in: map)
                    if place == nil ? here?.hasPrefix(Self.placePrefix) == true : here == nil { try document.put(photo, in: "photos", place) }
                }
            })
        }
        try await engine.edit(steps + notes)
        for (id, _) in steps + notes { try await readAgain(id) }
    }

    /// Gives the albums the other app's order and covers. Photos that were
    /// added here stay behind those from there.
    /// - Parameter photos: the photos here by their IDs there.
    func sortAlbums(_ albums: [OutsideAlbum], photos: [String: String]) async throws {
        var changed: [Step] = []
        for item in albums where item.kind == .album {
            guard let id = Layout.albumID(outside: item.id) else { continue }
            var places: [String: String] = [:]
            for (index, photo) in item.photos.enumerated().reversed() { if let photo = photos[photo] { places[photo] = Self.place(index) } }
            let cover = item.cover.flatMap { photos[$0] }.flatMap { places[$0] == nil ? nil : $0 }, there = places
            let isSorted = try await engine.read(id) { document -> Bool in
                guard let map = document.map("photos") else { return true }
                return (cover == nil || document.string("cover") != nil) && Self.moves(there, in: map, document).isEmpty
            } ?? true
            guard !isSorted else { continue }
            changed.append((id, { document in
                guard let map = document.map("photos") else { return }
                for (photo, place) in Self.moves(there, in: map, document) { try document.put(photo, in: "photos", place) }
                if let cover, document.string("cover") == nil { try document.put("cover", cover) }
            }))
        }
        guard !changed.isEmpty else { return }
        try await engine.edit(changed)
        for (id, _) in changed { try await readAgain(id) }
    }

    /// The photos from the other app that are in another place there now.
    private static func moves(_ places: [String: String], in map: ObjId, _ document: Document) -> [(photo: String, place: String)] {
        places.compactMap { photo, place in
            guard let here = document.string(photo, in: map), here.hasPrefix(placePrefix), here != place else { return nil }
            return (photo, place)
        }.sorted { $0.photo < $1.photo }
    }
}
