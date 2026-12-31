import Foundation
import GalleryModel
import GalleryPeople
import GallerySample
import Observation
import os

/// The People app on this device.
protocol PeopleApp: Sendable {
    /// Everyone there. Nil when it shares nothing, and throws when that can't be
    /// read right now.
    func names() async throws -> PeopleNames?
    /// Leaves it the number of photos of everyone who's linked, the link to them,
    /// and their pictures if it wants any.
    /// - Returns: whether all pictures are there.
    func leave(
        _ photos: [PhotosOfEntry], _ portraits: EntryPortraits?,
        cut: @escaping @Sendable (EntryPortrait) async throws -> Data
    ) async throws -> Bool
    /// Deletes what this app left.
    func clear() async throws
}

/// People, through the folder that both apps reach.
struct SystemPeopleApp: PeopleApp {
    let share: PeopleShare

    /// Nil in a build without a team, which has no such folder.
    init?() {
        guard let group = ExtensionPlace.setting("LocalGalleryPeopleAppGroup"),
            let keychain = ExtensionPlace.setting("LocalGalleryPeopleKeychainGroup"),
            let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        share = PeopleShare(
            folder: container.appending(path: "Shared", directoryHint: .isDirectory),
            namesKey: .keychain(group: keychain, service: "pellicola"),
            photosKey: .keychain(group: keychain, service: "people"))
    }

    @concurrent func names() async throws -> PeopleNames? { try share.names() }
    @concurrent func leave(
        _ photos: [PhotosOfEntry], _ portraits: EntryPortraits?,
        cut: @escaping @Sendable (EntryPortrait) async throws -> Data
    ) async throws -> Bool { try await share.write(photos, portraits, at: .now, cut: cut) }
    @concurrent func clear() async throws { try share.clear() }
}

/// Links people in the library to those in the People app, once the person
/// turns it on. The names from there stay in memory; the library keeps only the
/// IDs of those who are linked.
@MainActor @Observable
final class PeopleModel {
    private static let log = Logger(subsystem: "com.j23n.localgallery", category: "people")
    private static let key = "linksPeopleApp"
    /// Whether something may be left from before it was turned off.
    private static let leavingKey = "leavesPhotosForPeople"

    private(set) var isOn: Bool
    private(set) var book = PeopleBook()
    /// Whether People shares its names. Nil until it's known.
    private(set) var isShared: Bool?
    /// Whether People also gets a picture of everyone who's linked.
    private(set) var sharesPortraits = false
    private(set) var failure: String?
    /// Whether this build can reach People.
    var isPossible: Bool { app != nil }

    @ObservationIgnored private let app: (any PeopleApp)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var library: (any Library)?
    @ObservationIgnored private var state: LibraryState?
    /// What People has from this app since the launch.
    @ObservationIgnored private var left: Left?
    /// Whether a picture is missing there, so the next change gives it another try.
    @ObservationIgnored private var lacksPicture = false
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// Something changed since the last time began.
    @ObservationIgnored private var isDue = false

    /// What decides what's in the files for People.
    private struct Left: Equatable {
        var photos: [PhotosOfEntry]
        /// In the order of the photos.
        var portraits: [EntryPortrait?]?
        var chosen: [Bool]
    }

    init(_ app: (any PeopleApp)? = nil, defaults: UserDefaults = .standard) {
        self.app = app
        self.defaults = defaults
        isOn = app != nil && defaults.bool(forKey: Self.key)
    }

    func turnOn() async {
        guard isPossible, !isOn else { return }
        setOn(true)
        await finish()
    }

    /// The links stay in the library.
    func turnOff() async {
        guard isOn else { return }
        setOn(false)
        await work?.value
        // It may have been turned on again meanwhile.
        if !isOn { await clear() }
    }

