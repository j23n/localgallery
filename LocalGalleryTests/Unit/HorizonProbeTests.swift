import XCTest
@testable import LocalGallery

/// Temporary: where the scheduled horizon spends its time.
final class HorizonProbeTests: XCTestCase {
    func testProbe() {
        let dates = (0..<20_000).map { Date(timeIntervalSinceReferenceDate: 220_838_400 + Double($0) * 25_200) }
        func time(_ label: String, _ body: () -> Int) {
            let t = CFAbsoluteTimeGetCurrent()
            let sum = body()
            print("[probe] \(label): \(String(format: "%.1f", (CFAbsoluteTimeGetCurrent() - t) * 1000))ms \(sum)")
        }
        let current = Calendar.current.timeZone
        print("[probe] zone \(current.identifier) \(String(reflecting: current))")
        time("current") { dates.reduce(0) { $0 + current.secondsFromGMT(for: $1) } }
        if let named = TimeZone(identifier: current.identifier) {
            time("named") { dates.reduce(0) { $0 + named.secondsFromGMT(for: $1) } }
        }
        if let berlin = TimeZone(identifier: "Europe/Berlin") {
            time("berlin") { dates.reduce(0) { $0 + berlin.secondsFromGMT(for: $1) } }
        }
        let previous = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "Europe/Berlin") ?? previous
        let overridden = Calendar.current.timeZone
        time("overridden") { dates.reduce(0) { $0 + overridden.secondsFromGMT(for: $1) } }
        NSTimeZone.default = previous
        let restored = Calendar.current.timeZone
        time("restored") { dates.reduce(0) { $0 + restored.secondsFromGMT(for: $1) } }
        time("transitions") {
            var n = 0
            var d = dates[0]
            while let next = restored.nextDaylightSavingTimeTransition(after: d), next < dates[19_999] { n += 1; d = next }
            return n
        }
    }
}
