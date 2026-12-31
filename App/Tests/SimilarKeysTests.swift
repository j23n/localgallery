#if os(macOS)
    import AppKit
    import GalleryModel
    import GallerySample
    import SwiftUI
    import Testing

    @testable import LocalGallery

    /// The page to choose from similar photos next to a list, as in the app.
    private struct Stage: View {
        @Bindable var path: ScreenPath
        @State private var row: Int? = 1

        var body: some View {
            NavigationSplitView {
                List(1..<4, selection: $row) { Text("Row \($0)") }.navigationSplitViewColumnWidth(Self.side)
            } detail: {
                NavigationStack(path: $path.routes) {
                    SimilarView().navigationDestination(for: Route.self) { route in
                        if case .similarGroup(let id) = route { SimilarChooser(group: id) }
                    }
                }
            }
        }

        static let side: CGFloat = 160
        static let size = CGSize(width: 700, height: 600)
        /// The middle of the button that settles the group, from the bottom.
        static let button = NSPoint(x: side + (size.width - side) / 2, y: 30)
        /// The middle of "Keep" on the photo.
        static let keep = NSPoint(x: size.width - 58, y: 170)
    }

    /// The keys have to work without a click, in the first group and in the next.
    @MainActor @Test func keysChooseInEveryGroup() async throws {
        let library = LibraryModel(
            SampleLibrary(filled: true, similar: 4, render: Renderer.jpeg), addressBook: SampleAddressBook())
        await library.prepare()
        let following = Task { await library.follow() }
        defer { following.cancel() }
        let groups = library.similarGroups
        let path = ScreenPath()
        path.routes = []

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Stage.size), styleMask: [.titled, .closable], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Stage(path: path).environment(library).environment(path))
        host.sceneBridgingOptions = .all
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        func wait(_ what: Comment, until isTrue: () -> Bool) async throws {
            let end = Date.now.addingTimeInterval(20)
            while !isTrue(), Date.now < end { try await Task.sleep(for: .milliseconds(10)) }
            try #require(isTrue(), what)
        }
        func press(_ characters: String, _ code: UInt16) throws {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                window.sendEvent(
                    try #require(
                        NSEvent.keyEvent(
                            with: type, location: .zero, modifierFlags: [], timestamp: 0,
                            windowNumber: window.windowNumber, context: nil, characters: characters,
                            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
            }
        }
        func click(_ place: NSPoint) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(
                    try #require(
                        NSEvent.mouseEvent(
                            with: type, location: place, modifierFlags: [], timestamp: 0,
                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                    ))
            }
        }
        /// As long as a person takes at least.
        func pause() async throws { try await Task.sleep(for: .milliseconds(400)) }

        // The first group has no favorite, so nothing is picked yet.
        let first = try #require(
            groups.firstIndex { $0.photos.allSatisfy { library.index.photos[$0]?.isFavorite == false } })
        let next = groups[(first + 1) % groups.count]
        path.routes = [.similarGroup(groups[first].id)]
        try await wait("The group opens") { window.title == "1 of \(groups[first].photos.count)" }
        try await pause()
        try press("\u{F703}", 124)
        try await wait("The arrow key goes on") { window.title == "2 of \(groups[first].photos.count)" }
        // The keys can go on without the focus until the first click.
        try click(Stage.keep)
        try await pause()
        try click(Stage.button)
        try await wait("The next group opens") { window.title == "1 of \(next.photos.count)" }
        try await wait("The group is settled") { library.similarGroups.count == groups.count - 1 }
        #expect(library.index.photos[groups[first].photos[1]]?.trashed == nil)
        #expect(library.photos(in: .trashed).count == groups[first].photos.count - 1)

        try await pause()
        try press("\u{F703}", 124)
        try await wait("The arrow key goes on in the next group") { window.title == "2 of \(next.photos.count)" }
        try press("\u{1B}", 53)
        try await wait("Esc goes back to the list") { path.routes.isEmpty }
        #expect(library.similarGroups.count == groups.count - 1)
    }
#endif
