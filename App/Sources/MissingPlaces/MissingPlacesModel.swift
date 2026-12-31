import Foundation
import GalleryModel
import GalleryPlaces
import Observation
import os

/// The photos without a place. It fills in the places that are certain, and has
/// the others for the person to check.
@MainActor @Observable
final class MissingPlacesModel {
    private(set) var found = MissingPlaces()
    private(set) var isLoaded = false
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The library that came while it was still busy with the one before.
    @ObservationIgnored private var next: LibraryState?
    /// Where the certain places go, once the library is open.
    @ObservationIgnored private var library: (any Library)?
    @ObservationIgnored private var filling: Task<Void, Never>?
    /// The photos that already got theirs. If that failed, it waits for the next start.
    @ObservationIgnored private var filled: Set<EntityID> = []
    private static let log = Logger(subsystem: "com.j23n.localgallery", category: "places")

    /// Looks at a new state of the library. An import has many states in a row,
    /// and only the last one counts.
    func update(_ state: LibraryState) {
        next = state
        guard work == nil else { return }
        work = Task {
            while let state = next {
                next = nil
                let new = await Task.detached(priority: .utility) { MissingPlaces(state.photos, albums: state.albums) }
                    .value
                if new != found { found = new }
                isLoaded = true
                fill()
            }
            work = nil
        }
    }

    /// Has it write the certain places into the library from now on.
    /// - Parameter pause: how long the library has to stay the same. During an
    ///   import, a photo from a closer time may still come.
    func fillIn(_ library: any Library, pause: Duration = .seconds(2)) {
        self.library = library
        self.pause = pause
        fill()
    }

    @ObservationIgnored private var pause = Duration.zero

    private func fill() {
        guard let library, filling == nil, found.certain.keys.contains(where: { !filled.contains($0) }) else { return }
        filling = Task {
            var last: [EntityID: Place] = [:]
            repeat {
                last = found.certain
                try? await Task.sleep(for: pause)
            } while last != found.certain
            let new = last.filter { !filled.contains($0.key) }
            filled.formUnion(new.keys)
            // In parts, so that the person's own changes get between them.
            let ids = new.keys.sorted()
            for start in stride(from: 0, to: ids.count, by: 200) {
                let part = Set(ids[start..<min(start + 200, ids.count)])
                do { try await library.perform(.addFoundPlaces(new.filter { part.contains($0.key) })) } catch {
                    Self.log.error("Can't add places: \(error.localizedDescription, privacy: .private)")
                }
            }
            filling = nil
            fill()
        }
    }
}
