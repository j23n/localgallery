import Automerge
import Foundation
import GalleryModel
import SyncKit

/// What the person changes. Each is one transaction in SyncKit.
extension SyncedLibrary {
    typealias Step = (id: DocumentID, change: @Sendable (Document) throws -> Void)

    public func perform(_ change: LibraryChange) async throws {
        do {
            _ = await recoverIndex()
            do { try await apply(change) } catch LibraryError.notFound {
                // Maybe the index failed just then.
                guard await recoverIndex() else { throw LibraryError.notFound }
                try await apply(change)
            }
            _ = await recoverIndex()
        } catch SyncError.deleted { throw LibraryError.notFound } catch let error as SyncError {
            throw LibraryError.failed(Self.sentence(error))
        }
        wake()
    }

    private func apply(_ change: LibraryChange) async throws {
        switch change {
        case .setFavorite(let ids, let value): try await edit(ids) { try $0.put("favorite", value) }
        case .setHidden(let ids, let value): try await edit(ids) { try $0.put("hidden", value) }
        case .addTag(let ids, let tag): try await edit(ids) { try $0.put(tag, in: "tags", Mark.me) }
        case .removeTag(let ids, let tag):
            // Kept as a no, so that the app doesn't add it again.
            try await edit(ids) { document in
                guard let map = document.map("tags"), document.string(tag, in: map) != nil else { return }
                try document.put(tag, in: "tags", Mark.no)
            }
        case .setFindsTags(let value):
            guard let main = Layout.main else { throw LibraryError.notFound }
            try await run(main) { try $0.put("findsTags", value) }
            startLooking()
        case .resetTags(let reset):
            guard let main = Layout.main else { throw LibraryError.notFound }
            let round = Face.newID(), own = reset == .everything ? photos(with: .hasOwnTags) : []
            // It isn't a change to these photos by the person: one that another
            // device deletes meanwhile doesn't come back for it.
            let library: Step = (main, { try $0.put(Tags.round, round) })
            let photos: [Step] = try own.map { try (documentID($0), { try Tags.forget(in: $0) }) }
            try await run([library] + photos)
            startLooking()
        case .setTaken(let id, let date): try await edit([id]) { try $0.set("taken", date?.text) }
        case .setTimes(let dates): try await run(dates.flatMap { id, date in try steps([id]) { try $0.put("taken", date.text) } })
        case .setPlace(let ids, let place): try await edit(ids) { try StoredPlace.set(place, in: $0) }
        case .setPlaces(let places): try await run(places.flatMap { id, place in try steps([id]) { try StoredPlace.set(place, in: $0) } })
        case .forgetPlaces(let ids): try await edit(ids) { try StoredPlace.take(nil, in: $0) }
        case .setCaption(let id, let caption): try await edit([id]) { try $0.set("caption", caption.isEmpty ? nil : caption) }

        case .saveEdit(let id, let steps, let base): try await save(steps, base: base, of: id)
        case .showEdit(let id, let edit):
            if let edit, try !entry(id).photo.edits.contains(where: { $0.id == edit }) { throw LibraryError.notFound }
            try await self.edit([id]) { try $0.put("edit", edit ?? StoredEdit.original) }

        case .trash(let ids): try await trash(ids)
        case .chooseSimilar(let keep, let trash): try await choose(keep, trash)
        case .restore(let ids): try await restore(ids)
        case .erase(let ids):
            let known = try ids.filter(catalog.has).map(documentID)
            try await erase(known)

        case .makeAlbum(let id, let name, let kind, let parent):
            let order = place(0)
            try await run(documentID(id)) { document in
                try document.put("name", name)
                try document.put("kind", kind.rawValue)
                try document.put("order", order)
                try document.set("parent", parent)
            }
        case .renameAlbum(let id, let name): try await album(id) { try $0.put("name", name) }
        case .moveAlbum(let id, let spot):
            guard catalog.albums[id] != nil else { throw LibraryError.notFound }
            if let parent = spot.parent {
                guard catalog.albums[parent]?.album.kind == .folder else { throw LibraryError.notFound }
                var above: String? = parent
                while let next = above {
                    guard next != id else { throw LibraryError.failed("A folder can’t go into itself.") }
                    above = catalog.parent(of: next)
                }
            }
            try await run(moves([id], to: spot))
        case .removeFolder(let id):
            guard let folder = catalog.albums[id]?.album, folder.kind == .folder else { throw LibraryError.notFound }
            // The folder is still there as the neighbor that they go before.
            let inside = neighbors(in: id).sorted(by: Album.isInOrder).map(\.id)
            let steps = try moves(inside, to: AlbumSpot(parent: catalog.parent(of: id), before: id)).filter { $0.id.description != id }
            let gone = try documentID(id)
            try await engine.edit(steps, deleting: [gone])
            try await refresh(steps.map(\.id) + [gone])
        case .deleteAlbum(let id):
            guard catalog.albums[id] != nil else { throw LibraryError.notFound }
            var gone = [id], index = 0
            while index < gone.count {
                gone += catalog.albums.keys.filter { catalog.parent(of: $0) == gone[index] && !gone.contains($0) }
                index += 1
            }
            let ids = try gone.map(documentID)
            try await engine.edit([], deleting: ids)
            try await refresh(ids)
        case .addToAlbum(let id, let photos):
            let places = photos.indices.map(place)
            try await album(id) { document in
                guard let map = document.map("photos") else { return }
                for (photo, place) in zip(photos, places) where document.string(photo, in: map) == nil { try document.put(photo, in: "photos", place) }
            }
        case .removeFromAlbum(let id, let photos): try await album(id) { for photo in photos { try $0.put(photo, in: "photos", nil) } }
        case .setAlbumCover(let id, let photo): try await album(id) { try $0.put("cover", photo) }

        case .addPerson(let ids, let choice):
            let person = try person(choice)
            let missing = try ids.filter { try !entry($0).people.all(root: known).contains(person.id) }
            guard !missing.isEmpty else { return }
            let text = try StoredPerson(person: person.id, by: Mark.me).text()
            try await run(person.steps + steps(missing) { try $0.put(person.id, in: "people", text) })
        case .removePerson(let ids, let who, let choice):
            let same = same(as: who), root = catalog.root(who), instead = try choice.map(person)
            guard instead?.id != root else { return }
            let text = try instead.map { try StoredPerson(person: $0.id, by: Mark.me).text() }
            let changes = try ids.flatMap { id -> [Step] in
                let people = try entry(id).people, all = people.all(root: known)
                let faces = people.shown(root: known).filter { ($0.person ?? guess(id, $0.id)) == root }.compactMap { people.marks($0.id) }
                guard !faces.isEmpty || all.contains(root) else { return [] }
                let isThere = instead.map { all.contains($0.id) } ?? false
                return try steps([id]) { document in
                    for face in faces {
                        try PhotoPeople.unname(face, root, in: document)
                        if let instead { try PhotoPeople.name(face, instead.id, same: instead.same, in: document) }
                    }
                    try PhotoPeople.remove(same, in: document)
                    if faces.isEmpty, !isThere, let instead { try document.put(instead.id, in: "people", text) }
                }
            }
            guard !changes.isEmpty else { return }
            try await run((instead?.steps ?? []) + changes)
        case .addFace(let id, let face, let area, let choice):
            guard let area = area.inside else { throw LibraryError.failed("That’s outside the photo.") }
            let person = try person(choice), text = try StoredFace(area, by: Mark.me).text()
            let marks = PhotoPeople.Marks(ids: [face], area: area, by: Mark.me, names: [], refused: [], isFound: false)
            try await run(person.steps + steps([id]) { document in
                try document.put(face, in: "faces", text)
                try PhotoPeople.name(marks, person.id, same: person.same, in: document)
            })
        case .nameFace(let id, let face, let choice):
            let marks = try marks(face, on: id), person = try person(choice)
            try await run(person.steps + steps([id]) { try PhotoPeople.name(marks, person.id, same: person.same, in: $0) })
        case .unnameFace(let id, let face):
            let marks = try marks(face, on: id)
            guard let person = try entry(id).people.shown(root: known).first(where: { $0.id == marks.ids[0] })?.person ?? guess(id, marks.ids[0]) else { return }
            try await edit([id]) { try PhotoPeople.unname(marks, person, in: $0) }
        case .removeFace(let id, let face):
            let marks = try marks(face, on: id)
            try await edit([id]) { try PhotoPeople.erase(marks, in: $0) }
        case .nameFaces(let faces, let choice):
            let person = try person(choice)
            try await run(person.steps + each(faces) { try PhotoPeople.name($0, person.id, same: person.same, in: $1) })
        case .checkFaces(let who, let are, let areNot):
            let person = try person(.known(who)), wrong = Set(areNot.map(\.face))
            try await run(each(are + areNot) { marks, document in
                if marks.ids.contains(where: wrong.contains) { try PhotoPeople.unname(marks, person.id, in: document) } else {
                    try PhotoPeople.name(marks, person.id, same: person.same, in: document)
                }
            })
        case .removeFaces(let faces): try await run(each(faces) { try PhotoPeople.erase($0, in: $1) })
        case .setFindsFaces(let value):
            guard let main = Layout.main else { throw LibraryError.notFound }
            let token = value ? Face.newID() : ""
            guard value == (catalog.library.faceRound ?? "").isEmpty || catalog.library.faceRound == nil else { return }
            try await run(main) { try $0.put("faceRound", token) }
            try await dropOldPrints()
            startLooking()
        case .resetFaces(let reset):
            try await resetFaces(reset)
            try await dropOldPrints()
            startLooking()

        case .renamePerson(let id, let name): try await person(id) { try $0.put("name", name) }
        case .setPersonHidden(let id, let value): try await person(id) { try $0.put("hidden", value) }
        case .setPersonFeatured(let id, let value): try await person(id) { try $0.put("featured", value) }
        case .setPersonCover(let id, let photo):
            _ = try entry(photo)
            try await person(id) { try $0.put("cover", photo) }
        case .setPersonContact(let id, let link):
            let text = try link.map { try StoredContact($0).text() }
            try await person(id) { try $0.set("contact", text) }
        case .setPersonPeopleID(let id, let peopleID): try await person(id) { try $0.set("peopleID", peopleID) }
        case .mergePeople(let into, let from): try await merge(from, into: into)

        case .setMemoriesHidden(let ids, let isHidden):
            guard let main = Layout.main else { throw LibraryError.notFound }
            try await run(main) { document in for id in ids { try document.put(id, in: "hiddenMemories", isHidden ? Mark.me : nil) } }

        case .answer(let reviewID, let answer): try await self.answer(reviewID, answer)
        }
    }

