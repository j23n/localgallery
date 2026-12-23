import GalleryModel
import SwiftUI

/// Asks before the library goes into iCloud again: after its data was deleted
/// there, or when another account is signed in.
struct CloudSection: View {
    @Environment(LibraryModel.self) private var library
    @State private var isWorking = false

    var body: some View {
        if let question = library.state.sync.question {
            Section {
                Label {
                    Text(title(question)).font(.headline)
                    Text(text(question)).foregroundStyle(Design.ink2)
                } icon: {
                    Image(systemName: "exclamationmark.icloud").foregroundStyle(Design.accentText)
                }
                Button(action(question)) { startAgain() }.disabled(isWorking)
            } footer: {
                Text("Until then, this device doesn’t sync. You can go on using your library here.")
            }
        }
    }

    private func title(_ question: SyncStatus.Question) -> String {
        switch question {
        case .dataDeleted: "Your library was deleted in iCloud"
        case .otherAccount: "Another iCloud account is signed in"
        }
    }

    private func text(_ question: SyncStatus.Question) -> String {
        switch question {
        case .dataDeleted: "What’s on your devices is still there. Photos that were only in iCloud are gone."
        case .otherAccount: "To sync again, sign in to the account that has your library, or upload it to this one."
        }
    }

    private func action(_ question: SyncStatus.Question) -> String {
        switch question {
        case .dataDeleted: "Upload It Again"
        case .otherAccount: "Upload It to This Account"
        }
    }

    private func startAgain() {
        isWorking = true
        Task {
            await library.startAgain()
            isWorking = false
        }
    }
}