    /// Reads the names, so that a link from People finds who it means.
    func read() async {
        guard isOn, let app else { return }
        do {
            let names = try await app.names()
            guard isOn else { return }
            isShared = names != nil
            sharesPortraits = names?.wantsPortraits ?? false
            book = PeopleBook(names?.entries ?? [])
            failure = nil
        } catch {
            // The names that are here stay. The next look may go well.
            failure = "The names from the People app can’t be read right now."
            Self.log.error("People can’t be read: \(String(describing: error), privacy: .public)")
        }
    }

    /// Keeps the numbers for People up to date with the library.
    func follow(_ library: any Library) {
        guard isPossible else { return }
        if !isOn, defaults.bool(forKey: Self.leavingKey) { Task { await clear() } }
        self.library = library
        following?.cancel()
        following = Task { [weak self] in
            for await state in library.updates() {
                guard let self, !Task.isCancelled else { return }
                self.state = state
                refresh()
            }
        }
    }

    /// For another library, or none.
    func stop() {
        following?.cancel()
        work?.cancel()
    }

    /// Looks again soon, because People may have changed while the app was away.
    func refresh() {
        guard isOn else { return }
        isDue = true
        guard work == nil else { return }
        work = Task {
            while isDue, isOn, !Task.isCancelled {
                isDue = false
                // Sync changes many photos in a row.
                if left != nil { try? await Task.sleep(for: .seconds(1)) }
                await update()
            }
            work = nil
        }
    }

    /// The same, and waits for it.
    func finish() async {
        refresh()
        await work?.value
    }

    private func setOn(_ isOn: Bool) {
        self.isOn = isOn
        failure = nil
        defaults.set(isOn, forKey: Self.key)
        // Until all of it is deleted again.
        defaults.set(true, forKey: Self.leavingKey)
    }

    private func update() async {
        await read()
        guard isOn, failure == nil, let app, !Task.isCancelled else { return }
        do {
            // People doesn't want it anymore.
            if isShared == false {
                try await app.clear()
                left = nil
                return
            }
            guard let state, let library else { return }
            let (new, portraits) = await Self.find(state, book, wantsPortraits: sharesPortraits)
            guard isOn, new != left || lacksPicture, !Task.isCancelled else { return }
            let isComplete = try await app.leave(new.photos, portraits) {
                try await FacePictures.portrait($0, from: library)
            }
            (left, lacksPicture) = (new, !isComplete)
        } catch is CancellationError {
        } catch {
            failure = "The People app didn’t get the links to your photos."
            Self.log.error("People didn’t get the links: \(String(describing: error), privacy: .public)")
        }
    }

    /// The next launch tries it again when it fails.
    private func clear() async {
        book = PeopleBook()
        (isShared, sharesPortraits, left) = (nil, false, nil)
        do {
            try await app?.clear()
            if !isOn { defaults.removeObject(forKey: Self.leavingKey) }
        } catch {
            failure = "What Pellicola left for the People app couldn’t be deleted. Open Pellicola again to try once more."
            Self.log.error("Not deleted for People: \(String(describing: error), privacy: .public)")
        }
    }

    @concurrent private nonisolated static func find(
        _ state: LibraryState, _ book: PeopleBook, wantsPortraits: Bool
    ) async -> (Left, EntryPortraits?) {
        let photos = PhotosOfEntry.all(in: state, book)
        guard wantsPortraits else { return (Left(photos: photos, portraits: nil, chosen: []), nil) }
        let portraits = EntryPortraits(state, book)
        let best = photos.map { portraits.best(for: $0.id) }
        let left = Left(
            photos: photos, portraits: best.map { $0?.portrait }, chosen: best.map { $0?.isChosen ?? false })
        return (left, portraits)
    }
}

/// Made-up people for the sample library, so that it never shows real ones.
struct SamplePeopleApp: PeopleApp {
    func names() async throws -> PeopleNames? { PeopleNames(SamplePeople.all, wantsPortraits: true) }
    func leave(
        _ photos: [PhotosOfEntry], _ portraits: EntryPortraits?,
        cut: @escaping @Sendable (EntryPortrait) async throws -> Data
    ) async throws -> Bool { true }
    func clear() async throws {}
}
