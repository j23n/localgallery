import GalleryModel
import SwiftUI

/// The first launch: join, start empty, or get back in.
struct WelcomeView: View {
    enum Step: Hashable { case join, start, recover }

    @Environment(AppModel.self) private var app
    @State private var path: [Step] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 64, weight: .light))
                        .foregroundStyle(Design.accent)
                        .padding(.bottom, 14)
                        .accessibilityHidden(true)
                    Text("Start your library").font(.largeTitle.bold()).multilineTextAlignment(.center)
                    Text("It lives in the app, encrypted. Only your devices can open it.")
                        .foregroundStyle(Design.ink2)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 14)
                    choice("Join from another device", "If your library is already on one", "iphone.and.arrow.forward")
                    {
                        path = [.join]
                    }
                    if Libraries.canImportPhotos {
                        choice(
                            "Import from Apple Photos", "Your Apple Photos library doesn’t change",
                            "photo.on.rectangle.angled"
                        ) {
                            app.opensPhotosImport = true
                            path = [.start]
                        }
                    }
                    choice("Start empty", "Then add photos from files", "plus") { path = [.start] }
                    choice("Try sample photos", "Nothing is stored", "sparkles") {
                        Task { await app.openSample() }
                    }
                    Button("Use a recovery code") { path = [.recover] }
                        .buttonStyle(.plain)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Design.accentText)
                        .padding(.top, 14)
                }
                .frame(maxWidth: 440)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .background(Design.background)
            .onChange(of: path) { if path.isEmpty { app.opensPhotosImport = false } }
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .join: JoinView()
                case .start: StartView()
                case .recover:
                    RecoverView(action: "Open My Library") { code, list, acceptingLosses in
                        app.show(
                            try await app.opener.recover(code: code, list: list, acceptingLosses: acceptingLosses))
                    }
                }
            }
        }
    }

    private func choice(_ title: String, _ detail: String, _ symbol: String, action: @escaping () -> Void) -> some View
    {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: symbol).font(.title2).foregroundStyle(Design.accentText).frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(Design.ink2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Design.ink3)
            }
            .padding(16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .card()
    }
}

/// One step of the first launch: a title, a text, and what's needed.
struct WelcomeStep<Content: View>: View {
    let title: String
    let text: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text(title).font(.title.bold()).multilineTextAlignment(.center)
                Text(text).foregroundStyle(Design.ink2).multilineTextAlignment(.center)
                content
            }
            .frame(maxWidth: 420)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .background(Design.background)
        .inlineTitle()
    }
}

/// Shows the recovery code, then makes an empty library.
private struct StartView: View {
    @Environment(AppModel.self) private var app
    @State private var code: String?
    @State private var isWorking = false
    @State private var failure: String?

    var body: some View {
        WelcomeStep(
            title: "Save your recovery code",
            text: "It gets you back in if you lose all your devices. Nobody else can do that for you."
        ) {
            if let code {
                Text(code)
                    .font(.title3.monospaced())
                    .textSelection(.enabled)
                    .multilineTextAlignment(.center)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                    .card()
                Button("I Saved It") { start(code) }
                    .buttonStyle(MainButtonStyle(isWide: true))
                    .disabled(isWorking)
                if Libraries.profile != "main" {
                    Button("Skip, This Is a Test") { start(code) }
                        .buttonStyle(SecondButtonStyle(isWide: true))
                        .disabled(isWorking)
                }
            } else {
                ProgressView()
            }
            FailureText(failure)
        }
        .task { if code == nil { code = await app.opener.newRecoveryCode() } }
    }

    private func start(_ code: String) {
        isWorking = true
        failure = nil
        Task {
            do { app.show(try await app.opener.startEmpty(savedCode: code)) } catch {
                failure = error.localizedDescription
            }
            isWorking = false
        }
    }
}

/// Types the code from another device, then compares the number.
struct JoinView: View {
    @Environment(AppModel.self) private var app
    /// Runs once this device is in the library.
    var whenJoined: () -> Void = {}
    @State private var code = ""
    @State private var number: String?
    @State private var work: Task<Void, Never>?
    @State private var failure: String?

    private var isWaiting: Bool { work != nil }

    var body: some View {
        Group {
            if let number {
                WelcomeStep(
                    title: "Does your other device show this number?",
                    text:
                        "If the numbers match, nobody is between your two devices. Then approve this one there too."
                ) {
                    NumberView(number: number)
                    if isWaiting {
                        ProgressView("Waiting for your other device")
                    } else {
                        Button("They Match") { confirm() }.buttonStyle(MainButtonStyle(isWide: true))
                        Button("They’re Different") { self.number = nil }.buttonStyle(SecondButtonStyle(isWide: true))
                    }
                    FailureText(failure)
                }
            } else {
                WelcomeStep(
                    title: "Enter the code",
                    text: "On a device that has your library, open Sync and Devices and choose Add a Device."
                ) {
                    // Above the field, because the keyboard covers what's below it.
                    FailureText(failure)
                    CodeField(code: $code, submit: ask)
                    Button("Continue", action: ask)
                        .buttonStyle(MainButtonStyle(isWide: true))
                        .disabled(isWaiting || code.trimmingCharacters(in: .whitespaces).isEmpty)
                    if isWaiting { ProgressView() }
                }
            }
        }
        // Otherwise this device would still join after the person left.
        .onDisappear { work?.cancel() }
    }

