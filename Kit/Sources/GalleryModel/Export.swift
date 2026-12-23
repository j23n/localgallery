import Foundation

/// What to copy out of the library.
public enum ExportSelection: Hashable, Sendable {
    /// The files go straight into the folder.
    case photos([EntityID])
    /// An album's photos, or a folder with everything in it. It gets a folder of its own.
    case album(EntityID)
    /// Every photo that isn't in Recently Deleted, hidden ones too, in folders
    /// by year and month, and a list of files for each album.
    case everything
}

public struct ExportProgress: Hashable, Sendable {
    public var done: Int
    public var total: Int
    public var failed: [ImportProgress.Failure]
    /// Where the files are.
    public var folder: URL

    public init(done: Int, total: Int, failed: [ImportProgress.Failure] = [], folder: URL) {
        self.done = done
        self.total = total
        self.failed = failed
        self.folder = folder
    }
}

/// One of the files that a photo is exported as.
public struct ExportFile: Sendable {
    public enum Part: Hashable, Sendable {
        case original
        /// Belongs to the original and shares its name: a Live Photo's video or a RAW file.
        case companion(fileExtension: String)
        /// The version that is shown.
        case edited(fileExtension: String)
    }

    public var part: Part
    /// Makes the file. There's none at the URL yet.
    public var write: @Sendable (URL) async throws -> Void

    public init(_ part: Part, write: @escaping @Sendable (URL) async throws -> Void) {
        self.part = part
        self.write = write
    }
}

/// Copies photos into a folder as plain files that other apps open: the
/// originals as they came, edited ones as another file next to them, and what
/// the library knows about each in an `.xmp` file. It never replaces a file.
public struct Exporter: Sendable {
    private let state: LibraryState
    private let now: Date
    private let files: @Sendable (Photo) async throws -> [ExportFile]

    /// - Parameter files: a photo's files, the original first.
    public init(state: LibraryState, now: Date, files: @escaping @Sendable (Photo) async throws -> [ExportFile]) {
        self.state = state
        self.now = now
        self.files = files
    }

