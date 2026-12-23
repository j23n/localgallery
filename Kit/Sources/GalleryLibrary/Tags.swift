import Automerge
import Foundation
import GalleryModel

/// Says what's on a photo. The app uses `SystemTagger`.
public protocol PhotoTagger: Sendable {
    /// The names of what it sees in a JPEG, as the classifier calls them.
    func labels(in picture: Data) async throws -> [String]
}

/// A photo's tags, as its document has them.
struct Tags {
    /// Raise it to have every photo looked at again, such as after a change to
    /// `TagNames`.
    static let version = 1
    /// Holds the version that looked at the photo.
    static let field = "tagged"

    /// In the order of their names.
    var all: [String] = []
    /// Those that only the app found.
    var found: Set<String> = []

    /// One that a person added stays when another device said no at the same time.
    init(_ document: Document) {
        guard let map = document.map("tags") else { return }
        for tag in document.keys(obj: map) {
            let marks = document.strings(tag, in: map)
            if marks.contains(Mark.me) {
                all.append(tag)
            } else if marks.contains(Mark.auto), !marks.contains(Mark.no) {
                all.append(tag)
                found.insert(tag)
            }
        }
        all.sort()
    }

    /// Writes down what the app found. What the person said stays, and what an
    /// earlier look found and this one didn't goes.
    static func note(_ found: [String], in document: Document) throws {
        guard let map = document.map("tags") else { return }
        let before = document.keys(obj: map).filter { document.strings($0, in: map) == [Mark.auto] }
        for tag in before where !found.contains(tag) { try document.put(tag, in: "tags", nil) }
        for tag in found where document.string(tag, in: map) == nil { try document.put(tag, in: "tags", Mark.auto) }
        try document.put(obj: .ROOT, key: field, value: .Int(Int64(version)))
    }
}

/// The app finds tags when a photo comes in, and afterwards for those that
/// nobody has looked at. It uses their previews, so it needs no originals.
extension SyncedLibrary {
    /// Nil when nobody looks.
    func tags(in preview: Data) async throws -> [String]? {
        guard let tagger = configuration.tagger, catalog.library.findsTags else { return nil }
        return try await TagNames.tags(for: tagger.labels(in: preview))
    }

    func startTagging() {
        guard configuration.tagger != nil else { return }
        tagging.start { [weak self] isAskedAgain in await self?.tagPhotos(until: isAskedAgain) }
    }

    /// The photos to look at, in no order.
    func untagged() -> [PhotoEntry] {
        guard configuration.tagger != nil, catalog.library.findsTags else { return [] }
        return catalog.photos.values.filter(isUntagged)
    }

    private func isUntagged(_ entry: PhotoEntry) -> Bool {
        entry.tagged < Tags.version && entry.photo.trashed == nil && !untaggable.contains(entry.photo.id)
    }

    /// Stops when it's asked for again, because then there may be newer photos.
    private func tagPhotos(until isAskedAgain: @escaping @Sendable () -> Bool) async {
        // The newest first.
        var open = untagged().map(\.photo).sorted { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }.map(\.id)[...]
        guard !open.isEmpty else { return }
        var lastPublished = ContinuousClock.now
        while !open.isEmpty, !isAskedAgain(), !Task.isCancelled, !Self.needsRest {
            var steps: [Step] = []
            while steps.count < 20, let id = open.popFirst() {
                guard !Task.isCancelled, let entry = catalog.photos[id], isUntagged(entry), let document = DocumentID(id) else { continue }
                // One without its preview comes with a later download.
                guard let preview = entry.reference(.preview, nil), engine.isOnDevice(preview) else { continue }
                do {
                    guard let found = try await tags(in: engine.read(preview)) else { return }
                    steps.append((document, { try Tags.note(found, in: $0) }))
                } catch is CancellationError { return } catch { untaggable.insert(id) }
            }
            guard !steps.isEmpty else { continue }
            await write(steps)
            if lastPublished.duration(to: .now) > .seconds(3) {
                await publish()
                lastPublished = .now
            }
        }
        await publish()
    }

    private func write(_ steps: [Step]) async {
        do {
            try await engine.edit(steps)
            for step in steps { try await readAgain(step.id) }
        } catch {
            // One of them may have been erased meanwhile. The others get their turn.
            for step in steps {
                do {
                    try await engine.edit([step])
                    try await readAgain(step.id)
                } catch { untaggable.insert(step.id.description) }
            }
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
