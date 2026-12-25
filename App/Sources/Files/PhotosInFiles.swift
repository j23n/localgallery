import Foundation
import GalleryFiles
import GalleryModel
import Observation
import os

/// The Files app, which also shows when other apps let the person choose a file.
protocol FilesApp: Sendable {
    /// Shows LocalGallery there. Does nothing when it's there already.
    func add() async throws
    /// Takes it away, with the copies that the system made.
    func remove() async throws
    /// Has the system look for what changed.
    func refresh() async
    /// Whether the person turned LocalGallery off in the Files app itself.
    func isTurnedOff() async -> Bool
}

/// Shows the newest photos and favorites in the Files app, once the person
/// turns it on. Files gets copies, because it can't open the library.
@MainActor @Observable
final class PhotosInFiles {
    private static let log = Logger(subsystem: "com.j23n.localgallery", category: "files")
    private static let key = "showsPhotosInFiles"
    /// Whether something may be left from before it was turned off.
    private static let leavingKey = "leavesFiles"
    /// Below 5 GB, the library starts to delete originals that are in iCloud.
    private nonisolated static let free: Int64 = 6_000_000_000

    private(set) var isOn: Bool
    /// It's being turned on or off.
    private(set) var isBusy = false
    private(set) var bytes: Int64 = 0
    private(set) var failure: String?
    private(set) var isTurnedOffInFiles = false

    @ObservationIgnored private let library: any Library
    @ObservationIgnored private let place: ExtensionPlace
    @ObservationIgnored private let files: any FilesApp
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var state: LibraryState?
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// Something changed since the last time began.
    @ObservationIgnored private var isDue = false
    @ObservationIgnored private var isAdded = false

    init(_ library: any Library, in place: ExtensionPlace, files: any FilesApp, defaults: UserDefaults) {
        self.library = library
        self.place = place
        self.files = files
        self.defaults = defaults
        isOn = defaults.bool(forKey: Self.key)
        if isOn {
            follow()
        } else if defaults.bool(forKey: Self.leavingKey) {
            // The app ended while it was being turned off, or that failed.
            Task { await turnOff() }
        }
    }

    func turnOn() async {
        guard !isOn, !isBusy else { return }
        isBusy = true
        failure = nil
        setOn(true)
        follow()
        while state == nil, isOn { try? await Task.sleep(for: .milliseconds(20)) }
        await finish()
        isBusy = false
        // It never got there, so it isn't on.
        if !isAdded {
            let reason = failure
            await turnOff()
            failure = [reason, failure].compactMap { $0 }.joined(separator: " ")
        }
    }

    /// Deletes the copies and their key also when the system doesn't take
    /// LocalGallery out of the Files app. The next launch tries that again.
    func turnOff() async {
        guard !isBusy else { return }
        isBusy = true
        failure = nil
        setOn(false)
        stop()
        await work?.value
        let steps: [() async throws -> Void] = [
            { [files] in try await files.remove() },
            { [place] in try FilesStore.clear(place.folder) },
            { [place] in try place.key.delete() },
        ]
        var isDone = true
        for step in steps {
            do {
                try await step()
            } catch {
                isDone = false
                Self.log.error("Not taken out of Files: \(String(describing: error), privacy: .public)")
            }
        }
        if isDone {
            defaults.removeObject(forKey: Self.leavingKey)
        } else {
            failure = "Not everything could be deleted for the Files app. Open LocalGallery again to try once more."
        }
        isAdded = false
        state = nil
        bytes = 0
        isTurnedOffInFiles = false
        isBusy = false
    }

    /// For another library, or none.
    func stop() {
        following?.cancel()
        work?.cancel()
    }

    /// Brings the copies up to date, and waits for it.
    func finish() async {
        guard isOn else { return }
        refresh()
        await work?.value
    }

    /// The person may have changed something in the Files app.
    func look() async {
        guard isOn else { return }
        isTurnedOffInFiles = await files.isTurnedOff()
    }

    private func setOn(_ isOn: Bool) {
        self.isOn = isOn
        defaults.set(isOn, forKey: Self.key)
        // Until all of it is deleted again.
        defaults.set(true, forKey: Self.leavingKey)
    }

    private func follow() {
        following?.cancel()
        following = Task { [weak self, library] in
            for await state in library.updates() {
                guard let self, !Task.isCancelled else { return }
                self.state = state
                refresh()
            }
        }
    }

    private func refresh() {
        isDue = true
        guard work == nil else { return }
        work = Task {
            while isDue, !Task.isCancelled {
                isDue = false
                // Sync changes many photos in a row.
                try? await Task.sleep(for: .seconds(isAdded ? 1 : 0))
                await publish()
            }
            work = nil
        }
    }

    private func publish() async {
        guard let state, !Task.isCancelled else { return }
        do {
            let store = FilesStore(folder: place.folder, key: try place.key.readOrMake())
            try await Self.write(state, from: library, to: store) { [weak self] in try await self?.show() }
            // Also when nothing changed since the last launch.
            if !isAdded { try await show() }
            bytes = store.content()?.bytes ?? 0
            failure = nil
        } catch is CancellationError {
        } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
            failure = "There isn’t enough room for copies of more photos."
        } catch {
            failure = "The Files app didn’t get the photos: \(error.localizedDescription)"
            Self.log.error("Files didn’t get the photos: \(String(describing: error), privacy: .public)")
        }
    }

    private func show() async throws {
        if !isAdded {
            try await files.add()
            isAdded = true
        }
        await files.refresh()
    }

    private nonisolated static func write(
        _ state: LibraryState, from library: any Library, to store: FilesStore,
        changed: @Sendable () async throws -> Void
    ) async throws {
        let plan = FilesPlan(state, room: room(taken: store.content()?.bytes ?? 0))
        try await store.write(plan) { photo in
            let file = try await SharedPhoto(photo: photo, library: library).file()
            do {
                let picture = try await library.picture(of: photo.id, edit: photo.shownEdit, size: .thumb)
                return FilesStore.Copy(file: file, picture: picture)
            } catch {
                await release(file, library)
                throw error
            }
        } release: {
            await release($0.file, library)
        } changed: {
            try await changed()
        }
    }

    private nonisolated static func release(_ file: URL, _ library: any Library) async {
        await library.release(file)
        // An edited photo is a file that `SharedPhoto` made, in a folder of its own.
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    /// How much the copies may take, so that the library keeps its room.
    private nonisolated static func room(taken: Int64) -> Int64 {
        let key = URLResourceKey.volumeAvailableCapacityForImportantUsageKey
        let home = URL.applicationSupportDirectory.deletingLastPathComponent()
        guard let free = try? home.resourceValues(forKeys: [key]).volumeAvailableCapacityForImportantUsage else {
            return FilesPlan.mostBytes
        }
        return free + taken - Self.free
    }
}
