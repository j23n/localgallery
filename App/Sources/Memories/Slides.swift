import CoreGraphics
import Foundation

/// Which photo a slideshow is at, and for how long already. After the last one
/// it starts over.
struct Slides: Equatable {
    static let duration = 5.0

    let count: Int
    private(set) var index = 0
    /// The photo that the current one fades in over.
    private(set) var previous: Int?
    private(set) var isPaused = false
    /// When the photo began to show, less the time it was paused. Nil while
    /// it's still loading.
    private var began: Date?
    /// How long it had been there when it was paused.
    private var spent = 0.0

    init(count: Int) { self.count = count }

    var next: Int { count > 0 ? (index + 1) % count : 0 }

    mutating func go(_ step: Int) {
        guard count > 0 else { return }
        previous = index
        index = ((index + step) % count + count) % count
        began = nil
        spent = 0
    }

    /// The photo is on the screen, or its time goes on after a pause.
    mutating func begin(_ now: Date) {
        guard !isPaused, began == nil else { return }
        began = now.addingTimeInterval(-spent)
    }

    mutating func pause(_ now: Date) {
        spent = elapsed(now)
        began = nil
        isPaused = true
    }

    mutating func resume() { isPaused = false }

    func elapsed(_ now: Date) -> Double { min(Self.duration, max(0, began.map { now.timeIntervalSince($0) } ?? spent)) }

    func left(_ now: Date) -> Double { Self.duration - elapsed(now) }

    /// How much of the slideshow is over, from 0 to 1.
    func progress(_ now: Date) -> Double {
        count > 0 ? (Double(index) + elapsed(now) / Self.duration) / Double(count) : 0
    }
}

/// What a touch on a slideshow asks for.
enum SlideTouch: Equatable {
    case back, forward, close

    /// A tap on the left third goes back, and one on the rest goes on. A
    /// swipe goes the way of the pages in a book, or closes when it goes
    /// down. Any other touch asks for nothing.
    init?(from start: CGPoint, by move: CGSize, width: CGFloat) {
        let (across, down) = (abs(move.width), abs(move.height))
        if max(across, down) < 10 {
            self = start.x < width / 3 ? .back : .forward
        } else if across > down, across >= 30 {
            self = move.width > 0 ? .back : .forward
        } else if down > across, move.height >= 60 {
            self = .close
        } else {
            return nil
        }
    }
}
