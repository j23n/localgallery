import Foundation
import GalleryModel
import SyncKit

/// What the app sees on a photo. Nil for what it didn't look for.
struct Sight: Sendable {
    var tags: [String]?
    /// Nil when the photo had clues that are still good.
    var clues: Clues?
    var faces: [FoundFace]?
}

/// The app looks at a photo when it comes in, and afterwards at those that
/// nobody has looked at. It uses their previews, so it needs no originals.
extension SyncedLibrary {
    /// - Parameter entry: nil for a new photo.
    private func wants(_ entry: PhotoEntry?) -> (tags: Bool, faces: Bool) {
        let isImage = entry?.photo.kind != .video
        let isSeen = faceRound.map { round in entry?.faced.map { FacePrints.covers($0, round) } ?? false } ?? true
        return (configuration.tagger.map { $0.version > entry?.tagged ?? 0 } == true && catalog.library.findsTags,
                configuration.faceFinder != nil && !isSeen && isImage)
    }

    /// - Parameters:
    ///   - preview: nil when it isn't here. Then there may still be clues.
    ///   - entry: nil for a new photo.
    func look(at preview: Data?, of entry: PhotoEntry? = nil, isVideo: Bool = false) async throws -> Sight {
        let wanted = wants(entry)
        var sight = Sight()
        if wanted.tags, let tagger = configuration.tagger {
            if let known = try await clues(of: entry) { sight.tags = try await tagger.tags(for: known) } else if let preview {
                let clues = try await tagger.clues(in: preview)
                sight.tags = try await tagger.tags(for: clues)
                sight.clues = clues
            }
        }
        if wanted.faces, !isVideo, let preview { sight.faces = try await configuration.faceFinder?.faces(in: preview) }
        return sight
    }

    /// The steps that write down what was seen, first the photo's own.
    func steps(_ sight: Sight, on photo: DocumentID) throws -> [Step] {
        let faces = try sight.faces.flatMap { found in try faceRound.map { try steps(found, on: photo, round: $0) } }, tags = sight.tags
        let version = configuration.tagger?.version ?? 0, clues = sight.clues.flatMap(step)
        let own: Step = (photo, { document in
            if let tags { try Tags.note(tags, version: version, in: document) }
            if let clues { try document.put(Clues.field, clues.id.description) }
            try faces?.photo(document)
        })
        return [own] + [clues].compactMap(\.self) + (faces?.others ?? [])
    }

    func startLooking() {
        guard configuration.tagger != nil || configuration.faceFinder != nil else { return }
        looking.start { [weak self] isAskedAgain in await self?.lookAtPhotos(until: isAskedAgain) }
    }

    /// Photos that wait for a look. Those are ready whose preview is here, or
    /// for tags also their clues.
    struct WaitingForLook {
        var tags = 0, faces = 0, readyForTags = 0, readyForFaces = 0
    }

    func waitingForLook() -> WaitingForLook {
        var result = WaitingForLook()
        for entry in catalog.photos.values where isOpen(entry) {
            let wanted = wants(entry)
            let hasPreview = entry.here.contains(PhotoEntry.blob(.preview, nil))
            if wanted.tags {
                result.tags += 1
                if hasPreview || !entry.clues.isEmpty { result.readyForTags += 1 }
            }
            if wanted.faces {
                result.faces += 1
                if hasPreview { result.readyForFaces += 1 }
            }
        }
        return result
    }

    static func progress(_ done: Int, _ ready: Int) -> LookProgress? {
        done + ready > 0 ? LookProgress(done: done, total: done + ready) : nil
    }

    private func isOpen(_ entry: PhotoEntry) -> Bool {
        let wanted = wants(entry)
        return (wanted.tags || wanted.faces) && entry.photo.trashed == nil && !unreadable.contains(entry.photo.id)
    }

    /// Stops when it's asked for again, because then there may be newer photos.
    private func lookAtPhotos(until isAskedAgain: @escaping @Sendable () -> Bool) async {
        // The newest first.
        var open = catalog.photos.values.filter(isOpen).map(\.photo).sorted { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }.map(\.id)[...]
        guard !open.isEmpty else {
            // What was asked for while it looked was nothing new.
            if looked != nil {
                looked = nil
                await publish()
            }
            return
        }
        var lastPublished = ContinuousClock.now
        while !open.isEmpty, !isAskedAgain(), !Task.isCancelled, !Self.needsRest {
            var batch: [Seen] = []
            while batch.count < 20, let id = open.popFirst() {
                guard !Task.isCancelled, let entry = catalog.photos[id], isOpen(entry), let document = DocumentID(id) else { continue }
                do {
                    var preview: Data?
                    if let reference = entry.reference(.preview, nil), engine.isOnDevice(reference) { preview = try await engine.read(reference) }
                    let sight = try await look(at: preview, of: entry)
                    // One without its preview comes with a later download.
                    guard sight.tags != nil || sight.faces != nil else { continue }
                    try batch.append(Seen(steps: steps(sight, on: document), old: sight.clues == nil ? [] : clues(of: [id]),
                                          hasTags: sight.tags != nil, hasFaces: sight.faces != nil))
                } catch is CancellationError { return } catch { unreadable.insert(id) }
            }
            guard !batch.isEmpty else { continue }
            await write(batch)
            looked = ((looked?.tags ?? 0) + batch.count(where: \.hasTags), (looked?.faces ?? 0) + batch.count(where: \.hasFaces))
            if lastPublished.duration(to: .now) > .seconds(3) {
                await publish()
                lastPublished = .now
            }
        }
        // Otherwise it goes on right away.
        if !isAskedAgain() { looked = nil }
        await publish()
    }

    /// What to write down about one photo, all of it or nothing.
    private struct Seen {
        var steps: [Step]
        /// The clues that the new ones replace.
        var old: [DocumentID]
        /// What it was looked at for.
        var hasTags: Bool, hasFaces: Bool
    }

    private func write(_ batch: [Seen]) async {
        func write(_ batch: [Seen]) async throws {
            let steps = batch.flatMap(\.steps)
            try await engine.edit(steps, deleting: batch.flatMap(\.old))
            for step in steps { try await readAgain(step.id) }
        }
        do { try await write(batch) } catch {
            // One of them may have been erased meanwhile. The others get their turn.
            for seen in batch { do { try await write([seen]) } catch { unreadable.insert(seen.steps[0].id.description) } }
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
