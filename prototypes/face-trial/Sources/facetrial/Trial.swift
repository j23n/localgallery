import FaceCore
import FaceModels
import Foundation

@main
struct Trial {
    static func main() async {
        #if canImport(CoreML)
            do { try await run() } catch {
                FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
                exit(1)
            }
        #else
            print("This needs a Mac.")
        #endif
    }
}

#if canImport(CoreML)
    private struct Problem: LocalizedError { var errorDescription: String? }

    extension Trial {
        private struct Seen {
            var number: Int
            var face: FoundFace
            var fingerprints: [Recognizer.Kind: [Float]] = [:]
        }

        /// The larger ones stand out in a preview; smaller ones are mostly passers-by.
        private static let smallest = 40.0

        /// `facetrial FOLDER MODELS REPORT [MOST]`
        private static func run() async throws {
            let arguments = CommandLine.arguments.dropFirst().map { $0 }
            guard arguments.count >= 3 else { throw Problem(errorDescription: "facetrial FOLDER MODELS REPORT [MOST]") }
            let folder = URL(filePath: arguments[0]), models = URL(filePath: arguments[1]), report = URL(filePath: arguments[2])
            let files = photos(in: folder, most: arguments.count > 3 ? Int(arguments[3]) ?? 3000 : 3000)
            guard !files.isEmpty else { throw Problem(errorDescription: "There are no photos in \(folder.path).") }
            let pictures = report.appending(path: "faces")
            try? FileManager.default.removeItem(at: pictures)
            try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)

            print("Loading the models")
            let yunet = try await YuNetFinder(models: models), apple = AppleFinder()
            var recognizers: [Recognizer] = []
            for kind in Recognizer.Kind.allCases { if let recognizer = try await Recognizer(kind, models: models) { recognizers.append(recognizer) } }

            var faces: [Report.Face] = [], found: [String: [Seen]] = ["YuNet": [], "Apple": []]
            var onlyYuNet: [Int] = [], onlyApple: [Int] = [], unread = 0, times = Times()
            for (index, file) in files.enumerated() {
                try autoreleasepool {
                    guard let photo = times.measure("Read a photo", { Photo(file) }) else {
                        unread += 1
                        return
                    }
                    let byYuNet = try times.measure("Find faces with YuNet") { try yunet.faces(in: photo.pixels) }
                    let byApple = try times.measure("Find faces with Apple") { try apple.faces(in: photo) }
                    func take(_ all: [FoundFace], _ finder: String) throws -> [Seen] {
                        let seen = try all.filter { $0.width >= smallest }.compactMap { face -> Seen? in
                            guard let straight = face.straight(in: photo.pixels), let picture = photo.portrait(of: face) else { return nil }
                            var result = Seen(number: faces.count, face: face)
                            for recognizer in recognizers {
                                result.fingerprints[recognizer.kind] = try times.measure("Compare a face with \(recognizer.kind.name)") {
                                    try recognizer.fingerprint(straight)
                                }
                            }
                            let name = "\(result.number).jpg"
                            try picture.write(to: pictures.appending(path: name))
                            faces.append(Report.Face(photo: file.lastPathComponent, picture: "faces/" + name))
                            return result
                        }
                        found[finder]?.append(contentsOf: seen)
                        return seen
                    }
                    let one = try take(byYuNet, "YuNet"), other = try take(byApple, "Apple")
                    // The finders draw their boxes differently, so a little in common is enough.
                    func isMissing(_ seen: Seen, _ others: [FoundFace]) -> Bool { !others.contains { $0.overlap(seen.face) > 0.2 } }
                    onlyYuNet += one.filter { isMissing($0, byApple) }.map(\.number)
                    onlyApple += other.filter { isMissing($0, byYuNet) }.map(\.number)
                }
                if (index + 1) % 25 == 0 || index + 1 == files.count { print("\(index + 1) of \(files.count) photos, \(found["YuNet"]?.count ?? 0) faces") }
            }

            print("Sorting the faces")
            var ways: [Report.Way] = []
            for finder in ["YuNet", "Apple"] {
                for recognizer in recognizers {
                    let seen = (found[finder] ?? []).filter { $0.fingerprints[recognizer.kind] != nil }
                    let steps = (0...8).map { (recognizer.kind == .sface ? 0.30 : 0.25) + Double($0) * 0.05 }
                    let alike = Similarities(seen.compactMap { $0.fingerprints[recognizer.kind] }, least: Float(steps[0]))
                    let groups = steps.map { step in alike.groups(likeness: Float(step)).map { $0.map { seen[$0].number } } }
                    ways.append(Report.Way(finder: finder, recognizer: recognizer.kind.name, likeness: steps, groups: groups))
                }
            }
            var numbers = [
                Report.Line(what: "Photos", value: "\(files.count - unread)"), Report.Line(what: "Files that aren’t readable", value: "\(unread)"),
                Report.Line(what: "Faces found by YuNet", value: "\(found["YuNet"]?.count ?? 0)"),
                Report.Line(what: "Faces found by Apple", value: "\(found["Apple"]?.count ?? 0)"),
            ]
            numbers += times.lines
            for line in numbers { print("\(line.what): \(line.value)") }
            let page = report.appending(path: "index.html")
            try Report(photos: files.count, faces: faces, ways: ways, onlyYuNet: onlyYuNet, onlyApple: onlyApple, numbers: numbers).page()
                .write(to: page, atomically: true, encoding: .utf8)
            print("The report is at \(page.path)")
        }

        /// The photos in a folder, or as many of them as wanted, from all over it.
        private static func photos(in folder: URL, most: Int) -> [URL] {
            let types: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff"]
            let all = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)?.allObjects ?? [])
                .compactMap { $0 as? URL }.filter { types.contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }
            guard all.count > most, most > 0 else { return all }
            return (0..<most).map { all[$0 * all.count / most] }
        }
    }

    /// How long each kind of work takes.
    private struct Times {
        private var all: [(what: String, seconds: [Double])] = []

        mutating func measure<Result>(_ what: String, _ work: () throws -> Result) rethrows -> Result {
            let start = ContinuousClock.now
            let result = try work()
            let seconds = (ContinuousClock.now - start) / .seconds(1)
            if let place = all.firstIndex(where: { $0.what == what }) { all[place].seconds.append(seconds) } else { all.append((what, [seconds])) }
            return result
        }

        /// The time in the middle, because the first run of a model takes long.
        var lines: [Report.Line] {
            all.map { Report.Line(what: $0.what, value: ($0.seconds.sorted()[$0.seconds.count / 2] * 1000).formatted(.number.precision(.fractionLength(1))) + " ms") }
        }
    }
#endif
