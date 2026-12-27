import Foundation

/// A question only a person can answer, because devices changed the same thing
/// in different ways. Every device shows the same value until then, and one
/// answer clears the question everywhere.
public struct Review: Identifiable, Hashable, Codable, Sendable {
    public enum Question: Hashable, Codable, Sendable {
        /// Different edits of one photo, or an edit and `PhotoEdit.original`
        /// when a device went back to it. `combined` has both edits' steps when
        /// they can go together.
        case edits(photo: EntityID, options: [EditID], combined: EditSteps?)
        /// Different dates, places or captions. A field without a question has no options.
        case details(photo: EntityID, DetailOptions)
        /// Deleted on one device and changed on another, or erased on one and
        /// restored on another. The photo is back until then.
        case deleted(photo: EntityID, by: Author, change: Author, changed: [ChangedField])
        /// An album or folder that was deleted on one device and changed on
        /// another. It's back until then.
        case deletedAlbum(EntityID, by: Author, change: Author)
        case personName(person: EntityID, options: [ReviewOption<String>])
        /// Two people with one name, added on different devices.
        case samePerson(EntityID, EntityID)
    }

    public let id: String
    public var question: Question
    /// When the later of the changes was made.
    public var date: Date

    public init(id: String, question: Question, date: Date) {
        self.id = id
        self.question = question
        self.date = date
    }
}

public struct ReviewOption<Value: Hashable & Codable & Sendable>: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var value: Value
    public var author: Author
    /// Whether devices show this one now.
    public var isShown: Bool

    public init(id: String, value: Value, author: Author, isShown: Bool) {
        self.id = id
        self.value = value
        self.author = author
        self.isShown = isShown
    }
}

public struct DetailOptions: Hashable, Codable, Sendable {
    public var taken: [ReviewOption<CaptureDate>]
    public var place: [ReviewOption<Place>]
    public var caption: [ReviewOption<String>]

    public init(
        taken: [ReviewOption<CaptureDate>] = [], place: [ReviewOption<Place>] = [],
        caption: [ReviewOption<String>] = []
    ) {
        self.taken = taken
        self.place = place
        self.caption = caption
    }
}

public enum ChangedField: String, Hashable, Codable, Sendable {
    case edit, taken, place, caption, tags, people, album, favorite, restored
    /// Kept when the person chose from similar photos.
    case chosen
}

public enum ReviewAnswer: Hashable, Sendable {
    /// Shows this edit. The others stay among the photo's versions.
    case useEdit(EditID)
    /// Saves the edits' steps as a new version and shows it.
    case combineEdits
    /// Makes a second photo that shows the edit which isn't shown now.
    case keepBothEdits
    /// The IDs of the chosen options, for the fields that had a question.
    case useDetails(taken: String?, place: String?, caption: String?)
    case keepPhoto
    case deletePhoto
    case keepAlbum
    /// Deletes only the album or folder that the question is about.
    case deleteAlbum
    /// The ID of the chosen option.
    case useName(String)
    case mergePeople
    case keepPeopleApart
}
