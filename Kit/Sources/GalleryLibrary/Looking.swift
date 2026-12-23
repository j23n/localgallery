import Foundation
import GalleryModel
import SyncKit

/// What the app sees on a photo. Nil for what it didn't look for.
struct Sight: Sendable {
    var tags: [String]?
    var faces: [FoundFace]?
}

/// The app looks at a photo when it comes in, and afterwards at those that
/// nobody has looked at. It uses their previews, so it needs no originals.
extension SyncedLibrary {
    /// - Parameter entry: nil for a new photo.
    private func wants(_ entry: PhotoEntry?) -> (tags: Bool, faces: Bool) {
        let isImage = entry?.photo.kind != .video
        let isSeen = faceRound.map { round in entry?.faced.map { FacePrints.covers($0, round) } ?? false } ?? true
        return (configuration.tagger != nil && catalog.library.findsTags && (entry?.tagged ?? 0) < Tags.version,
                configuration.faceFinder != nil && !isSeen && isImage)
    }

    /// - Parameter entry: nil for a new photo.
    func look(at preview: Data, of entry: PhotoEntry? = nil, isVideo: Bool = false) async throws -> Sight {
        let wanted = wants(entry)
        var sight = Sight()
        if wanted.tags { sight.tags = try await TagNames.tags(for: configuration.tagger?.labels(in: preview) ?? []) }
        if wanted.faces, !isVideo { sight.faces = try await configuration.faceFinder?.faces(in: preview) }
        return sight
    }

    /// The steps that write down what was seen, first the photo's own.
    func steps(_ sight: Sight, on photo: DocumentID) throws -> [Step] {
        let faces = try sight.faces.flatMap { found in try faceRound.map { try steps(found, on: photo, round: $0) } }, tags = sight.tags
        let own: Step = (photo, { document in
            if let tags { try Tags.note(tags, in: document) }
            try faces?.photo(document)
        })
        return [own] + (faces?.others ?? [])
    }

    func startLooking() {
        guard configuration.tagger != nil || configuration.faceFinder != nil else { return }
        looking.start { [weak self] isAskedAgain in await self?.lookAtPhotos(until: isAskedAgain) }
    }

    /// How many photos wait for a look, for tags and for faces.
    func waitingForLook() -> (tags: Int, faces: Int) {
        var result = (tags: 0, faces: 0)
        for entry in catalog.photos.values where isOpen(entry) {
            let wanted = wants(entry)
            if wanted.tags { result.tags += 1 }
            if wanted.faces { result.faces += 1 }
        }
        return result
    }

    private func isOpen(_ entry: PhotoEntry) -> Bool {
        let wanted = wants(entry)
        return (wanted.tags || wanted.faces) && entry.photo.trashed == nil && !unreadable.contains(entry.photo.id)
    }

    /// Stops when it's asked for again, because then there may be newer photos.
    private func lookAtPhotos(until isAskedAgain: @escaping @Sendable () -> Bool) async {
        // The newest first.
        var open = catalog.photos.values.filter(isOpen).map(\.photo).sorted { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }.map(\.id)[...]
        guard !open.isEmpty else { return }
        var lastPublished = ContinuousClock.now
        while !open.isEmpty, !isAskedAgain(), !Task.isCancelled, !Self.needsRest {
            var batch: [[Step]] = []
            while batch.count < 20, let id = open.popFirst() {
                guard !Task.isCancelled, let entry = catalog.photos[id], isOpen(entry), let document = DocumentID(id) else { continue }
                // One without its preview comes with a later download.
                guard let preview = entry.reference(.preview, nil), engine.isOnDevice(preview) else { continue }
                do {
                    let sight = try await look(at: engine.read(preview), of: entry)
                    try batch.append(steps(sight, on: document))
                } catch is CancellationError { return } catch { unreadable.insert(id) }
            }
            guard !batch.isEmpty else { continue }
            await write(batch)
            if lastPublished.duration(to: .now) > .seconds(3) {
                await publish()
                lastPublished = .now
            }
        }
        await publish()
    }

    /// - Parameter batch: for each photo, the steps that go together.
    private func write(_ batch: [[Step]]) async {
        func write(_ steps: [Step]) async throws {
            try await engine.edit(steps)
            for step in steps { try await readAgain(step.id) }
        }
        do { try await write(batch.flatMap(\.self)) } catch {
            // One of them may have been erased meanwhile. The others get their turn.
            for steps in batch { do { try await write(steps) } catch { unreadable.insert(steps[0].id.description) } }
        }
    }

    /// Whether the device is hot or saves power.
    private static var needsRest: Bool {
        #if canImport(Darwin)
        let process = ProcessInfo.processInfo
        return process.isLowPowerModeEnabled || process.thermalState == .serious || process.thermalState == .critical
        #else
        return false
        #endif
    }
}