    // MARK: Writing

    /// Runs steps in one transaction and reads the documents again.
    private func run(_ steps: [Step]) async throws {
        guard !steps.isEmpty else { return }
        try await engine.edit(steps)
        try await refresh(steps.map(\.id))
    }

    private func run(_ id: DocumentID, _ change: @escaping @Sendable (Document) throws -> Void) async throws { try await run([(id, change)]) }

    /// Changes photos. Each notes that a person changed it, so that a deletion
    /// that didn't know brings it back.
    private func edit(_ ids: [String], _ change: @escaping @Sendable (Document) throws -> Void) async throws { try await run(steps(ids, change)) }

    private func steps(_ ids: [String], _ change: @escaping @Sendable (Document) throws -> Void) throws -> [Step] {
        try ids.map { id in
            _ = try entry(id)
            return try (documentID(id), Self.personal(change))
        }
    }

    private static func personal(_ change: @escaping @Sendable (Document) throws -> Void) -> @Sendable (Document) throws -> Void {
        let touch = UUID().uuidString.lowercased()
        return { document in
            try change(document)
            try document.put("touched", touch)
        }
    }

    private func album(_ id: String, _ change: @escaping @Sendable (Document) throws -> Void) async throws {
        guard catalog.albums[id] != nil else { throw LibraryError.notFound }
        try await run(documentID(id), change)
    }

