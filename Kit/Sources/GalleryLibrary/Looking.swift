import Foundation
import GalleryModel
import SyncKit

/// What the app sees on a photo. Nil for what it didn't look for.
private struct Sight: Sendable {
    var tags: [String]?
    /// Nil when the photo had clues that are still good.
    var clues: Clues?
    var faces: [FoundFace]?
}

/// The app looks at the photos that nobody has looked at. It uses their
/// previews, so it needs no originals. That goes on beside an import, which
/// doesn't wait for it.
extension SyncedLibrary {
    private func wants(_ entry: PhotoEntry) -> (tags: Bool, faces: Bool) {
        wants(entry.photo, tagged: entry.tagged, entry.tagRound, isSeen: isSeen(entry.faced))
    }

    private func wants(_ photo: Photo, tagged: Int, _ tagRound: String?, isSeen: Bool) -> (tags: Bool, faces: Bool) {
        let isOutdated = catalog.library.isOutdated(tagRound)
        return (configuration.tagger.map { $0.version > tagged || isOutdated } == true && catalog.library.findsTags,
                configuration.faceFinder != nil && !isSeen && photo.kind != .video)
    }

    /// - Parameter faced: the round in which a photo was looked at for faces.
    private func isSeen(_ faced: String?) -> Bool { faceRound.map { round in faced.map { FacePrints.covers($0, round) } ?? false } ?? true }

    /// - Parameter preview: nil when it isn't here. Then there may still be clues.
    private func look(at preview: Data?, of entry: PhotoEntry) async throws -> Sight {
        let wanted = wants(entry)
        var sight = Sight()
        if wanted.tags, let tagger = configuration.tagger {
            // After a reset, it looks at the photo itself again.
            if !catalog.library.isOutdated(entry.tagRound), let known = try await clues(of: entry) { sight.tags = try await tagger.tags(for: known) } else if let preview {
                let clues = try await tagger.clues(in: preview)
                sight.tags = try await tagger.tags(for: clues)
                sight.clues = clues
            }
        }
        if wanted.faces, let preview { sight.faces = try await configuration.faceFinder?.faces(in: preview) }
        return sight
    }

    /// The steps that write down what was seen, first the photo's own.
    private func steps(_ sight: Sight, on photo: DocumentID) throws -> [Step] {
        let faces = try sight.faces.flatMap { found in try faceRound.map { try steps(found, on: photo, round: $0) } }, tags = sight.tags
        let version = configuration.tagger?.version ?? 0, round = catalog.library.tagRound, clues = sight.clues.flatMap(step)
        let own: Step = (photo, { document in
            if let tags { try Tags.note(tags, version: version, round: round, in: document) }
            if let clues { try document.put(Clues.field, clues.id.description) }
            try faces?.photo(document)
        })
        return [own] + [clues].compactMap(\.self) + (faces?.others ?? [])
    }

    func startLooking() {
        guard configuration.tagger != nil || configuration.faceFinder != nil else { return }
        looking.start { [weak self] isAskedAgain in await self?.lookAtPhotos(until: isAskedAgain) }
    }

    /// Runs an import. The app looks at its photos meanwhile, and counts as
    /// looking until the last one is in, also while it has caught up.
    nonisolated func whileLooking(_ work: () async throws -> Void) async throws {
        await countImport(1)
        do { try await work() } catch {
            await countImport(-1)
            throw error
        }
        await countImport(-1)
    }

    private func countImport(_ change: Int) {
        imports += change
        startLooking()
    }

    public func resumeLooking() {
        looksAnyway = true
        unreadable = []
        startLooking()
    }

    /// How far it is with all photos. Those are ready whose preview is here, or
    /// for tags also their clues.
    func looks() -> (tags: LookState, faces: LookState) {
        var tags = LookState(isRunning: searching?.tags == true), faces = LookState(isRunning: searching?.faces == true)
        let isOn = faceRound != nil
        // Nearly all photos have the same round.
        var rounds: [String?: Bool] = [:]
        for photo in catalog.photos where photo.trashed == nil {
            guard let note = catalog.notes[photo.id] else { continue }
            let isSeen = rounds[note.faced] ?? isSeen(note.faced), wanted = wants(photo, tagged: note.tagged, note.tagRound, isSeen: isSeen)
            rounds[note.faced] = isSeen
            let hasFailed = unreadable.contains(photo.id), hasPreview = note.hasPreview, isOutdated = catalog.library.isOutdated(note.tagRound)
            func count(_ state: inout LookState, _ isReady: Bool) {
                if hasFailed { state.failed += 1 } else if isReady { state.ready += 1 } else { state.away += 1 }
            }
            if wanted.tags { count(&tags, hasPreview || !isOutdated && !note.clues.isEmpty) } else if note.tagged > 0, !isOutdated { tags.done += 1 }
            if wanted.faces { count(&faces, hasPreview) } else if isOn, isSeen { faces.done += 1 }
        }
        if tags.ready > 0 { tags.pause = lookPause }
        if faces.ready > 0 { faces.pause = lookPause }
        return (tags, faces)
    }

