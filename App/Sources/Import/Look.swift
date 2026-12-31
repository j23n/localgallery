import GalleryModel
import SwiftUI

/// What the app looks for on photos.
enum LookKind: String, CaseIterable, Identifiable {
    case faces, tags

    var id: Self { self }
    var name: String { self == .faces ? "Faces" : "Tags" }
    var symbol: String { self == .faces ? "person.crop.circle" : "tag" }
    /// The name of its switch.
    var setting: String { self == .faces ? "Find people in photos" : "Find tags in photos" }
    /// What else the switch does.
    var note: String {
        self == .faces ? "Turning this off deletes the faces found. Names stay." : "Similar Photos needs this too."
    }
}

/// How the app is doing with faces or tags, and what the activity says about it.
@MainActor
struct Look {
    enum Status: Equatable {
        case off
        /// It looks at photos, or is about to.
        case running
        case paused(LookPause)
        /// All that's left are photos on which a look failed.
        case failed
        /// Or photos whose pictures aren't on this device yet.
        case away
        case done
    }

    let kind: LookKind
    let isOn: Bool
    let state: LookState

    init(_ kind: LookKind, _ library: LibraryState) {
        self.kind = kind
        isOn = kind == .faces ? library.faceFinding.isOn == true : library.tagging.isOn
        state = kind == .faces ? library.faceFinding.look : library.tagging.look
    }

    /// Those that this device can show.
    static func all(_ library: LibraryState) -> [Look] {
        LookKind.allCases.filter { $0 == .tags || library.faceFinding.isPossible }.map { Look($0, library) }
    }

    var status: Status {
        guard isOn else { return .off }
        if let pause = state.pause { return .paused(pause) }
        if state.ready > 0 || state.isRunning { return .running }
        if state.failed > 0 { return .failed }
        return state.away > 0 ? .away : .done
    }

    /// Whether the person can have it go on.
    var canResume: Bool {
        switch status {
        case .paused(let pause): pause != .tooHot
        case .failed: true
        default: false
        }
    }

    /// Whether there's a bar that says how far it is.
    var hasBar: Bool {
        switch status {
        case .running, .paused: true
        default: false
        }
    }

    /// Without the photos that it can't look at.
    var total: Int { state.done + state.ready }
    var fraction: Double { total > 0 ? Double(state.done) / Double(total) : 0 }

    /// The status in a few words.
    var brief: String {
        switch status {
        case .off: "Off"
        case .running: "\(state.done.formatted()) of \(total.formatted())"
        case .paused: "Stopped at \(state.done.formatted())"
        case .failed: "\(Words.photos(state.failed)) failed"
        case .away: "Waiting for \(Words.photos(state.away))"
        case .done: "Up to date"
        }
    }

    /// Why it isn't done, and what happens next.
    var reason: String? {
        switch status {
        case .paused(.lowPower):
            "\(Words.thisDevice) is in Low Power Mode. Pellicola resumes when that’s off, or now if you want."
        case .paused(.hot):
            "\(Words.thisDevice) is hot. Pellicola resumes when it has cooled down, or now if you want."
        case .paused(.tooHot):
            "\(Words.thisDevice) is too hot. Pellicola resumes when it has cooled down."
        case .failed:
            "Pellicola couldn’t look at \(Words.photos(state.failed)). It tries again the next time you open it, or now if you want."
        case .away: "The pictures of \(Words.photos(state.away)) aren’t on this device yet."
        case .off, .running, .done: nil
        }
    }

    /// Three numbers about what there is.
    func numbers(_ library: LibraryState) -> [(value: Int, name: String)] {
        switch kind {
        case .faces:
            let numbers = library.faceNumbers
            return [
                (numbers.faces, "faces found"), (numbers.people, "people with a name"),
                (numbers.unnamed, "faces without a name"),
            ]
        case .tags:
            let numbers = library.tagNumbers
            return [
                (numbers.photos, "photos with tags"), (numbers.tags, "different tags"),
                (numbers.own, "tags of your own"),
            ]
        }
    }

    func reset(_ reset: LookReset) -> LibraryChange { kind == .faces ? .resetFaces(reset) : .resetTags(reset) }
    var turned: LibraryChange { kind == .faces ? .setFindsFaces(!isOn) : .setFindsTags(!isOn) }
}