    private func person(_ id: String, _ change: @escaping @Sendable (Document) throws -> Void) async throws {
        guard catalog.people[id] != nil else { throw LibraryError.notFound }
        try await run(documentID(id), change)
    }

    private func photos(with flag: PhotoNote.Flags) -> [String] { catalog.notes.filter { $0.value.flags.contains(flag) }.map(\.key) }

    /// What's in a folder, or at the top for nil.
    private func neighbors(in parent: String?) -> [Album] {
        catalog.albums.values.map(\.album).filter { catalog.parent(of: $0.id) == parent }
    }

    /// Puts albums and folders into a place, one behind the other.
    private func moves(_ ids: [String], to spot: AlbumSpot) throws -> [Step] {
        let orders = Album.orders(placing: ids, before: spot.before, among: neighbors(in: spot.parent)), parent = spot.parent
        return try orders.sorted { $0.key < $1.key }.map { id, order in
            let isMoved = ids.contains(id)
            return (try documentID(id), { document in
                if isMoved, document.string("parent") != parent { try document.set("parent", parent) }
                try document.put("order", order)
            })
        }
    }

    /// A place at the end of an order, as text: the time, then a number.
    private func place(_ index: Int) -> String {
        func pad(_ number: Int, _ length: Int) -> String {
            let text = String(number)
            return String(repeating: "0", count: max(0, length - text.count)) + text
        }
        return pad(Int(configuration.now().timeIntervalSince1970 * 1000), 14) + "-" + pad(index, 6)
    }

