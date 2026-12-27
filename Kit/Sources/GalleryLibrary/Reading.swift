import Automerge
import Foundation
import SyncKit

/// What one document says, read away from the library. So many can be read at
/// the same time.
enum Reading: Sendable {
    /// Nil when there's no such document anymore, or it isn't complete. A photo
    /// comes with its bytes for the index if they were made already.
    case photo(PhotoEntry?, coded: Data? = nil), album(AlbumEntry?), person(PersonEntry?), prints(FacePrints?)
    case library(LibraryEntry)
    /// Not read, because only the search for similar photos needs them.
    case clues
    /// One that this version doesn't know.
    case other

    /// - Parameter document: nil when there's none anymore.
    init(_ id: DocumentID, _ document: Document?) {
        switch id.kind {
        case Layout.photo: self = .photo(document.flatMap { PhotoEntry(id, $0) })
        case Layout.album: self = .album(document.flatMap { AlbumEntry(id, $0) })
        case Layout.person: self = .person(document.flatMap { PersonEntry(id, $0) })
        case Layout.prints: self = .prints(document.flatMap { FacePrints($0) })
        case Layout.clues: self = .clues
        case Layout.library where id == Layout.main: self = .library(document.map { LibraryEntry($0) } ?? LibraryEntry())
        default: self = .other
        }
    }

    /// Asks whether it was deleted by someone who didn't know of a change.
    mutating func lookForDeletion(of id: DocumentID, _ engine: SyncEngine) async throws {
        switch self {
        case .photo(var entry?, coded: _) where entry.mayHaveBeenErased:
            if let erasure = try await engine.revival(of: id) { entry.noteErasure(erasure) }
            self = .photo(entry)
        case .album(var entry?):
            if let revival = try await engine.revival(of: id) { entry.noteDeletion(revival) }
            self = .album(entry)
        default: break
        }
    }

    /// Notes which files of a photo are on this device.
    mutating func lookForFiles(_ engine: SyncEngine) {
        guard case .photo(var entry?, coded: _) = self else { return }
        entry.lookForFiles(engine)
        self = .photo(entry)
    }

    /// Makes the bytes for the index, which takes longer than to write them.
    mutating func code() { if case .photo(let entry?, coded: nil) = self { self = .photo(entry, coded: try? CompactCoding.encode(entry)) } }
}