    private func ask() {
        run { number = try await app.opener.requestToJoin(code: code.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private func confirm() {
        run {
            app.show(try await app.opener.confirmJoin())
            whenJoined()
        }
    }

    private func run(_ body: @escaping @MainActor () async throws -> Void) {
        guard !isWaiting else { return }
        failure = nil
        work = Task {
            do { try await body() } catch { failure = error.localizedDescription }
            work = nil
        }
    }
}

/// Uses the recovery code. When that takes a decision, it asks for it.
struct RecoverView: View {
    /// What the button says.
    let action: String
    let recover: @MainActor (_ code: String, _ list: DeviceList.ID?, _ acceptingLosses: Bool) async throws -> Void

    @State private var code = ""
    @State private var lists: [DeviceList] = []
    @State private var list: DeviceList.ID?
    @State private var isIncomplete = false
    @State private var work: Task<Void, Never>?
    @State private var failure: String?

    private var isWorking: Bool { work != nil }

    var body: some View {
        Group {
            if lists.isEmpty {
                WelcomeStep(title: "Enter your recovery code", text: "You saved it when you started your library.") {
                    FailureText(failure)
                    CodeField(code: $code) { run() }
                    Button(action) { run() }
                        .buttonStyle(MainButtonStyle(isWide: true))
                        .disabled(isWorking || code.trimmingCharacters(in: .whitespaces).isEmpty)
                    lossesButton
                }
            } else {
                WelcomeStep(title: "Which devices do you still have?", text: choice) {
                    FailureText(failure)
                    ForEach(lists) { list in
                        Button {
                            self.list = list.id
                            run()
                        } label: {
                            row(list)
                        }
                        .buttonStyle(.plain)
                        .card()
                        .disabled(isWorking)
                    }
                    lossesButton
                }
            }
        }
        .onDisappear { work?.cancel() }
    }

    private var choice: String {
        lists.count > 1
            ? "Your devices don’t agree on which of them are in the library. Choose the list with the ones you have. Devices that aren’t in all lists have to join again."
            : "The list of your devices isn’t complete. If you can, open LocalGallery on one that has your library, and it puts the list right. Or go on with these. Any others have to join again."
    }

    private func row(_ list: DeviceList) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(list.devices) { device in Label(device.name, systemImage: Words.symbol(device.kind)) }
            Text("Changed \(list.changed.formatted(.relative(presentation: .named)))")
                .font(.subheadline)
                .foregroundStyle(Design.ink2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    @ViewBuilder private var lossesButton: some View {
        if isWorking {
            ProgressView()
        } else if isIncomplete {
            Button("Go On Without What’s Missing") { run(acceptingLosses: true) }
                .buttonStyle(SecondButtonStyle(isWide: true, color: Design.destructive))
        }
    }

    private func run(acceptingLosses: Bool = false) {
        guard !isWorking else { return }
        failure = nil
        isIncomplete = false
        work = Task {
            do {
                try await recover(code.trimmingCharacters(in: .whitespacesAndNewlines), list, acceptingLosses)
            } catch LibraryError.chooseDevices(let found) {
                lists = found
                list = nil
            } catch {
                failure = error.localizedDescription
                isIncomplete = error as? LibraryError == .incomplete
            }
            work = nil
        }
    }
}

struct CodeField: View {
    @Binding var code: String
    let submit: () -> Void

    var body: some View {
        TextField("Code", text: $code)
            .textFieldStyle(.plain)
            // A whole recovery code fits, so its last letter can be checked.
            .font(.body.monospaced())
            .minimumScaleFactor(0.6)
            .multilineTextAlignment(.center)
            .autocorrectionDisabled()
            #if os(iOS)
                .textInputAutocapitalization(.characters)
            #endif
            .padding(16)
            .card()
            .onSubmit(submit)
    }
}

/// The number both devices show, such as 482 913.
struct NumberView: View {
    let number: String

    private var grouped: String {
        number.count == 6 ? "\(number.prefix(3)) \(number.suffix(3))" : number
    }

    var body: some View {
        Text(grouped)
            .font(.system(size: 46, weight: .semibold))
            .monospacedDigit()
            .minimumScaleFactor(0.5)
            .lineLimit(1)
            .padding(22)
            .frame(maxWidth: .infinity)
            .card()
    }
}

struct FailureText: View {
    let text: String?
    init(_ text: String?) { self.text = text }

    var body: some View {
        if let text {
            Text(text).foregroundStyle(Design.destructive).multilineTextAlignment(.center)
        }
    }
}
