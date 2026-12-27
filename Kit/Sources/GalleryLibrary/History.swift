import Automerge
import Foundation
import SyncKit

/// A device's ID and the time of a change it made.
struct Writer: Hashable, Codable, Sendable {
    var device: String?
    var date: Date
}

/// Who wrote what, read from a document's changes. Slow for a long history, so
/// it's only asked about a document with an open question.
struct History {
    private let document: Document
    /// Oldest first.
    private let changes: [Change]

    init(_ document: Document) {
        self.document = document
        changes = document.getHistory().compactMap { document.change(hash: $0) }
    }

    private func values(_ key: String, _ heads: Set<ChangeHash>) -> Set<Value> {
        heads.isEmpty ? [] : (try? document.getAllAt(obj: .ROOT, key: key, heads: heads)) ?? []
    }

    private func writer(_ change: Change) -> Writer { Writer(device: SyncEngine.writer(of: change.actorId), date: change.timestamp) }

    /// The last change that set a field to a value.
    private func change(of key: String, to value: String) -> Change? {
        let wanted: Set<Value> = [.Scalar(.String(value))]
        return changes.last { values(key, [$0.hash]) == wanted && values(key, Set($0.deps)) != wanted }
    }

    func writer(of key: String, _ value: String) -> Writer? { change(of: key, to: value).map(writer) }

    /// What was changed by devices that didn't know of a value of a field:
    /// the changed fields, and the last such change. What the app wrote by
    /// itself doesn't count, so each change has to set `touched`.
    func changed(unknownTo key: String, _ value: String, among fields: [String]) -> (fields: Set<String>, last: Writer?) {
        guard let start = change(of: key, to: value) else { return ([], nil) }
        var known: Set<ChangeHash> = [], open = [start.hash]
        while let hash = open.popLast() {
            if known.insert(hash).inserted { open += document.change(hash: hash)?.deps ?? [] }
        }
        var result: Set<String> = [], last: Writer?
        for change in changes where !known.contains(change.hash) && values("touched", [change.hash]) != values("touched", Set(change.deps)) {
            let changed = fields.filter { content($0, [change.hash]) != content($0, Set(change.deps)) }
            guard !changed.isEmpty else { continue }
            result.formUnion(changed)
            last = writer(change)
        }
        return (result, last)
    }

    private struct Content: Equatable {
        var values: Set<Value>
        var entries: [String: Value]
    }

    /// A field's value, with what's in it when it's a map.
    private func content(_ key: String, _ heads: Set<ChangeHash>) -> Content {
        let values = values(key, heads)
        guard case .Object(let id, .Map)? = values.first, let entries = try? document.mapEntriesAt(obj: id, heads: heads) else {
            return Content(values: values, entries: [:])
        }
        return Content(values: values, entries: Dictionary(entries, uniquingKeysWith: { a, _ in a }))
    }
}
