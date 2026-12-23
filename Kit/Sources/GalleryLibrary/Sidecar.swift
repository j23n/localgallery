import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// The tags, people and caption of an `.xmp` file, as LocalGallery and
/// photo-tools write them: tag paths such as `Objects/Dog` in
/// `digiKam:TagsList`, with people under `People/`.
struct Sidecar: Sendable {
    var tags: [String] = []
    var people: [String] = []
    var caption: String?

    init() {}

    init(_ data: Data) {
        let reader = Reader(), parser = XMLParser(data: data)
        parser.delegate = reader
        _ = parser.parse()
        // Lightroom's list has the same paths with another separator.
        let paths = Set(reader.lists["digiKam:TagsList", default: []] + reader.lists["lr:hierarchicalSubject", default: []].map { $0.replacingOccurrences(of: "|", with: "/") })
        people = paths.filter { $0.hasPrefix("People/") }.map { String($0.dropFirst(7)) }.filter { !$0.isEmpty }.sorted()
        tags = paths.filter { !$0.hasPrefix("People/") && $0 != "People" && !$0.isEmpty }.sorted()
        caption = reader.lists["dc:description"]?.first
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var lists: [String: [String]] = [:]
        private var path: [String] = [], text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            path.append(name)
            text = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "rdf:li", path.count >= 3 {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { lists[path[path.count - 3], default: []].append(value) }
            }
            path.removeLast()
            text = ""
        }
    }
}
