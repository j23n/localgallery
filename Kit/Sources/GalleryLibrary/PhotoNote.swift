import Foundation
import GalleryModel
import SyncKit

/// What the library has to know about every photo all the time, besides what the
/// screens show. Everything else is in the ``CatalogIndex``.
struct PhotoNote: Hashable, Sendable {
    /// One of the photo's files.
    struct File: Hashable, Sendable {
        enum Kind: UInt8, Sendable { case thumb, preview, original }

        /// Stands for the file's reference, which takes much more room.
        var key: UInt64
        var size: Int64
        var kind: Kind
        /// Whether it's a picture of the photo without an edit.
        var isPlain: Bool
        var isHere: Bool
    }

    struct Flags: OptionSet, Hashable, Sendable {
        let rawValue: UInt64
        /// The person added a tag, or took one off.
        static let hasOwnTags = Flags(rawValue: 1)
        /// The person said something about who is on it.
        static let hasOwnPeople = Flags(rawValue: 2)
        /// The person chose from it and the photos like it.
        static let isChosen = Flags(rawValue: 4)
        /// There's something to ask, or the name of another device to show. So
        /// it's worked out again at each start.
        static let namesDevices = Flags(rawValue: 8)
        static let isTrashed = Flags(rawValue: 16), isHidden = Flags(rawValue: 32)
    }

    /// Changes whenever the entry does.
    var digest: UInt64
    /// The photo's `sortDate`, by which it's found in the list.
    var date: Date
    var flags: Flags = []
    /// As in ``PhotoEntry``.
    var tagged: Int
    var tagRound: String?
    var faced: String?
    var clues: [String]
    var files: [File]
    /// Everyone whom the photo's document names in some way.
    var people: [String]

    /// - Parameter coded: the entry as it's written down.
    init(_ entry: PhotoEntry, coded: Data) {
        digest = coded.digest
        date = entry.photo.sortDate
        (tagged, tagRound, faced, clues) = (entry.tagged, entry.tagRound, entry.faced, entry.clues)
        if entry.hasOwnTags { flags.insert(.hasOwnTags) }
        if entry.people.isPersonal { flags.insert(.hasOwnPeople) }
        if entry.isChosen { flags.insert(.isChosen) }
        if !entry.editors.isEmpty || !entry.contests.isEmpty || entry.comeback != nil { flags.insert(.namesDevices) }
        if entry.photo.trashed != nil { flags.insert(.isTrashed) }
        if entry.photo.isHidden { flags.insert(.isHidden) }
        files = entry.blobs.sorted { $0.key < $1.key }.map { name, blob in
            File(key: blob.key, size: Int64(blob.size), kind: File.kind(name), isPlain: !name.contains("."), isHere: entry.here.contains(name))
        }
        people = entry.people.everyone.sorted()
    }

    var hasPreview: Bool { files.contains { $0.kind == .preview && $0.isPlain && $0.isHere } }
}

extension PhotoNote.File {
    static func kind(_ name: String) -> Kind { name.hasPrefix("thumb") ? .thumb : name.hasPrefix("preview") ? .preview : .original }
}

extension Data {
    /// FNV-1a. It only has to notice a change that nobody made on purpose.
    fileprivate var digest: UInt64 { withUnsafeBytes { bytes in bytes.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 } } }
}

extension BlobReference {
    /// The same at every start.
    var key: UInt64 { Data(description.utf8).digest }
}

extension PhotoPeople {
    /// Everyone it names: who is on the photo, and who isn't.
    var everyone: Set<String> { faces.reduce(into: others) { all, marks in all.formUnion(marks.refused.union(marks.names.map(\.person))) } }
}

// MARK: Writing it down

extension ByteWriter {
    mutating func write(_ note: PhotoNote) {
        write(number: note.digest)
        write(date: note.date)
        write(number: note.flags.rawValue)
        write(signed: Int64(note.tagged))
        for text in [note.tagRound, note.faced] {
            write(byte: text == nil ? 0 : 1)
            if let text { write(shared: text) }
        }
        write(list: note.clues) { $0.write(text: $1) }
        write(list: note.files) { writer, file in
            writer.write(number: file.key)
            writer.write(signed: file.size)
            writer.write(byte: file.kind.rawValue | (file.isPlain ? 4 : 0) | (file.isHere ? 8 : 0))
        }
        write(list: note.people) { $0.write(shared: $1) }
    }
}

extension PhotoNote {
    init(_ reader: inout ByteReader) throws {
        digest = try reader.number()
        date = try reader.date()
        flags = Flags(rawValue: try reader.number())
        tagged = Int(clamping: try reader.signed())
        func text() throws -> String? { try reader.byte() == 0 ? nil : reader.sharedText() }
        tagRound = try text()
        faced = try text()
        clues = try reader.list { try $0.text() }
        files = try reader.list { reader in
            let key = try reader.number(), size = try reader.signed(), bits = try reader.byte()
            guard let kind = File.Kind(rawValue: bits & 3) else { throw CompactCoding.Mismatch() }
            return File(key: key, size: size, kind: kind, isPlain: bits & 4 != 0, isHere: bits & 8 != 0)
        }
        people = try reader.list { try $0.sharedText() }
    }
}
