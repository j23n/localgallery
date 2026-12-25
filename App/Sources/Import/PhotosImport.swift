import Foundation
import GalleryModel
import Observation

/// An import from Apple Photos, or from what stands in for it. It goes on while
/// its window is closed.
@MainActor @Observable
final class PhotosImport {
    enum Step: String, CaseIterable, Comparable {
        case look, album, copy, check

        static func < (a: Step, b: Step) -> Bool {
            (allCases.firstIndex(of: a) ?? 0) < (allCases.firstIndex(of: b) ?? 0)
        }
    }

    private let outside: any OutsideLibrary
    private let library: any Library

    var step = Step.look
    private(set) var contents: OutsideContents?
    /// How many photos it has looked at.
    private(set) var looked: (done: Int, total: Int)?
    /// The photos that are in the library already.
    private(set) var known: Set<OutsidePhoto.ID> = []
    /// What the import still has to copy, and the room for it.
    private(set) var room = Room()
    /// How far the copy is, or how the last one ended.
    private(set) var progress: OutsideProgress?
    private(set) var check: OutsideCheck?
    private(set) var isRunning = false
    /// A sentence about what went wrong last.
    private(set) var failure: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    struct Room: Equatable {
        var needed: Int64 = 0
        var free: Int64?
        /// Files whose size Photos doesn't know.
        var unknown = 0

        var isTight: Bool { free.map { $0 < needed + reserve } ?? false }
        /// What an import leaves free.
        let reserve: Int64 = 10_000_000_000
    }

    init(from outside: any OutsideLibrary, into library: any Library) {
        self.outside = outside
        self.library = library
    }

    /// Whether photos are being copied.
    var isCopying: Bool { isRunning && step == .copy }

    // MARK: Steps

    /// Starts when the person asks for it the first time. The window also opens
    /// to show what else the app works on, and then nothing asks for access to
    /// the photos.
    func open() { if contents == nil, !isRunning { start() } }

    /// Looks, then goes to the step from the launch arguments.
    private func start() {
        look {
            switch Launch.importStep {
            case nil, .look: break
            case .album: self.step = .album
            case .copy: self.copy()
            case .check: self.compare()
            }
        }
    }

    /// Reads what there is. Nothing is copied.
    func look(then next: (() -> Void)? = nil) {
        run {
            self.contents = nil
            let contents = try await self.outside.contents { done, total in
                Task { @MainActor in if self.isRunning { self.looked = (done, total) } }
            }
            await self.note(contents)
        } then: {
            next?()
        }
    }

    private func note(_ contents: OutsideContents) async {
        let known = await library.imported(from: contents)
        let folder = URL.applicationSupportDirectory
        room = await Task.detached {
            var room = Room(free: Exporter.freeSpace(at: folder))
            for photo in contents.photos where !known.contains(photo.id) {
                room.needed += photo.bytes
                room.unknown += photo.files.count { $0.bytes == nil }
            }
            return room
        }.value
        self.known = known
        self.contents = contents
    }

    /// Copies an album, or everything.
    func copy(album: OutsideAlbum.ID? = nil) {
        guard let contents else { return }
        step = .copy
        copied = album
        progress = nil
        run {
            // Or the Mac goes to sleep in the middle of it.
            let activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiated, reason: "Importing photos")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                for try await progress in self.library.importPhotos(contents, from: self.outside, album: album) {
                    self.progress = progress
                }
            } catch {
                await self.note(contents)
                throw error
            }
            await self.note(contents)
        }
    }

    /// The album that was copied last; nil for everything.
    private(set) var copied: OutsideAlbum.ID?

    /// Whether the last copy went through to its end.
    var isCopied: Bool { !isRunning && failure == nil && progress.map { $0.done == $0.total } ?? false }

    /// Looks at Photos again, so that what's new there counts too, then compares.
    func compare() {
        step = .check
        check = nil
        run {
            let contents = try await self.outside.contents { _, _ in }
            await self.note(contents)
            for try await check in self.library.check(contents) { self.check = check }
        }
    }

    /// Looks again and copies what's new or changed.
    func catchUp() {
        step = .copy
        copied = nil
        progress = nil
        run {
            let contents = try await self.outside.contents { _, _ in }
            await self.note(contents)
        } then: {
            self.copy()
        }
    }

    func pause() { task?.cancel() }

    private func run(_ work: @escaping @MainActor () async throws -> Void, then next: (() -> Void)? = nil) {
        guard !isRunning else { return }
        isRunning = true
        failure = nil
        looked = nil
        task = Task {
            var isDone = false
            do {
                try await work()
                isDone = !Task.isCancelled
            } catch is CancellationError {} catch { failure = error.localizedDescription }
            isRunning = false
            if isDone { next?() }
        }
    }
}
