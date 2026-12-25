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

/// What floats low over the photos: how far an export is, and everything that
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
            openWindow(id: ImportWindow.id)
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
        .help("Show each of them")
    }
}

/// A line for each thing that the app works on.
struct ActivityCard: View {
    let activities: Activities
    /// What the screen shows itself.
    var without: Activity.Kind?

    var body: some View {
        let list = activities.list.filter { $0.kind != without }
        if !list.isEmpty || !activities.alongside.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(list) { activity in
                    let isDone = activity.done >= activity.total
                    VStack(alignment: .leading, spacing: 8) {
                        line(
                            activity.kind,
                            isDone ? "Done" : "\(activity.done.formatted()) of \(activity.total.formatted())")
                        ProgressView(value: Double(activity.done), total: Double(max(1, activity.total)))
                            .accessibilityHidden(true)
                    }
                }
                ForEach(activities.alongside, id: \.self) { line($0, "With each new photo") }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }

    private func line(_ kind: Activity.Kind, _ state: String) -> some View {
        HStack {
            Label(Self.name(kind), systemImage: Self.symbol(kind)).fontWeight(.semibold)
            Spacer()
            Text(state).monospacedDigit().foregroundStyle(Design.ink2)
        }
        .accessibilityElement(children: .combine)
    }

    private static func name(_ kind: Activity.Kind) -> String {
        switch kind {
        case .files: "Importing files"
        case .applePhotos: "Importing from Apple Photos"
        case .faces: "Finding faces"
        case .tags: "Finding tags"
        }
    }

    private static func symbol(_ kind: Activity.Kind) -> String {
        switch kind {
        case .files: "folder"
        case .applePhotos: "photo.on.rectangle.angled"
        case .faces: "person.crop.circle"
        case .tags: "tag"
        }
    }
}

/// All that the app works on, where there's no import from Apple Photos that
/// could show it.
struct ActivityPage: View {
    @Environment(AppModel.self) private var app
    let library: LibraryModel

    var body: some View {
        let activities = Activities(app, library)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ActivityCard(activities: activities)
                Text("You can go on using LocalGallery meanwhile.").font(.callout).foregroundStyle(Design.ink2)
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .opacity(activities.list.isEmpty ? 0 : 1)
        .overlay {
            if activities.list.isEmpty { ContentUnavailableView("All done", systemImage: "checkmark.circle") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Design.background)
        .foregroundStyle(Design.ink)
    }
}

#if os(iOS)
    private struct ActivitySheet: View {
        @Environment(\.dismiss) private var dismiss
        @Environment(LibraryModel.self) private var library

        var body: some View {
            NavigationStack {
                ActivityPage(library: library)
                    .navigationTitle("In Progress")
                    .inlineTitle()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }
#endif
