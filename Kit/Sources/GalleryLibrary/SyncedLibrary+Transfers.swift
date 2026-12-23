import Foundation
import GalleryModel
import SyncKit

/// Files going up and coming down. They run apart from sync and from each
/// other, so that a long upload holds up neither a change nor a thumbnail.
extension SyncedLibrary {
    /// Has both look for what there is to do, now or once more after what they
    /// do now.
    func startTransfers() {
        uploads.start { [weak self] _ in await self?.noting(\.upload) { try await $0.sendFiles() } }
        downloads.start { [weak self] isAskedAgain in await self?.noting(\.download) { try await $0.fetchPictures(until: isAskedAgain) } }
    }

    /// Keeps what went wrong, until the next time works.
    private func noting(_ failure: WritableKeyPath<TransferFailures, String?>, _ body: @Sendable (isolated SyncedLibrary) async throws -> Void) async {
        let old = transferFailures[keyPath: failure]
        do {
            try await body(self)
            transferFailures[keyPath: failure] = nil
        } catch is CancellationError { return } catch { transferFailures[keyPath: failure] = Self.sentence(error) }
        if transferFailures[keyPath: failure] != old { await showPhase() }
    }

    private func sendFiles() async throws {
        await noteUploads()
        guard status.upload != nil else { return }
        // Says how far it is while it runs.
        let progress = Task { [weak self] in
            while true {
                try await Task.sleep(for: .seconds(5))
                await self?.noteUploads()
            }
        }
        defer { progress.cancel() }
        let result: Result<Void, any Error>
        do { result = .success(_ = try await engine.uploadBlobs()) } catch { result = .failure(error) }
        await noteUploads()
        try result.get()
    }

    func noteUploads() async {
        let blobs = (try? await engine.blobsToUpload()) ?? [], left = blobs.reduce(Int64(0)) { $0 + Int64($1.size) }
        let isNews = waiting != Set(blobs)
        waiting = Set(blobs)
        uploadTotal = left == 0 ? 0 : max(uploadTotal, left)
        let upload = left == 0 ? nil : Transfer(done: uploadTotal - left, total: uploadTotal)
        guard isNews || upload != status.upload else { return }
        status.upload = upload
        await publish()
    }

    /// Fetches what every device has: thumbnails first, then previews, and the
    /// originals where they're kept. Stops when it's asked for again, because
    /// then there may be something that goes first. Leaves some room on the
    /// device, so what doesn't fit is only fetched when it's opened.
    private func fetchPictures(until isAskedAgain: @escaping @Sendable () -> Bool) async throws {
        try await makeRoom()
        let wanted = fitting(missingPictures())
        guard !wanted.isEmpty else { return }
        try await withThrowingTaskGroup(of: String.self) { group in
            var next = wanted.makeIterator(), count = 0
            func add() {
                guard !isAskedAgain(), let file = next.next() else { return }
                group.addTask { [engine] in
                    // One that isn't there yet comes with a later sync.
                    do { try await engine.download(file.blob) } catch is SyncError {}
                    return file.photo
                }
            }
            for _ in 0..<6 { add() }
            while let photo = try await group.next() {
                try Task.checkCancellation()
                if let entry = catalog.photos[photo] { catalog.photos[photo]?.photo.onDevice = onDevice(entry) }
                count += 1
                if count % 20 == 0 { await publish() }
                add()
            }
        }
        await publish()
    }

    private func missingPictures() -> [StoredFile] {
        var result: [StoredFile] = [], known: Set<BlobReference> = []
        let entries = catalog.photos.values.sorted { ($0.photo.sortDate, $0.photo.id) > ($1.photo.sortDate, $1.photo.id) }
        func want(_ isWanted: (String) -> Bool) {
            for entry in entries {
                for (name, blob) in entry.blobs where isWanted(name) && known.insert(blob).inserted && !engine.isOnDevice(blob) { result.append(StoredFile(photo: entry.photo.id, blob: blob, isThumb: name.hasPrefix("thumb"))) }
            }
        }
        want { $0 == "thumb" || $0.hasPrefix("thumb.") }
        want { $0 == "preview" || $0.hasPrefix("preview.") }
        if keepsOriginals { want { _ in true } }
        return result
    }
}

/// Sentences about what went wrong last.
struct TransferFailures {
    var upload: String?, download: String?
    var first: String? { upload ?? download }
}

/// Work that runs once at a time. When it's asked for while it runs, it runs
/// once more afterwards.
final class Repeating: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var isAskedAgain = false, isStopped = false

    /// - Parameter work: gets a function that says whether it was asked for
    ///   again meanwhile.
    func start(_ work: @escaping @Sendable (_ isAskedAgain: @escaping @Sendable () -> Bool) async -> Void) {
        lock.withLock {
            guard !isStopped else { return }
            guard task == nil else {
                isAskedAgain = true
                return
            }
            task = Task {
                repeat { await work { self.lock.withLock { self.isAskedAgain } } } while goesOn()
            }
        }
    }

    /// Ends the work in one step with looking whether it was asked for again, so
    /// that nothing is lost.
    private func goesOn() -> Bool {
        lock.withLock {
            guard isAskedAgain, !isStopped else {
                task = nil
                return false
            }
            isAskedAgain = false
            return true
        }
    }

    /// Waits until the work is done that was asked for before.
    func finish() async { await lock.withLock { task }?.value }

    /// Stops the work, and takes no more.
    func stop() async {
        let last = lock.withLock {
            isStopped = true
            task?.cancel()
            return task
        }
        await last?.value
    }
}