    private func trash(_ ids: [String]) async throws { try await run(trashing(ids) { _ in }) }

    /// - Parameter note: what else to write into each photo's document.
    private func trashing(_ ids: [String], _ note: @escaping @Sendable (Document) throws -> Void) async throws -> [Step] {
        let device = try await deviceID(), at = Stamp.text(configuration.now())
        return try ids.map { id in
            _ = try entry(id)
            return try (documentID(id), { document in
                try note(document)
                try document.put("trashed", StoredTrash(at: at, device: device, seen: document.strings("touched")).text())
            })
        }
    }

    /// Settles a group of similar photos. One that's restored later doesn't
    /// open the group again, so those in Recently Deleted are noted too.
    private func choose(_ keep: [String], _ trash: [String]) async throws {
        // Another device may have erased some meanwhile.
        let keep = keep.filter(catalog.has), trash = trash.filter { catalog.has($0) && !keep.contains($0) }
        let isPicked = !trash.isEmpty
        let kept = try steps(keep) { document in
            try document.put(PhotoEntry.chosen, true)
            // A frame of a burst that the grid left out has to show now.
            if isPicked, document.flag("pick") == false { try document.put("pick", true) }
        }
        try await run(kept + trashing(trash) { try $0.put(PhotoEntry.chosen, true) })
    }

    private func restore(_ ids: [String]) async throws {
        let device = try await deviceID(), at = Stamp.text(configuration.now())
        var steps: [Step] = []
        for id in ids {
            _ = try entry(id)
            let document = try documentID(id), erasure = try await engine.revival(of: document).map(StoredRestore.erasure)
            let restored = try StoredRestore(at: at, device: device, erasure: erasure).text()
            steps.append((document, Self.personal {
                try $0.set("trashed", nil)
                try $0.put("restored", restored)
            }))
        }
        try await run(steps)
    }

    /// This device's ID, or the one it will have in a vault.
    func deviceID() async throws -> String { await engine.devices().first(where: \.isThisDevice)?.id ?? "" }

    // MARK: Edits

    private func save(_ steps: EditSteps, base: EditID?, of id: String) async throws {
        guard !steps.isEmpty else {
            if let base { return try await edit([id]) { try $0.put("edit", base) } }
            return try await edit([id]) { try $0.put("edit", StoredEdit.original) }
        }
        let entry = try entry(id), document = try documentID(id), new = UUID().uuidString.lowercased()
        let stored = try StoredEdit(at: Stamp.text(configuration.now()), device: await deviceID(), from: entry.photo.shownEdit.map { [$0] } ?? [],
                                    base: base ?? StoredEdit.original, steps: steps).text()
        // The pictures go first: nothing shows an edit before its pictures
        // are there, and other devices see it without the original.
        let source = try await self.base(entry, base)
        for size in [PictureSize.thumb, .preview] {
            try await engine.attach(configuration.renderer(source, steps, size.longestSide), to: document, as: PhotoEntry.blob(size, new))
        }
        try await edit([id]) {
            try $0.put(new, in: "edits", stored)
            try $0.put("edit", new)
        }
    }

    // MARK: People

