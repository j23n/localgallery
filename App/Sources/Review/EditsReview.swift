import GalleryModel
import SwiftUI

/// Two edits of one photo, or an edit and the original: side by side in a wide
/// window, one at a time in a narrow one.
struct EditsReview: View {
    fileprivate enum Choice: Hashable {
        case edit(EditID)
        case combined
    }

    @Environment(\.horizontalSizeClass) private var width
    let photo: Photo
    let options: [EditID]
    let combined: EditSteps?
    let answer: (ReviewAnswer) -> Void
    @State private var picked: Choice?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if width == .compact {
                        Color.clear
                            .aspectRatio(4 / 3, contentMode: .fit)
                            .overlay { picture(choice) }
                            .background(Design.grouped)
                            .clipShape(.rect(cornerRadius: Design.cardRadius))
                        ForEach(versions, id: \.self) { id in row(.edit(id)) }
                        if combined != nil { row(.combined) }
                    } else {
                        Text(photo.name).font(.subheadline).foregroundStyle(Design.ink2)
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(versions, id: \.self) { id in large(id) }
                        }
                        if combined != nil { row(.combined) }
                    }
                    if combined == nil { Text(whyNot).font(.footnote).foregroundStyle(Design.ink2) }
                    // Next to the buttons it would push the last choice off the screen.
                    if width == .compact { Text(note).font(.footnote).foregroundStyle(Design.ink2) }
                }
                .padding(16)
            }
            ReviewButtons(
                note: width == .compact ? nil : note,
                main: main, mainAction: { answer(choice.answer) },
                second: "Keep Both as Two Photos", secondAction: { answer(.keepBothEdits) })
        }
    }

    private var note: String { "What you don’t choose stays in the photo’s versions." }

    private var edits: [PhotoEdit] { versions.compactMap(edit) }

    /// The options that can be shown: the photo's edits, and the original.
    private var versions: [EditID] {
        options.filter { $0 == PhotoEdit.original || edit($0) != nil }
    }

    private var shown: EditID { photo.shownEdit ?? PhotoEdit.original }

    private func edit(_ id: EditID) -> PhotoEdit? { photo.edits.first { $0.id == id } }

    private var choice: Choice {
        picked ?? .edit(versions.first { $0 == shown } ?? versions.first ?? PhotoEdit.original)
    }

    private var main: String {
        switch choice {
        case .combined: "Use Combined Edit"
        case .edit(let id):
            "\(id == shown ? "Keep" : "Use") \(edit(id).map { name($0, noun: "Edit") } ?? "the Original")"
        }
    }

    private var whyNot: String {
        if versions.contains(PhotoEdit.original) {
            return "One device went back to the original while another edited it."
        }
        return edits.contains { $0.steps == nil }
            ? "One of them came in as a finished picture, so the two can’t be combined."
            : "Both changed the same thing, so the two can’t be combined."
    }

    /// The device, or the time as well when both came from one device.
    private func name(_ edit: PhotoEdit, noun: String = "edit") -> String {
        let same = edits.filter { $0.author.device == edit.author.device }.count > 1
        let name = "\(edit.author.device) \(noun)"
        return same ? "\(name), \(Words.when(edit.author.date))" : name
    }

    @ViewBuilder private func picture(_ choice: Choice) -> some View {
        switch choice {
        case .edit(let id):
            PictureView(
                key: PictureKey(photo.id, edit: id == PhotoEdit.original ? nil : id, size: .preview),
                contentMode: .fit, placeholder: .thumb)
        case .combined:
            if let combined { CombinedPicture(photo: photo, steps: combined, base: edits.first?.base) }
        }
    }

    private func large(_ id: EditID) -> some View {
        let isOn = choice == .edit(id)
        return Button {
            picked = .edit(id)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                Color.clear
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .overlay { picture(.edit(id)) }
                    .background(Design.grouped)
                    .clipShape(.rect(cornerRadius: 10))
                HStack(alignment: .top) {
                    texts(.edit(id))
                    Spacer(minLength: 0)
                    ChoiceMark(isOn: isOn)
                }
            }
            .padding(12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .chosen(isOn)
    }

    private func row(_ choice: Choice) -> some View {
        let isOn = self.choice == choice
        return Button {
            picked = choice
        } label: {
            HStack(spacing: 14) {
                Color.clear
                    .aspectRatio(width == .compact ? 1 : 15 / 11, contentMode: .fit)
                    .frame(minWidth: 56, maxWidth: width == .compact ? 56 : 150)
                    .overlay { picture(choice) }
                    .background(Design.grouped)
                    .clipShape(.rect(cornerRadius: 10))
                texts(choice)
                Spacer(minLength: 0)
                ChoiceMark(isOn: isOn)
            }
            .padding(12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .chosen(isOn)
    }

    @ViewBuilder private func texts(_ choice: Choice) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            switch choice {
            case .edit(let id):
                OptionTitle(isShown: id == shown) {
                    Text(edit(id).map { name($0) } ?? "Original").font(.subheadline.weight(.semibold))
                }
                if let edit = edit(id) {
                    Text(Words.steps(edit)).font(.subheadline)
                    Text(Words.when(edit.author.date)).font(.caption).foregroundStyle(Design.ink2)
                } else {
                    Text("As it was imported").font(.subheadline)
                }
            case .combined:
                Text("Combine both").font(.subheadline.weight(.semibold))
                ForEach(edits) { edit in
                    Text("\(Words.steps(edit)) from \(edit.author.device)").font(.caption)
                        .foregroundStyle(Design.ink2)
                }
            }
        }
        .multilineTextAlignment(.leading)
    }
}

