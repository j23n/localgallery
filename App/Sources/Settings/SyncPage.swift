import SwiftUI
import SyncKitUI

/// The shared page for sync, with what this app adds to it.
struct SyncPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let syncing = app.syncing {
            // Its own section also says which originals stay here.
            SyncView(model: syncing, showsStorage: false, options: { StorageSection() })
                .settingsPage()
        }
    }
}

extension View {
    /// Gives SyncKit's screens the app's background and cards.
    func syncColors() -> some View {
        environment(\.syncPageColor, Design.background).environment(\.syncCardColor, Design.card)
    }
}
