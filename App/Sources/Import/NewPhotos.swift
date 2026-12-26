import Foundation
import GalleryModel
import Observation

/// Copies new photos from Apple Photos into the library, once the person wants
/// that. Afterwards it can offer to delete them there.
///
/// It looks when the app opens and when it syncs in the background. Which
/// photos still wait is in the device's settings, because another device has
/// other photos in Apple Photos.
@MainActor @Observable
final class NewPhotos {
    private let photos: any WatchedOutsideLibrary
    private let library: any Library
    /// Whether the library can take photos now.
    @ObservationIgnored private let canAdd: @MainActor () -> Bool
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date

    /// What this device remembers.
    private struct Record: Codable, Equatable {
        /// Nil until the person has said yes or no.
        var isOn: Bool?
        /// Photos count as new when they were added to Apple Photos since then.
        var start = Date.distantPast
        /// Where the last look at Apple Photos ended.
        var mark: Data?
        /// Photos that aren't copied yet, or changed since.
        var waiting: Set<OutsidePhoto.ID> = []
        var offersToDelete = false
    }

    private var record: Record { didSet { if record != oldValue { save() } } }
    private(set) var access = OutsideAccess.notAsked
    /// How far the copy is, while there's something to copy.
    private(set) var progress: OutsideProgress?
    /// Photos that couldn't be copied. The next look tries them again.
    private(set) var failed: [ImportProgress.Failure] = []
    /// What stopped the last copy.
    private(set) var failure: String?
    /// Photos that Apple Photos no longer needs, as far as it's known without
    /// reading every file.
    private(set) var deletable: Set<OutsidePhoto.ID> = []
    private(set) var isDeleting = false
    /// Photos that stay, because they're no longer what was copied.
    private(set) var different: Set<OutsidePhoto.ID> = []
    /// The person doesn't want to delete now. It asks again when the app starts.
    var isDeletingLater = false
    @ObservationIgnored private var running: Task<Void, Never>?

    private static let key = "newPhotosRecord"

    init(
        from photos: any WatchedOutsideLibrary, into library: any Library, defaults: UserDefaults,
        now: @escaping () -> Date = { Date() }, canAdd: @escaping @MainActor () -> Bool = { true }
    ) {
        self.photos = photos
        self.library = library
        self.defaults = defaults
        self.now = now
        self.canAdd = canAdd
        record =
            defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Record.self, from: $0) } ?? Record()
    }

    private func save() { defaults.set(try? JSONEncoder().encode(record), forKey: Self.key) }

    // MARK: What the person chose

    var isOn: Bool { record.isOn == true }
    /// Whether the person has yet to say if they want this.
    var isUndecided: Bool { record.isOn == nil }
    var start: Date { record.start }
    var offersToDelete: Bool { record.offersToDelete }

    /// Starts with the photos that are added from now on.
    func turnOn() async {
        access = await photos.askForAccess()
        if !isOn { record = Record(isOn: true, start: now(), offersToDelete: record.offersToDelete) }
        await copy()
    }

    /// What's copied stays in the library.
    func turnOff() {
        record.isOn = false
        running?.cancel()
        deletable = []
        failed = []
        failure = nil
    }

    /// An earlier day brings older photos too.
    func setStart(_ start: Date) async {
        guard isOn, start != record.start else { return }
        running?.cancel()
        await running?.value
        record.start = start
        record.mark = nil
        record.waiting = []
        await copy()
    }

    func setOffersToDelete(_ offers: Bool) async {
        record.offersToDelete = offers
        await findDeletable()
    }

    // MARK: Copying

    /// How many photos are still to copy.
    var waiting: Int { record.waiting.count }
    /// Whether the last copy left something to do and none runs now.
    var isUnfinished: Bool { isOn && progress == nil && (waiting > 0 || failure != nil) }

    /// Looks for new photos and copies them. Returns when it's done, or once
    /// the calling task is cancelled.
    func copy() async {
        // One that runs already may be past what's new, or may have been stopped.
        while let running, !Task.isCancelled { await running.value }
        guard isOn, canAdd(), !Task.isCancelled else { return }
        let task = Task {
            await copyNow()
            running = nil
        }
        running = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func copyNow() async {
        access = await photos.access
        guard access == .all else { return }
        defer { progress = nil }
        do {
            let news = try await photos.news(since: record.start, after: record.mark)
            try Task.checkCancellation()
            // Both at once, so that nothing is lost when the app stops here.
            var next = record
            next.waiting.formUnion(news.photos)
            next.mark = news.mark
            record = next
            if !record.waiting.isEmpty { try await copyWaiting() }
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            failure = error.localizedDescription
        }
        await findDeletable()
    }

    private func copyWaiting() async throws {
        let wanted = record.waiting
        let contents = OutsideContents(photos: try await photos.photos(wanted))
        // Those that Photos no longer has don't wait either.
        guard !contents.photos.isEmpty else {
            record.waiting = []
            failed = []
            return
        }
        var last = OutsideProgress(total: contents.photos.count)
        for try await progress in library.importPhotos(contents, from: photos, album: nil) {
            last = progress
            self.progress = progress
        }
        // A stream that's cancelled ends like one that's done.
        try Task.checkCancellation()
        record.waiting = last.failedPhotos
        failed = last.failed
    }

    // MARK: Deleting in Apple Photos

    /// Photos can only go once their copies have gone up with sync.
    func findDeletable() async {
        guard isOn, offersToDelete, access == .all else {
            deletable = []
            return
        }
        do {
            let contents = try await copied()
            deletable = try await library.backedUp(from: contents, comparing: nil).subtracting(different)
        } catch { deletable = [] }
    }

    /// What this device copied and Apple Photos still has.
    private func copied() async throws -> OutsideContents {
        let news = try await photos.news(since: record.start, after: nil)
        return OutsideContents(photos: try await photos.photos(news.photos.subtracting(record.waiting)))
    }

    /// Compares every photo with its copy, then has the system ask the person.
    /// - Returns: a sentence about what went wrong.
    func delete() async -> String? {
        guard !isDeleting, offersToDelete, !deletable.isEmpty else { return nil }
        isDeleting = true
        defer { isDeleting = false }
        do {
            var contents = OutsideContents(photos: try await photos.photos(deletable))
            // An edit that hasn't synced yet holds up all of them.
            let ready = try await library.backedUp(from: contents, comparing: nil)
            guard !ready.isEmpty else { return "Your last changes haven’t synced yet. Try again in a moment." }
            contents.photos.removeAll { !ready.contains($0.id) }
            let same = try await library.backedUp(from: contents, comparing: photos)
            different.formUnion(ready.subtracting(same))
            deletable.subtract(different)
            if !same.isEmpty, try await photos.delete(same) { deletable.subtract(same) }
        } catch { return error.localizedDescription }
        return nil
    }
}
