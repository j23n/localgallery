import Automerge
import SyncKit

/// What one document says, read away from the library. So many can be read at
/// the same time.
enum Reading: Sendable {
    /// Nil when there's no such document anymore, or it isn't complete.
    case photo(PhotoEntry?), album(AlbumEntry?), person(PersonEntry?), prints(FacePrints?)
    case library(LibraryEntry)
    /// Not read, because only the search for similar photos needs them.
    case clues
    /// One that this version doesn't know.
    case other

    init(_ id: DocumentID, from engine: SyncEngine) async throws {
        // The engine only gets the document. It reads one after the other.
        func document() async throws -> Document? { try await engine.read(id) { $0 } }
        switch id.kind {
        case Layout.photo:
            var entry = try await document().flatMap { PhotoEntry(id, $0) }
            if entry?.mayHaveBeenErased == true, let erasure = try await engine.revival(of: id) { entry?.noteErasure(erasure) }
            self = .photo(entry)
        case Layout.album:
            var entry = try await document().flatMap { AlbumEntry(id, $0) }
            if entry != nil, let revival = try await engine.revival(of: id) { entry?.noteDeletion(revival) }
            self = .album(entry)
        case Layout.person: self = .person(try await document().flatMap { PersonEntry(id, $0) })
        case Layout.prints: self = .prints(try await document().flatMap { FacePrints($0) })
        case Layout.clues: self = .clues
        case Layout.library where id == Layout.main: self = .library(try await document().map { LibraryEntry($0) } ?? LibraryEntry())
        default: self = .other
        }
    }

    /// Notes which files of a photo are on this device.
    mutating func lookForFiles(_ engine: SyncEngine) {
        guard case .photo(var entry?) = self else { return }
        entry.lookForFiles(engine)
        self = .photo(entry)
    }
}