    private func resetFaces(_ reset: LookReset) async throws {
        guard let main = Layout.main else { throw LibraryError.notFound }
        // Off stays off.
        let round = (catalog.library.faceRound ?? "").isEmpty ? nil : Face.newID()
        guard reset == .everything else {
            if let round { try await run(main) { try $0.put("faceRound", round) } }
            return
        }
        let apart = catalog.library.apart, gone = try catalog.people.keys.map(documentID)
        let library: Step = (main, { document in
            if let round { try document.put("faceRound", round) }
            for pair in apart { try document.put(pair, in: "apart", nil) }
        })
        // As with the tags, it's no change to these photos by the person.
        let photos: [Step] = try photos(with: .hasOwnPeople).map { try (documentID($0), { try PhotoPeople.forget(in: $0) }) }
        let steps = [library] + photos
        try await engine.edit(steps, deleting: gone)
        try await refresh(steps.map(\.id) + gone)
    }

    /// The person that one became part of, if there is one.
    private func known(_ id: String) -> String? { catalog.people[id] == nil ? nil : catalog.root(id) }

    /// The person and everyone who became part of them.
    private func same(as id: String) -> Set<String> {
        let root = catalog.root(id)
        return Set(catalog.people.keys.filter { catalog.root($0) == root }).union([id])
    }

    /// Who the person means, with the step that makes someone new.
    private func person(_ choice: PersonChoice) throws -> (id: String, same: Set<String>, steps: [Step]) {
        switch choice {
        case .known(let id):
            guard let root = known(id) else { throw LibraryError.notFound }
            return (root, same(as: root), [])
        case .new(let id, let name, let link, let peopleID):
            let contact = try link.map { try StoredContact($0).text() }
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines), document = try documentID(id)
            guard document.kind == Layout.person, !name.isEmpty else { throw LibraryError.failed("A person needs a name.") }
            let step: Step = (document, {
                try $0.put("name", name)
                try $0.set("contact", contact)
                try $0.set("peopleID", peopleID)
            })
            return (id, [id], [step])
        }
    }

    /// Who the app says a face is.
    private func guess(_ photo: String, _ face: String) -> String? { catalog.sorted.guesses[FaceRef(photo: photo, face: face)].flatMap(known) }

    /// One step for each photo, that changes several of its faces. Those that
    /// are gone meanwhile are left out.
    private func each(_ faces: [FaceRef], _ change: @escaping @Sendable (PhotoPeople.Marks, Document) throws -> Void) throws -> [Step] {
        try Dictionary(grouping: faces, by: \.photo).sorted { $0.key < $1.key }.flatMap { photo, faces -> [Step] in
            guard let people = catalog.entry(photo)?.people else { return [] }
            let marks = faces.compactMap { people.marks($0.face) }
            return marks.isEmpty ? [] : try steps([photo]) { document in for one in marks { try change(one, document) } }
        }
    }

    private func marks(_ face: String, on photo: String) throws -> PhotoPeople.Marks {
        guard let marks = try entry(photo).people.marks(face) else { throw LibraryError.notFound }
        return marks
    }

    private func merge(_ from: String, into: String) async throws {
        guard from != into, catalog.people[from] != nil, catalog.people[into] != nil else { throw LibraryError.notFound }
        let from = catalog.root(from), into = catalog.root(into)
        guard from != into else { return }
        let old = try documentID(from), new = try documentID(into)
        let mark: Step = (old, { try $0.put("merged", into) })
        var steps = [mark]
        // Who they are in the address book goes along, unless the other is linked too.
        if catalog.people[into]?.person.contact == nil, let link = catalog.people[from]?.person.contact {
            let text = try StoredContact(link).text()
            steps.append((new, { try $0.put("contact", text) }))
        }
        // And who they are in the People app.
        if catalog.people[into]?.person.peopleID == nil, let peopleID = catalog.people[from]?.person.peopleID {
            steps.append((new, { try $0.put("peopleID", peopleID) }))
        }
        try await run(steps)
    }

    // MARK: Answers

    private func answer(_ reviewID: String, _ answer: ReviewAnswer) async throws {
        // Another device may have answered it meanwhile.
        guard let review = broadcast.current?.reviews.first(where: { $0.id == reviewID }) else { throw LibraryError.notFound }
        switch (review.question, answer) {
        case (.edits(let photo, let options, _), .useEdit(let edit)) where options.contains(edit):
            try await self.edit([photo]) { try $0.put("edit", edit) }
        case (.edits(let photo, let options, let combined?), .combineEdits):
            let base = try entry(photo).photo.edits.first { $0.id == options[0] }?.base
            try await save(combined, base: base, of: photo)
        case (.edits(let photo, let options, _), .keepBothEdits):
            try await split(photo, options)
        case (.details(let photo, let options), .useDetails(let taken, let place, let caption)):
            func check<Value>(_ options: [ReviewOption<Value>], _ choice: String?) throws -> String? {
                guard !options.isEmpty else { return nil }
                guard let choice, options.contains(where: { $0.id == choice }) else { throw LibraryError.failed("Choose one of each first.") }
                return choice
            }
            let chosen = try [("taken", check(options.taken, taken)), ("place", check(options.place, place)), ("caption", check(options.caption, caption))]
            try await edit([photo]) { document in for (key, value) in chosen { if let value { try document.put(key, value) } } }
        case (.deleted(let photo, _, _, _), .keepPhoto): try await restore([photo])
        case (.deleted(let photo, _, _, _), .deletePhoto): try await trash([photo])
        case (.deletedAlbum(let id, _, _), .keepAlbum):
            guard let deletion = catalog.albums[id]?.comeback?.deletion else { throw LibraryError.notFound }
            try await album(id) { try $0.put("kept", deletion) }
        case (.deletedAlbum(let id, _, _), .deleteAlbum):
            // What's in a folder may be new, so it moves to the top level.
            let document = try documentID(id)
            try await engine.edit([], deleting: [document])
            try await refresh([document])
        case (.personName(let id, let options), .useName(let name)) where options.contains { $0.id == name }:
            try await person(id) { try $0.put("name", name) }
        case (.samePerson(let a, let b), .mergePeople): try await merge(max(a, b), into: min(a, b))
        case (.samePerson(let a, let b), .keepPeopleApart):
            guard let main = Layout.main else { throw LibraryError.notFound }
            try await run(main) { try $0.put(LibraryEntry.pair(a, b), in: "apart", Mark.me) }
        default: throw LibraryError.notFound
        }
    }

    /// Makes a second photo for each edit that isn't shown. Its ID comes from
    /// the original and the edit, so two devices that answer the same way make
    /// the same photo.
    private func split(_ id: String, _ options: [EditID]) async throws {
        let entry = try entry(id), document = try documentID(id)
        let shown = try await engine.read(document) { $0.string("edit") } ?? nil
        guard let shown, let content = try await engine.read(document, { try PhotoCopy($0) }) else { throw LibraryError.notFound }
        var steps: [Step] = [(document, Self.personal {
            try $0.put("edit", shown)
            // They look alike, and the person just said to keep both.
            try $0.put(PhotoEntry.chosen, true)
        })]
        for edit in options where edit != shown {
            guard let copy = Layout.photoID(hash: entry.hash, variant: edit) else { continue }
            steps.append((copy, { try content.write(to: $0, showing: edit) }))
        }
        try await run(steps)
    }
}

