import GalleryModel
import SwiftUI

/// How much room a screen's own bar takes at the bottom. What floats over the
/// library stays above it.
@MainActor @Observable
final class BottomRoom {
    var height: CGFloat = 0
}

extension View {
    /// For a bar at the bottom of a screen.
    func takesBottomRoom() -> some View { modifier(TakesBottomRoom()) }
}

private struct TakesBottomRoom: ViewModifier {
    @Environment(BottomRoom.self) private var room: BottomRoom?
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                height = $0
                room?.height = $0
            }
            .onAppear { room?.height = height }
            .onDisappear { room?.height = 0 }
    }
}

/// What floats low over the photos: how far an export and
/// photos to share are, and everything that
/// the app works on in one bar.
struct FloatingBars: ViewModifier {
    /// The room for a tab bar.
    var bottom: CGFloat = 0
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(BottomRoom.self) private var room
    #if os(macOS)
        @Environment(\.openWindow) private var openWindow
    #else
        @State private var showsAll = Launch.showsActivity
    #endif

    func body(content: Content) -> some View {
        let activities = Activities(app, library)
        content
            .overlay(alignment: .bottom) {
                VStack(spacing: 8) {
                    // An iPhone's tabs are under a photo too, which shows alone.
                    if !app.isOnBlack {
                        SharingBar()
                        ExportBanner()
                        if !activities.list.isEmpty {
                            ActivityBar(activities: activities, open: open)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, bottom + room.height + 16)
                // Stays low, behind the keyboard, or it's over what a search shows.
                .frame(maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .animation(.default, value: activities.list.isEmpty)
                .animation(.default, value: room.height)
            }
            #if os(iOS)
                .sheet(isPresented: $showsAll) { ActivitySheet() }
            #endif
    }

    private func open() {
        #if os(macOS)
            app.activityTopic = Activities(app, library).list.first?.kind
            openWindow(id: ActivityWindow.id)
        #else
            showsAll = true
        #endif
    }
}

/// A ring that fills up. The system's shows how far something is only on the
/// Mac, and spins on an iPhone or iPad.
struct ProgressRing: View {
    let fraction: Double

    var body: some View {
        Circle()
            .stroke(Design.ink.opacity(0.15), lineWidth: 3)
            .overlay {
                Circle()
                    .trim(from: 0, to: min(max(fraction, 0), 1))
                    .stroke(Design.accentText, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 14, height: 14)
            .animation(.default, value: fraction)
            // The text beside it says the same.
            .accessibilityHidden(true)
    }
}

private struct ActivityBar: View {
    let activities: Activities
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                ProgressRing(fraction: activities.fraction)
                Text(activities.title)
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Design.ink2)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Design.ink)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive())
        .help("Show the activity")
    }
}