extension EditsReview.Choice {
    fileprivate var answer: ReviewAnswer {
        switch self {
        case .edit(let id): .useEdit(id)
        case .combined: .combineEdits
        }
    }
}

/// How both edits would look together, drawn before anyone saves it.
private struct CombinedPicture: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo
    let steps: EditSteps
    let base: EditID?
    @State private var bitmap: Bitmap?

    var body: some View {
        ZStack {
            if let bitmap {
                Image(decorative: bitmap.image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else {
                ProgressView()
            }
        }
        .task(id: steps) {
            guard let data = try? await library.library.picture(of: photo.id, edit: base, size: .preview) else {
                return
            }
            let steps = steps
            bitmap = await Task.detached {
                Renderer.image(from: data).flatMap { Renderer.bitmap(steps, of: $0, longestSide: 1200) }
            }.value
        }
    }
}

extension View {
    /// A card that shows whether it's the chosen one.
    func chosen(_ isOn: Bool) -> some View {
        card()
            .overlay {
                if isOn {
                    RoundedRectangle(cornerRadius: Design.cardRadius).strokeBorder(Design.accent, lineWidth: 2)
                }
            }
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// An option's title, and whether it's the one that shows now: after the title,
/// or under it if both don't fit in one line.
struct OptionTitle<Title: View>: View {
    let isShown: Bool
    @ViewBuilder let title: Title

    var body: some View {
        if isShown {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { content }
                VStack(alignment: .leading, spacing: 2) { content }
            }
        } else {
            title
        }
    }

    @ViewBuilder private var content: some View {
        title
        Text("Showing now").font(.caption.weight(.medium)).foregroundStyle(Design.accentText)
    }
}

/// The answers at the bottom of a question: under each other in a narrow
/// window, in a row where they fit.
struct ReviewButtons: View {
    @Environment(\.horizontalSizeClass) private var width
    var note: String?
    let main: String
    let mainAction: () -> Void
    let second: String
    let secondAction: () -> Void
    var secondColor = Design.ink

    var body: some View {
        Group {
            if width == .compact {
                column
            } else {
                ViewThatFits(in: .horizontal) {
                    row
                    column
                }
            }
        }
        .padding(16)
    }

    private var column: some View {
        VStack(spacing: 10) {
            if let note { Text(note).font(.footnote).foregroundStyle(Design.ink2) }
            Button(main, action: mainAction).buttonStyle(MainButtonStyle(isWide: true))
            Button(second, action: secondAction).buttonStyle(SecondButtonStyle(isWide: true, color: secondColor))
        }
    }

    private var row: some View {
        HStack(spacing: 10) {
            if let note {
                Text(note).font(.footnote).foregroundStyle(Design.ink2)
                    .frame(minWidth: 160, idealWidth: 160, maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer()
            }
            Button(second, action: secondAction).buttonStyle(SecondButtonStyle(color: secondColor)).fixedSize()
            Button(main, action: mainAction).buttonStyle(MainButtonStyle()).fixedSize()
        }
    }
}
