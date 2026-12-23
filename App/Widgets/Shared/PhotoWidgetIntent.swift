import AppIntents
import GalleryWidgets

/// The names under which the system knows the widgets.
enum WidgetKind {
    static let photos = "Photos"
    static let memories = "Memories"
}

/// The settings of a photo widget. The app has them too, to see which photos
/// its widgets need.
struct PhotoWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Photos"
    static let description = IntentDescription("Shows a photo from your library, a new one every hour.")

    @Parameter(title: "Show")
    var choice: ChoiceEntity?

    @Parameter(title: "Name and Date", default: true)
    var showsCaption: Bool

    var choiceID: WidgetChoice.ID { choice?.id ?? WidgetChoice.all.id }
}

struct ChoiceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Photos"
    static let defaultQuery = ChoiceQuery()

    let id: String
    let name: String
    let detail: String

    init(_ choice: WidgetChoice) {
        id = choice.id
        name = choice.name
        let kind =
            switch choice.kind {
            case .all, .favorites: "Library"
            case .album: "Album"
            case .person: "Person"
            case .tag: "Tag"
            }
        detail = choice.path.map { "\(kind) in \($0)" } ?? kind
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(detail)")
    }
}

struct ChoiceQuery: EntityStringQuery {
    /// An album that was deleted stays the widget's choice. Without it, the
    /// widget would go on with all photos.
    func entities(for identifiers: [ChoiceEntity.ID]) async throws -> [ChoiceEntity] {
        let choices = Self.choices
        return identifiers.map { id in
            ChoiceEntity(choices.first { $0.id == id } ?? WidgetChoice(id: id, name: "Not in the library"))
        }
    }

    func entities(matching text: String) async throws -> [ChoiceEntity] {
        Self.choices.filter { $0.name.localizedStandardContains(text) }.map(ChoiceEntity.init)
    }

    func suggestedEntities() async throws -> [ChoiceEntity] { Self.choices.map(ChoiceEntity.init) }

    func defaultResult() async -> ChoiceEntity? { ChoiceEntity(.all) }

    private static var choices: [WidgetChoice] { WidgetPlace.content()?.choices ?? [.all, .favorites] }
}
