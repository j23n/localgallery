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
            if finding.isOn == true { StillToLookAt(count: finding.look.waiting) }
        } header: {
            Text("People")
        } footer: {
            Text(LookKind.faces.note)
        }
    }
}
