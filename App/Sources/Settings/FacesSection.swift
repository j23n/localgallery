import GalleryModel
import SwiftUI

/// Whether the app finds faces itself, and how far it is.
struct FacesSection: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        let finding = library.state.faceFinding
        Section {
            Toggle(
                "Find people in photos",
                isOn: Binding {
                    finding.isOn == true
                } set: {
                    library.send(.setFindsFaces($0))
                })
            if finding.waiting > 0 {
                LabeledContent("Still to look at", value: Words.photos(finding.waiting))
            }
        } header: {
            Text("People")
        } footer: {
            Text(
                "LocalGallery looks for faces and puts together those that look alike. That happens on your devices. What it learns about faces syncs encrypted, so that each photo is looked at once. Turned off, all of that is deleted, and the names that you gave stay."
            )
        }
    }
}
