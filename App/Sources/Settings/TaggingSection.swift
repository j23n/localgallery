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
            Text(
                "LocalGallery sees what’s on a photo, such as a dog or a beach, so that a search finds it. It also tells which photos are similar. That happens on your devices, and nobody else learns of it. Turned off, the tags it found don’t show."
            )
        }
    }
}

/// How many photos the app hasn't looked at yet. It also shows when there are
/// none, so that the person can tell that it's done.
struct StillToLookAt: View {
    let count: Int

    var body: some View { LabeledContent("Still to look at", value: count == 0 ? "None" : Words.photos(count)) }
}
