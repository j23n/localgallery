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
            if tagging.waiting > 0 {
                LabeledContent("Still to look at", value: Words.photos(tagging.waiting))
            }
        } header: {
            Text("Tags")
        } footer: {
            Text(
                "LocalGallery sees what’s on a photo, such as a dog or a beach, so that a search finds it. That happens on your devices, and nobody else learns of it. Turned off, the tags it found don’t show."
            )
        }
    }
}