    private func isOpen(_ photo: Photo) -> Bool {
        guard let note = catalog.notes[photo.id], photo.trashed == nil, !unreadable.contains(photo.id) else { return false }
        let wanted = wants(photo, tagged: note.tagged, note.tagRound, isSeen: isSeen(note.faced))
        return wanted.tags || wanted.faces
    }

    private func isOpen(_ entry: PhotoEntry) -> Bool {
        let wanted = wants(entry)
        return (wanted.tags || wanted.faces) && entry.photo.trashed == nil && !unreadable.contains(entry.photo.id)
    }

    /// Stops when it's asked for again, because then there may be newer photos.
    private func lookAtPhotos(until isAskedAgain: @escaping @Sendable () -> Bool) async {
        let before = (isSearching: searching != nil, pause: lookPause), waiting = looks()
        let hasTags = waiting.tags.ready > 0, hasFaces = waiting.faces.ready > 0
        guard hasTags || hasFaces else {
            // More is about to come in.
            if imports > 0, before.isSearching { return }
            // What was asked for while it looked was nothing new.
            searching = nil
            lookPause = nil
            looksAnyway = false
            if before.isSearching || before.pause != nil { await publish() }
            return
        }
        lookPause = reasonToPause()
        if lookPause == nil { searching = (searching?.tags == true || hasTags, searching?.faces == true || hasFaces) } else { searching = nil }
        if lookPause != before.pause || searching == nil && before.isSearching { await publish() }
        guard lookPause == nil else { return }
        // The newest first.
        var open = catalog.photos.filter(isOpen).map(\.id)[...]
        while !open.isEmpty, !isAskedAgain(), !Task.isCancelled, lookPause == nil {
            var batch: [Seen] = []
            // Or it seems to stand still when a look takes long.
            let start = ContinuousClock.now
            while batch.count < 20, start.duration(to: .now) < .seconds(2), let id = open.popFirst() {
                guard !Task.isCancelled, let entry = catalog.entry(id), isOpen(entry), let document = DocumentID(id) else { continue }
                do {
                    var preview: Data?
                    if let reference = entry.reference(.preview, nil), engine.isOnDevice(reference) { preview = try await engine.read(reference) }
                    let sight = try await look(at: preview, of: entry)
                    // One without its preview comes with a later download.
                    guard sight.tags != nil || sight.faces != nil else { continue }
                    try batch.append(Seen(steps: steps(sight, on: document), old: sight.clues == nil ? [] : clues(of: [id])))
                } catch is CancellationError { return } catch { unreadable.insert(id) }
            }
            lookPause = reasonToPause()
            guard !batch.isEmpty else { continue }
            await write(batch)
            await publishSometimes()
        }
        // Otherwise it goes on right away, or with the next photos of an import.
        if lookPause != nil || !isAskedAgain() && imports == 0 { searching = nil }
        if open.isEmpty, imports == 0 { looksAnyway = false }
        if searching == nil { await publish() } else { await publishSometimes() }
    }

    /// What to write down about one photo, all of it or nothing.
    private struct Seen {
        var steps: [Step]
        /// The clues that the new ones replace.
        var old: [DocumentID]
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

    /// Nothing talks it out of resting when it's too hot.
    private func reasonToPause() -> LookPause? {
        let pause = configuration.lookPause()
        return looksAnyway && pause != .tooHot ? nil : pause
    }

    /// Whether the device is hot or saves power.
    static var systemPause: LookPause? {
        #if canImport(Darwin)
        let process = ProcessInfo.processInfo
        return switch process.thermalState {
        case .critical: .tooHot
        case .serious: .hot
        default: process.isLowPowerModeEnabled ? .lowPower : nil
        }
        #else
        return nil
        #endif
    }
}