    public func export(
        _ selection: ExportSelection, to folder: URL, report: @Sendable (ExportProgress) -> Void
    ) async throws {
        let plan = try plan(selection)
        try checkSpace(for: plan, in: folder)
        var target = folder
        if let name = plan.folder {
            target = folder.appendingPathComponent(FileNames(in: folder).free(name), isDirectory: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        }
        var progress = ExportProgress(done: 0, total: plan.groups.reduce(0) { $0 + $1.photos.count }, folder: target)
        report(progress)
        let people = Dictionary(state.people.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        /// Where each original went, for the albums' lists.
        var paths: [EntityID: String] = [:]
        for group in plan.groups {
            let place = group.path.reduce(target) { $0.appendingPathComponent($1, isDirectory: true) }
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            var names = FileNames(in: place)
            for photo in group.photos {
                try Task.checkCancellation()
                let name = names.take(for: photo)
                let sidecar = PhotoSidecar(photo, people: photo.people.compactMap { people[$0] })
                if try await write(photo, as: name, sidecar, to: place, &progress.failed) {
                    paths[photo.id] = (group.path + [name.original]).joined(separator: "/")
                }
                progress.done += 1
                report(progress)
            }
        }
        for list in plan.lists {
            let place = list.path.reduce(target) { $0.appendingPathComponent($1, isDirectory: true) }
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            let lines = list.photos.compactMap { paths[$0] }.map { $0 + "\n" }
            try Data(lines.joined().utf8).write(to: place.appendingPathComponent(list.name), options: .withoutOverwriting)
        }
    }

    /// Writes a photo's files. One that fails is left out and noted.
    /// - Returns: whether the original is there.
    private func write(
        _ photo: Photo, as name: FileNames.Name, _ sidecar: PhotoSidecar, to folder: URL,
        _ failed: inout [ImportProgress.Failure]
    ) async throws -> Bool {
        let parts: [ExportFile]
        do { parts = try await files(photo) } catch {
            failed.append(.init(name: name.original, reason: try reason(error, in: folder)))
            return false
        }
        var hasOriginal = false
        for file in parts {
            let fileName = name.of(file.part), url = folder.appendingPathComponent(fileName)
            do {
                do { try await file.write(url) } catch {
                    try? FileManager.default.removeItem(at: url)
                    throw error
                }
                if let taken = photo.taken?.date {
                    // Only nice to have: some disks don't keep it.
                    try? FileManager.default.setAttributes([.modificationDate: taken], ofItemAtPath: url.path)
                }
                if case .companion = file.part { continue }
                if file.part == .original { hasOriginal = true }
                try sidecar.data.write(to: folder.appendingPathComponent(fileName + ".xmp"), options: .withoutOverwriting)
            } catch {
                failed.append(.init(name: fileName, reason: try reason(error, in: folder)))
            }
        }
        return hasOriginal
    }

    /// Why one file failed. Throws when no other could work either.
    private func reason(_ error: any Error, in folder: URL) throws -> String {
        if error is CancellationError { throw error }
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace {
            throw LibraryError.failed("The disk is full. The photos exported so far are there.")
        }
        guard FileManager.default.fileExists(atPath: folder.path) else {
            throw LibraryError.failed("The folder isn’t there anymore. The photos exported so far may be in it.")
        }
        return error.localizedDescription
    }

    /// Only the originals count: how big the edited pictures get shows when they're made.
    private func checkSpace(for plan: Plan, in folder: URL) throws {
        let needed = plan.groups.reduce(Int64(0)) { $0 + $1.photos.reduce(0) { $0 + $1.originalBytes } }
        guard let free = Self.freeSpace(at: folder), free < needed else { return }
        func text(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        throw LibraryError.failed("There isn’t enough space there. The photos need \(text(needed)), and \(text(free)) are free.")
    }

    /// How much room there is for new files, as far as the system says.
    public static func freeSpace(at folder: URL) -> Int64? {
        let size = try? FileManager.default.attributesOfFileSystem(forPath: folder.path)[.systemFreeSize]
        guard let free = (size as? NSNumber)?.int64Value else { return nil }
        #if canImport(Darwin)
            // Counts what the system can delete, but is 0 on some external disks.
            let key = URLResourceKey.volumeAvailableCapacityForImportantUsageKey
            let more = try? folder.resourceValues(forKeys: [key]).volumeAvailableCapacityForImportantUsage
            return max(free, more ?? 0)
        #else
            return free
        #endif
    }

    // MARK: What goes where

    struct Plan: Hashable {
        /// A new folder for all of it.
        var folder: String?
        var groups: [Group] = []
        var lists: [List] = []

        struct Group: Hashable {
            var path: [String]
            var photos: [Photo]
        }

        /// A text file with the paths of an album's photos.
        struct List: Hashable {
            var path: [String]
            var name: String
            var photos: [EntityID]
        }
    }

    func plan(_ selection: ExportSelection) throws -> Plan {
        let photos = Dictionary(state.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var plan = Plan()
        switch selection {
        case .photos(let ids):
            plan.groups = [.init(path: [], photos: ids.compactMap { photos[$0] })]
        case .album(let id):
            guard let album = state.albums.first(where: { $0.id == id }) else { throw LibraryError.notFound }
            plan.folder = FileNames.clean(album.name)
            // What the app shows in it.
            walk(album, path: []) { album, path, name in
                plan.groups.append(
                    .init(path: album.id == id ? [] : path + [name], photos: album.photos.compactMap { photos[$0] }.browsable))
            }
        case .everything:
            var style = Date.ISO8601FormatStyle(timeZone: .current)
            style = style.year().month().day()
            plan.folder = "LocalGallery \(now.formatted(style))"
            // The oldest first, so that names stay the same when newer photos come.
            for month in Array(state.photos.filter { $0.trashed == nil }.reversed()).byMonth() {
                plan.groups.append(.init(path: ["Photos", String(month.year), month.id], photos: month.photos))
            }
            var names = FileNames()
            for album in state.albums(in: nil) {
                let own = names.take(FileNames.clean(album.name))
                walk(album, path: ["Albums"], name: own) { album, path, name in
                    plan.lists.append(.init(path: path, name: name + ".txt", photos: album.photos))
                }
            }
        }
        return plan
    }

    /// Goes through an album, or a folder with everything in it.
    /// - Parameter body: gets each album with its folder's path and its own name there.
    private func walk(
        _ album: Album, path: [String], name: String = "", depth: Int = 0,
        _ body: (_ album: Album, _ path: [String], _ name: String) -> Void
    ) {
        guard album.kind == .folder else { return body(album, path, name) }
        // Two devices can move two folders into each other.
        guard depth < 32 else { return }
        var names = FileNames()
        for child in state.albums(in: album.id) {
            let own = names.take(FileNames.clean(child.name))
            walk(child, path: name.isEmpty ? path : path + [name], name: own, depth: depth + 1, body)
        }
    }
}

/// The names that are used in a folder. Upper and lower case count as the
/// same, as on most disks.
struct FileNames {
    struct Name: Hashable {
        var stem: String
        /// The original's.
        var fileExtension: String

        var original: String { fileExtension.isEmpty ? stem : "\(stem).\(fileExtension)" }

        func of(_ part: ExportFile.Part) -> String {
            switch part {
            case .original: original
            case .companion(let fileExtension): "\(stem).\(fileExtension)"
            case .edited(let fileExtension): "\(stem) edited.\(fileExtension)"
            }
        }
    }

    /// Whole names, and what comes before each of their dots.
    private var used: Set<String> = []

    init() {}

    init(in folder: URL) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let name = Self.key(name)
            used.insert(name)
            for dot in name.indices where name[dot] == "." { used.insert(String(name[..<dot])) }
        }
    }

    private static func key(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }

    /// The name, or with a number when it's used.
    func free(_ name: String, besides suffix: String = "") -> String {
        var result = name
        var number = 2
        while used.contains(Self.key(result)) || used.contains(Self.key(result + suffix)) {
            result = "\(name) \(number)"
            number += 1
        }
        return result
    }

    mutating func take(_ name: String) -> String {
        let result = free(name)
        used.insert(Self.key(result))
        return result
    }

    /// A name for all files of a photo, so that they stay together.
    mutating func take(for photo: Photo) -> Name {
        let file = URL(fileURLWithPath: "/" + Self.clean(photo.name))
        let stem = free(file.deletingPathExtension().lastPathComponent, besides: " edited")
        used.insert(Self.key(stem))
        used.insert(Self.key(stem + " edited"))
        return Name(stem: stem, fileExtension: file.pathExtension)
    }

    /// Without what a disk or another system can't have in a name.
    static func clean(_ name: String) -> String {
        let forbidden = Set("/\\:*?\"<>|")
        var result = String(name.map { forbidden.contains($0) || $0.isNewline || $0 == "\0" ? "-" : $0 })
        // Names of more than 255 bytes don't work anywhere.
        if result.utf8.count > 180 {
            let end = result.lastIndex(of: ".").map { result[$0...] }.flatMap { $0.utf8.count <= 10 ? String($0) : nil } ?? ""
            while result.utf8.count + end.utf8.count > 180 { result.removeLast() }
            result += end
        }
        // One that starts with a dot is hidden, and Windows takes none that ends with one.
        result = result.trimmingCharacters(in: .whitespaces)
        while result.hasPrefix(".") { result.removeFirst() }
        while result.hasSuffix(".") { result.removeLast() }
        return result.isEmpty ? "Untitled" : result
    }
}

/// What the library knows about a photo, as an `.xmp` file that other photo
/// apps read. LocalGallery takes the tags, people and caption from it when it
/// imports the photo.
struct PhotoSidecar {
    let data: Data

    init(_ photo: Photo, people: [String]) {
        var fields = ""
        func list(_ name: String, _ kind: String, _ values: [String], attributes: String = "") {
            guard !values.isEmpty else { return }
            let items = values.map { "     <rdf:li\(attributes)>\(Self.escape($0))</rdf:li>\n" }.joined()
            fields += "   <\(name)>\n    <rdf:\(kind)>\n\(items)    </rdf:\(kind)>\n   </\(name)>\n"
        }
        func field(_ name: String, _ value: String) { fields += "   <\(name)>\(Self.escape(value))</\(name)>\n" }

        let paths = photo.tags + people.map { "People/" + $0.replacingOccurrences(of: "/", with: "-") }
        list("digiKam:TagsList", "Seq", paths)
        list("lr:hierarchicalSubject", "Bag", paths.map { $0.replacingOccurrences(of: "/", with: "|") })
        var words: [String] = []
        for word in paths.compactMap({ $0.split(separator: "/").last.map(String.init) }) where !words.contains(word) {
            words.append(word)
        }
        list("dc:subject", "Bag", words)
        if !photo.caption.isEmpty { list("dc:description", "Alt", [photo.caption], attributes: " xml:lang=\"x-default\"") }
        if let taken = photo.taken {
            let date = taken.date.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: taken.timeZone))
            field("exif:DateTimeOriginal", date)
            field("photoshop:DateCreated", date)
        }
        if let place = photo.place {
            field("exif:GPSLatitude", Self.degrees(place.latitude, "N", "S"))
            field("exif:GPSLongitude", Self.degrees(place.longitude, "E", "W"))
        }
        // The one mark of a good photo that most apps share.
        if photo.isFavorite { field("xmp:Rating", "5") }

        let spaces = [
            ("digiKam", "http://www.digikam.org/ns/1.0/"), ("lr", "http://ns.adobe.com/lightroom/1.0/"),
            ("dc", "http://purl.org/dc/elements/1.1/"), ("exif", "http://ns.adobe.com/exif/1.0/"),
            ("photoshop", "http://ns.adobe.com/photoshop/1.0/"), ("xmp", "http://ns.adobe.com/xap/1.0/"),
        ]
        let text = """
            <?xpacket begin="\u{FEFF}" id="W5M0MpCehiHzreSzNTczkc9d"?>
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
             <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
              <rdf:Description rdf:about=""\(spaces.map { "\n    xmlns:\($0.0)=\"\($0.1)\"" }.joined())>
            \(fields)  </rdf:Description>
             </rdf:RDF>
            </x:xmpmeta>
            <?xpacket end="w"?>

            """
        data = Data(text.utf8)
    }

    /// XMP has degrees and minutes, such as `47,27.390000N`.
    static func degrees(_ value: Double, _ positive: String, _ negative: String) -> String {
        // In whole millionths of a minute, so that it never says 60 minutes.
        let parts = Int64((abs(value) * 60_000_000).rounded())
        let rest = String(parts % 1_000_000)
        let zeros = String(repeating: "0", count: 6 - rest.count)
        return "\(parts / 60_000_000),\(parts / 1_000_000 % 60).\(zeros)\(rest)\(value < 0 ? negative : positive)"
    }

    private static func escape(_ text: String) -> String {
        // XML has no way to write most control characters.
        let allowed = text.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" }
        return String(String.UnicodeScalarView(allowed))
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
