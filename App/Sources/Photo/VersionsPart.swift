import GalleryModel
import SwiftUI

/// Every kept version of an edited photo, in its details. Choosing one shows
/// it on all devices.
struct VersionsPart: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo

    var body: some View {
        DetailsPart(title: "Versions") {
        } content: {
            VStack(spacing: 2) {
                ForEach(photo.edits.reversed()) { edit in
                    row(edit.id, Words.steps(edit), Words.shortAuthor(edit.author))
                        .help(Words.author(edit.author))
                }
                row(nil, "Original", "Never changes")
            }
            // The rows' own padding brings the pictures back in line.
            .padding(.horizontal, -8)
        }
    }

    private func row(_ edit: EditID?, _ title: String, _ detail: String) -> some View {
        let isShown = edit == photo.shownEdit
        return Button {
            if !isShown { library.send(.showEdit(photo.id, edit)) }
        } label: {
            HStack(spacing: 11) {
                Color.clear
                    .frame(width: 44, height: 44)
                    .overlay { PictureView(key: PictureKey(photo.id, edit: edit, size: .thumb)) }
                    .clipShape(.rect(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    Text(detail).font(.callout).foregroundStyle(Design.ink2)
                }
                Spacer(minLength: 0)
                if isShown {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Design.accentText)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isShown ? Design.soft : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}
