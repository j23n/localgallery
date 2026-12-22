import GalleryModel
import SwiftUI

/// Two edits of one photo: side by side in a wide window, one at a time in a narrow one.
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
                        picture(choice).frame(height: 300).frame(maxWidth: .infinity)
                            .background(.black, in: .rect(cornerRadius: Design.cardRadius))
                            .clipShape(.rect(cornerRadius: Design.cardRadius))
                        ForEach(edits) { edit in row(.edit(edit.id)) }
                        if combined != nil { row(.combined) }
                    } else {
                        Text(photo.name).font(.subheadline).foregroundStyle(Design.ink2)
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(edits) { edit in large(edit) }
                        }
                        if combined != nil { row(.combined) }
                    }
                    if combined == nil { Text(whyNot).font(.footnote).foregroundStyle(Design.ink2) }
                }
                .padding(16)
            }
            ReviewButtons(
                note: "What you don’t choose stays in the photo’s versions.",
                main: main, mainAction: { answer(choice.answer) },
                second: "Keep Both as Two Photos", secondAction: { answer(.keepBothEdits) })
        }
    }

    private var edits: [PhotoEdit] {
        options.compactMap { id in photo.edits.first { $0.id == id } }
    }

    private var choice: Choice {
        picked ?? .edit(options.first { $0 == photo.shownEdit } ?? options.first ?? "")
    }

    private var main: String {
        switch choice {
        case .combined: "Combine Both"
        case .edit(let id): "Keep \(edits.first { $0.id == id }.map(name) ?? "This Edit")"
        }
    }

    private var whyNot: String {
        edits.contains { $0.steps == nil }
            ? "One of them came in as a finished picture, so the two can’t be combined."
            : "Both changed the same thing, so the two can’t be combined."
    }

    /// The device, or the time as well when both came from one device.
    private func name(_ edit: PhotoEdit) -> String {
        let same = edits.filter { $0.author.device == edit.author.device }.count > 1
        return same ? "\(edit.author.device) edit, \(Words.when(edit.author.date))" : "\(edit.author.device) edit"
    }

    @ViewBuilder private func picture(_ choice: Choice) -> some View {
        switch choice {
        case .edit(let id):
            PictureView(key: PictureKey(photo.id, edit: id, size: .preview), contentMode: .fit, placeholder: .thumb)
        case .combined:
            if let combined { CombinedPicture(photo: photo, steps: combined, base: edits.first?.base) }
        }
    }

    private func large(_ edit: PhotoEdit) -> some View {
        let isOn = choice == .edit(edit.id)
        return Button {
            picked = .edit(edit.id)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                Color.clear
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .overlay { picture(.edit(edit.id)) }
                    .background(Design.grouped)
                    .clipShape(.rect(cornerRadius: 10))
                HStack(alignment: .top) {
                    texts(.edit(edit.id))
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
                    .frame(width: width == .compact ? 64 : 150, height: width == .compact ? 64 : 110)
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
                if let edit = edits.first(where: { $0.id == id }) {
                    HStack(spacing: 6) {
                        Text(name(edit)).font(.subheadline.weight(.semibold))
                        if id == photo.shownEdit {
                            Text("Showing now").font(.caption.weight(.medium)).foregroundStyle(Design.accentText)
                        }
                    }
                    Text(Words.steps(edit)).font(.subheadline)
                    Text(Words.when(edit.author.date)).font(.caption).foregroundStyle(Design.ink2)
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

/// The answers at the bottom of a question: under each other in a narrow
/// window, in a row in a wide one.
struct ReviewButtons: View {
    @Environment(\.horizontalSizeClass) private var width
    var note: String?
    let main: String
    let mainAction: () -> Void
    let second: String
    let secondAction: () -> Void
    var secondColor = Design.ink

    var body: some View {
        if width == .compact {
            VStack(spacing: 10) {
                if let note { Text(note).font(.footnote).foregroundStyle(Design.ink2) }
                Button(main, action: mainAction).buttonStyle(MainButtonStyle(isWide: true))
                Button(second, action: secondAction).buttonStyle(SecondButtonStyle(isWide: true, color: secondColor))
            }
            .padding(16)
        } else {
            HStack(spacing: 10) {
                if let note { Text(note).font(.footnote).foregroundStyle(Design.ink2) }
                Spacer()
                Button(second, action: secondAction).buttonStyle(SecondButtonStyle(color: secondColor))
                Button(main, action: mainAction).buttonStyle(MainButtonStyle())
            }
            .padding(16)
        }
    }
}
