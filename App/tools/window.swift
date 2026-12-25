// Brings a running app to the front and prints the number of its largest
// window, for `screencapture -l`: `swift window.swift <process ID>`. With a
// title after that, it's the largest window with this title, if there's one.
import AppKit

guard CommandLine.arguments.count >= 2, let process = pid_t(CommandLine.arguments[1]) else { exit(2) }
NSRunningApplication(processIdentifier: process)?.activate(options: .activateAllWindows)
Thread.sleep(forTimeInterval: 1)

let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
let own = windows.filter { $0[kCGWindowOwnerPID as String] as? pid_t == process && $0[kCGWindowLayer as String] as? Int == 0 }
func area(_ window: [String: Any]) -> Double {
    let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return bounds["Width", default: 0] * bounds["Height", default: 0]
}
let titled = own.filter { CommandLine.arguments.count > 2 && $0[kCGWindowName as String] as? String == CommandLine.arguments[2] }
guard let largest = (titled.isEmpty ? own : titled).max(by: { area($0) < area($1) }), let number = largest[kCGWindowNumber as String] as? Int else { exit(1) }
print(number)
