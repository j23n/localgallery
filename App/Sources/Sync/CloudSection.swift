import GalleryModel
import SwiftUI

/// Asks before the library goes into iCloud again: after its data was deleted
/// there, or when another account is signed in.
struct CloudSection: View {
    @Environment(LibraryModel.self) private var library
    @State private var isWorking = false

    var body: some View {
        if let question = library.state.sync.question {
            NoticeSection(
                title: title(question), text: text(question),
                footer: "Until then, this device doesn’t sync. You can go on using your library here."
            ) {
                Button(action(question)) { startAgain() }.formButton().disabled(isWorking)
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

/// Something about sync that the person has to know, and what they can do.
struct NoticeSection<Actions: View>: View {
    let title: String
    let text: String
    var footer: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(text).foregroundStyle(Design.ink2).fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: "exclamationmark.icloud").foregroundStyle(Design.accentText)
            }
            actions
        } footer: {
            if let footer { Text(footer) }
        }
    }
}
