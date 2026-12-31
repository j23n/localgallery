import GalleryModel
import SwiftUI

/// Whether the app finds tags itself, and how far it is.
struct TaggingSection: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        let tagging = library.state.tagging
        Section {
            Toggle(
                "Find tags in photos",
                isOn: Binding {
                    tagging.isOn
                } set: {
                    library.send(.setFindsTags($0))
                })
            if tagging.isOn { StillToLookAt(count: tagging.look.waiting) }
        } header: {
            Text("Tags")
        } footer: {
            Text(LookKind.tags.note)
        }
    }
}

/// How many photos the app hasn't looked at yet. It also shows when there are
/// none, so that the person can tell that it's done.
struct StillToLookAt: View {
    let count: Int

    var body: some View { LabeledContent("Still to look at", value: count == 0 ? "None" : Words.photos(count)) }
}
