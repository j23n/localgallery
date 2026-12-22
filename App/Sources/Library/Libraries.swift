import Foundation
import GalleryModel
import GallerySample

/// The one place that decides which library the app opens.
///
/// Launch arguments, for trying it out:
/// - `-library sample` opens the sample photos, `-library sample-new` starts
///   at the first launch without anything.
/// - `-profile <name>` keeps a library of its own under that name, so a second
///   copy of the app on one Mac is a second device.
enum Libraries {
    static var profile: String { UserDefaults.standard.string(forKey: "profile") ?? "main" }

    static func opener() -> any LibraryOpener {
        switch UserDefaults.standard.string(forKey: "library") {
        case "sample": SampleOpener(startsFilled: true, render: Renderer.jpeg)
        default: SampleOpener(startsFilled: false, render: Renderer.jpeg)
        }
    }

    /// For the button on the first launch.
    static func sample() -> any LibraryOpener { SampleOpener(startsFilled: true, render: Renderer.jpeg) }
}
