import CoreGraphics
import Testing

@testable import LocalGallery

@Test func aPhotoClosesWhenItsPulledFarEnoughUpOrDown() {
    for way: CGFloat in [-1, 1] {
        #expect(Pull(move: 150 * way, speed: 0).closes)
        #expect(!Pull(move: 60 * way, speed: 0).closes)
        // A flick is short but fast.
        #expect(Pull(move: 60 * way, speed: 900 * way).closes)
        #expect(!Pull(move: 5 * way, speed: 900 * way).closes)
        // The finger went back.
        #expect(!Pull(move: 150 * way, speed: -500 * way).closes)
        #expect(!Pull(move: 60 * way, speed: -900 * way).closes)
    }
}

@Test func aSwipeToTheSideIsThePagers() {
    #expect(Pull.isUpOrDown(CGPoint(x: 100, y: 400)) && Pull.isUpOrDown(CGPoint(x: -100, y: -400)))
    #expect(!Pull.isUpOrDown(CGPoint(x: 400, y: 100)) && !Pull.isUpOrDown(CGPoint(x: -400, y: -100)))
    #expect(!Pull.isUpOrDown(.zero))
}

@MainActor @Test func closingAPhotoGoesBackOneScreen() {
    let path = ScreenPath()
    path.routes = [.album("album:a"), .photo("photo:b", .album("album:a"))]
    path.closeWithoutSlide()
    #expect(path.routes == [.album("album:a")])
    path.closeWithoutSlide()
    path.closeWithoutSlide()
    #expect(path.routes.isEmpty)
}