/// What a second photo with the same original starts with.
private struct PhotoCopy: Sendable {
    private var fields: [String: ScalarValue] = [:]
    private var maps: [String: [String: ScalarValue]] = [:]

    init(_ document: Document) throws {
        for (key, value) in try document.mapEntries(obj: .ROOT) {
            switch value {
            case .Scalar(let scalar): fields[key] = scalar
            case .Object(let id, .Map):
                for (entry, value) in try document.mapEntries(obj: id) { if case .Scalar(let scalar) = value { maps[key, default: [:]][entry] = scalar } }
            default: break
            }
        }
        for key in ["edit", "touched", "trashed", "restored", FacePrints.field, Clues.field] { fields[key] = nil }
        // The other app's photo stays with the first.
        for key in fields.keys where key.hasPrefix(StoredSource.prefix) { fields[key] = nil }
    }

    func write(to document: Document, showing edit: EditID) throws {
        for (key, value) in fields.sorted(by: { $0.key < $1.key }) { try document.put(obj: .ROOT, key: key, value: value) }
        for (key, entries) in maps {
            guard let map = document.map(key) else { continue }
            for (entry, value) in entries.sorted(by: { $0.key < $1.key }) { try document.put(obj: map, key: entry, value: value) }
        }
        try document.put("edit", edit)
        try document.put(PhotoEntry.chosen, true)
    }
}
