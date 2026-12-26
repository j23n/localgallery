import SwiftUI

/// Colors and shapes from the design. The palette is light only.
enum Design {
    static let background = Color(red: 0.980, green: 0.969, blue: 0.949)
    static let card = Color.white
    static let grouped = Color(red: 0.949, green: 0.929, blue: 0.898)
    static let soft = Color(red: 0.953, green: 0.902, blue: 0.827)

    static let ink = Color(red: 0.110, green: 0.102, blue: 0.086)
    static let ink2 = Color(red: 0.369, green: 0.341, blue: 0.302)
    static let ink3 = Color(red: 0.451, green: 0.420, blue: 0.376)
    static let separator = Color(red: 0.235, green: 0.216, blue: 0.176).opacity(0.12)

    /// Behind a photo, and the editor's panel next to it.
    static let dark = Color(red: 0.055, green: 0.047, blue: 0.035)
    static let darkPanel = Color(red: 0.133, green: 0.114, blue: 0.090)

    /// Where the dark goes past the safe area. Under the sidebar and the Mac's
    /// title bar, it would turn them dark as well.
    @MainActor static var darkEdges: Edge.Set {
        #if os(macOS)
            []
        #else
            UIDevice.current.userInterfaceIdiom == .pad ? .vertical : .all
        #endif
    }

    static let accent = Color(red: 0.769, green: 0.541, blue: 0.243)
    /// Dark enough for text on the background.
    static let accentText = Color(red: 0.529, green: 0.341, blue: 0.078)
    static let destructive = Color(red: 0.635, green: 0.243, blue: 0.184)

    /// The map that the app draws itself.
    static let sea = Color(red: 0.796, green: 0.839, blue: 0.831)
    static let land = Color(red: 0.922, green: 0.867, blue: 0.765)
    static let border = Color(red: 0.984, green: 0.965, blue: 0.925)
    static let coast = Color(red: 0.725, green: 0.651, blue: 0.498)

    static let cardRadius: CGFloat = 16
}

/// The main action of a screen: dark text on amber, or white on red for one
/// that deletes.
struct MainButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var isWide = false
    var isDestructive = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isDestructive ? .white : Design.ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: Self.height)
            .background(isDestructive ? Design.destructive : Design.accent, in: .capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
            .contentShape(.capsule)
    }

    #if os(macOS)
        static let height: CGFloat = 34
    #else
        static let height: CGFloat = 48
    #endif
}

/// The other actions next to it.
struct SecondButtonStyle: ButtonStyle {
    var isWide = false
    var color = Design.ink

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: MainButtonStyle.height)
            .background(Design.grouped, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.capsule)
    }
}

extension View {
    func card() -> some View {
        background(Design.card, in: .rect(cornerRadius: Design.cardRadius))
            .shadow(color: Color(red: 0.24, green: 0.18, blue: 0.08).opacity(0.06), radius: 2, y: 1)
    }

    /// A short title in the bar on iPhone; the Mac shows it in the window anyway.
    @ViewBuilder func inlineTitle(_ isOn: Bool = true) -> some View {
        #if os(iOS)
            navigationBarTitleDisplayMode(isOn ? .inline : .automatic)
        #else
            self
        #endif
    }

    /// Amber on iPhone and iPad, where a button in a form would look like
    /// text. The Mac draws a frame around it.
    @ViewBuilder func formButton() -> some View {
        #if os(iOS)
            foregroundStyle(Design.accentText)
        #else
            self
        #endif
    }

    /// Leaves the whole screen or window to what's on it, which then needs a
    /// button of its own to go back.
    @ViewBuilder func withoutBars(isOnTop: Bool) -> some View {
        #if os(iOS)
            toolbarVisibility(.hidden, for: .navigationBar, .tabBar)
        #else
            // Without the toolbar itself, the window's buttons would be gone too.
            // A screen over this one would have no way back if it stayed hidden.
            navigationBarBackButtonHidden(isOnTop)
                .toolbar(removing: .title)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        #endif
    }

    /// Hides the tab bar under a photo on iPhone.
    @ViewBuilder func withoutTabBar() -> some View {
        #if os(iOS)
            toolbarVisibility(.hidden, for: .tabBar)
        #else
            self
        #endif
    }
}

/// The picture at the top of a page, with a title on it. On an iPhone or iPad
/// it goes from edge to edge.
struct Hero: ViewModifier {
    static let height: CGFloat = 340
    static let title = Font.system(.largeTitle, design: .serif).weight(.medium)
    /// Darker at the bottom, for white text.
    static let shade = LinearGradient(
        stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.7), location: 1)],
        startPoint: .top, endPoint: .bottom)

    func body(content: Content) -> some View {
        content
            .clipShape(.rect(cornerRadius: Self.radius))
            .contentShape(.rect(cornerRadius: Self.radius))
            .padding(Self.margin)
    }

    #if os(macOS)
        private static let radius: CGFloat = 20
        private static let margin: CGFloat = 16
    #else
        private static let radius: CGFloat = 0
        private static let margin: CGFloat = 0
    #endif
}

/// A circle for one choice of several.
struct ChoiceMark: View {
    var isOn: Bool

    var body: some View {
        Image(systemName: isOn ? "circle.inset.filled" : "circle")
            .font(.title3)
            .foregroundStyle(isOn ? Design.accentText : Design.ink3)
            .accessibilityHidden(true)
    }
}
