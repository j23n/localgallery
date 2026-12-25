import GalleryModel
import SwiftUI

/// Asks what a reset of faces or tags forgets.
struct ResetSheet: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let kind: LookKind
    @State private var reset = Launch.reset ?? .found

    var body: some View {
        #if os(macOS)
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.title2.bold())
                choices
                HStack(alignment: .top, spacing: 12) { lists }.fixedSize(horizontal: false, vertical: true)
                note
                HStack(spacing: 10) {
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }
                        .buttonStyle(SecondButtonStyle())
                        .keyboardShortcut(.cancelAction)
                    button
                }
            }
            .padding(24)
            .frame(width: 560)
            .background(Design.background)
            .foregroundStyle(Design.ink)
        #else
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        choices
                        lists
                        note
                    }
                    .padding(16)
                }
                .scrollBounceBehavior(.basedOnSize)
                .safeAreaInset(edge: .bottom) { button.padding(16) }
                .background(Design.background)
                .foregroundStyle(Design.ink)
                .navigationTitle(title)
                .inlineTitle()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            }
            .presentationDetents([.large])
        #endif
    }

    private var isFaces: Bool { kind == .faces }
    private var title: String { "Reset \(kind.name)" }
    private var look: Look { Look(kind, library.state) }

    // MARK: Parts

    private var choices: some View {
        VStack(spacing: 0) {
            choice(
                .found, "Keep what I did",
                isFaces
                    ? "Forgets what LocalGallery found itself, and looks again."
                    : "Forgets the tags that LocalGallery found itself, and looks again.")
            Divider()
            choice(
                .everything, "Delete everything",
                isFaces
                    ? "Your people and names go too, as if you had never named anyone."
                    : "The tags that you added go too.")
        }
        .card()
    }

    private func choice(_ value: LookReset, _ name: String, _ text: String) -> some View {
        Button {
            reset = value
        } label: {
            HStack(alignment: .top, spacing: 12) {
                ChoiceMark(isOn: reset == value)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).fontWeight(.semibold)
                    Text(text).font(.callout).foregroundStyle(Design.ink2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(14)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(reset == value ? .isSelected : [])
    }

    @ViewBuilder private var lists: some View {
        list("Stays", "checkmark", Design.accentText, stays)
        list("Goes", "minus", Design.destructive, goes)
    }

    private func list(_ title: String, _ symbol: String, _ color: Color, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: symbol).font(.caption.bold()).foregroundStyle(color).frame(width: 14)
                        .accessibilityHidden(true)
                    Text(line).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    private var stays: [String] {
        switch (kind, reset) {
        case (.faces, .found):
            [
                "Your people and their names", "Faces that you named or marked", "Faces that you removed stay away",
                "Your answers about who it isn’t",
            ]
        case (.faces, .everything): ["Your photos, albums and tags", "Your contacts"]
        case (.tags, .found):
            ["The tags that you added", "Tags that you removed stay away", "Your photos, albums and people"]
        case (.tags, .everything): ["Your photos, albums and people", "Captions, dates and places"]
        }
    }

    private var goes: [String] {
        let people = library.state.people.count
        return switch (kind, reset) {
        case (.faces, .found):
            ["Faces without a name", "Names that LocalGallery suggested", "What it learned about faces"]
        case (.faces, .everything):
            [
                people == 1 ? "1 person with a name" : "All \(people.formatted()) people and their names",
                "All faces, also those that you marked", "Links to your contacts", "Your answers about who it isn’t",
            ]
        case (.tags, .found): ["The tags that LocalGallery found"]
        case (.tags, .everything):
            [
                "All tags, also those that you added", "Tags that came with an import",
                "Which tags you removed",
            ]
        }
    }

    private var note: some View {
        let state = look.state
        let count = state.done + state.waiting + state.failed
        let next =
            look.isOn
            ? "LocalGallery then looks at \(Words.photos(count)) again."
            : "LocalGallery looks again once you turn on “\(kind.setting)”."
        return Text("This counts for all your devices. \(next)\(reset == .everything ? " You can’t undo it." : "")")
            .font(.callout)
            .foregroundStyle(Design.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var button: some View {
        let isAll = reset == .everything
        return Button(isAll ? (isFaces ? "Delete People and Faces" : "Delete All Tags") : title) {
            library.send(look.reset(reset))
            dismiss()
        }
        .buttonStyle(MainButtonStyle(isWide: isWide, isDestructive: isAll))
    }

    private var isWide: Bool {
        #if os(macOS)
            false
        #else
            true
        #endif
    }
}
