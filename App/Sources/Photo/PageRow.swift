import GalleryModel
import SwiftUI

/// The pager's photos side by side, each as wide as the pager. Every page has its
/// exact place, but only the ones near the open photo are there.
///
/// The system's lazy stack only guesses the places of the pages it doesn't show.
/// When the pager gets another width, it still counts with the old one for them:
/// the pager stops between two photos, and jumps back in the middle of a swipe.
struct PageRow: Layout {
    /// How many pages are ready on each side of the open photo. In a swipe, no more
    /// than two pages show, and the one that shows more is the open one.
    static let reach = 1

    struct Page: Identifiable {
        let photo: Photo
        let place: Int
        var id: EntityID { photo.id }
    }

    struct Place: LayoutValueKey {
        static let defaultValue = 0
    }

    let count: Int

    /// A photo that's gone leaves its place to the next one. Without any place, the
    /// pages near it would go too, and come back without their pictures.
    static func place(of photo: EntityID?, in photos: [Photo], last: Int?) -> Int? {
        if let place = photos.firstIndex(where: { $0.id == photo }) { return place }
        return photos.isEmpty ? nil : last.map { min($0, photos.count - 1) }
    }

    static func pages(of photos: [Photo], around place: Int?) -> [Page] {
        guard let place else { return [] }
        return photos.indices.clamped(to: place - reach..<place + reach + 1).map { Page(photo: photos[$0], place: $0) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = bounds.width / CGFloat(max(count, 1))
        for page in subviews {
            page.place(
                at: CGPoint(x: bounds.minX + CGFloat(page[Place.self]) * width, y: bounds.minY),
                proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }
}

/// Opens the page that a swipe goes to, and keeps the open one in its place when
/// the pager gets other photos or another width.
struct StaysOnPage: ViewModifier {
    /// Of the open photo.
    let place: Int?
    let open: (Int) -> Void
    @State private var position = ScrollPosition()
    @State private var stop = PageStop()
    @State private var isScrolling = false
    @State private var sidebar: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .scrollTargetBehavior(OnePageAtATime(sidebar: sidebar))
            #if os(macOS)
                .onScrollGeometryChange(for: CGFloat.self) {
                    $0.contentInsets.leading
                } action: {
                    sidebar = $1
                }
            #endif
            .scrollPosition($position)
            .onScrollGeometryChange(for: PageStop.self) {
                PageStop(x: $0.contentOffset.x + $0.contentInsets.leading, width: $0.containerSize.width)
            } action: { before, now in
                stop = now
                if !isScrolling {
                    stay()
                } else if before.width == now.width, now.page != place {
                    open(now.page)
                }
            }
            .onScrollPhaseChange { _, phase in
                isScrolling = phase != .idle
                stay()
            }
            .onChange(of: place) { stay() }
    }

    /// Scrolls only when it's off. The pager would keep a scroll that isn't needed,
    /// and jump back in the middle of a later swipe.
    private func stay() {
        guard !isScrolling, stop.width > 0, let place, stop != PageStop(page: place, width: stop.width) else { return }
        position.scrollTo(x: CGFloat(place) * stop.width)
    }
}

/// Where the pager is.
struct PageStop: Equatable {
    var page = 0
    var width: CGFloat = 0
    /// Not between two pages.
    var isExact = true
}

extension PageStop {
    init(x: CGFloat, width: CGFloat) {
        guard width > 0 else {
            self.init()
            return
        }
        let page = (x / width).rounded()
        self.init(page: Int(page), width: width, isExact: abs(x - page * width) < 1)
    }
}

/// Stops at the page next to the one where a swipe began, or at the same one. The
/// system's paging stops aside when there's a sidebar, or an iPhone lies on its side.
struct OnePageAtATime: ScrollTargetBehavior {
    /// How much of the pager a Mac's sidebar covers. The place where a swipe began
    /// leaves it out there, unlike all other places.
    var sidebar: CGFloat = 0

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let start = context.originalTarget.rect.minX, end = target.rect.minX
        let isSwipe = end != start
        target.rect.origin.x = Self.stop(
            for: end, from: isSwipe ? start + sidebar : start, width: context.containerSize.width)
    }

    /// Comes to rest as fast as the system's way to stop at one view.
    func properties(context: PropertiesContext) -> Properties {
        ViewAlignedScrollTargetBehavior(limitBehavior: .alwaysByOne).properties(context: context)
    }

    static func stop(for target: CGFloat, from start: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return target }
        let first = (start / width).rounded(), wanted = (target / width).rounded()
        return min(max(wanted, first - 1), first + 1) * width
    }
}
