import Foundation

/// URL construction + parsing for widget → app deep links.
///
/// Schemes:
///   localgallery://memory/<id>
///   localgallery://folder/<id>
///   localgallery://tags?v=2&paths=<urlencoded>&paths=<urlencoded>...
///
/// Tag paths use repeated query items rather than a comma-joined value so a
/// literal comma in any path round-trips intact. `v=2` marks that form: only
/// a URL without it is a legacy comma-joined one, because a single repeated
/// item ("Places/Buenos Aires, AR") is otherwise indistinguishable from a
/// legacy join of two paths.
enum WidgetDeepLink: Equatable {
    case memory(id: String)
    case folder(id: String)
    case tags(paths: [String])

    static let scheme = "localgallery"

    /// Returns the constructed URL, or `nil` when the inputs would produce an
    /// invalid URL. Callers should treat `nil` as "skip the deep link" rather
    /// than crashing — currently only happens for empty/whitespace ids.
    var url: URL? {
        var c = URLComponents()
        c.scheme = Self.scheme
        switch self {
        case .memory(let id):
            guard !id.isEmpty else { return nil }
            c.host = "memory"
            c.path = "/" + id
        case .folder(let id):
            guard !id.isEmpty else { return nil }
            c.host = "folder"
            c.path = "/" + id
        case .tags(let paths):
            guard !paths.isEmpty else { return nil }
            c.host = "tags"
            c.queryItems = [URLQueryItem(name: "v", value: "2")]
                + paths.map { URLQueryItem(name: "paths", value: $0) }
        }
        return c.url
    }

    static func parse(_ url: URL) -> WidgetDeepLink? {
        guard url.scheme == scheme,
              let host = url.host else { return nil }
        switch host {
        case "memory":
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return id.isEmpty ? nil : .memory(id: id)
        case "folder":
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return id.isEmpty ? nil : .folder(id: id)
        case "tags":
            // Accept both repeated `paths=` items and the legacy comma-joined
            // form so widgets installed on an older snapshot continue to work
            // until the user replaces them.
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let query = comps?.queryItems ?? []
            let isLegacy = !query.contains { $0.name == "v" && $0.value == "2" }
            var paths: [String] = []
            for item in query where item.name == "paths" {
                guard let v = item.value, !v.isEmpty else { continue }
                if isLegacy, v.contains(",") {
                    paths.append(contentsOf: v.split(separator: ",").map(String.init))
                } else {
                    paths.append(v)
                }
            }
            return paths.isEmpty ? nil : .tags(paths: paths)
        default:
            return nil
        }
    }
}
