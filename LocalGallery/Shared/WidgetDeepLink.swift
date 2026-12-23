import Foundation

/// URL construction + parsing for widget → app deep links.
///
/// Schemes:
///   localgallery://memory/<id>
///   localgallery://folder/<id>
///   localgallery://tags?paths=<urlencoded>&paths=<urlencoded>...
///
/// Tag paths use repeated query items rather than a comma-joined value so a
/// literal comma in any path round-trips intact.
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
            c.queryItems = paths.map { URLQueryItem(name: "paths", value: $0) }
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
            let items = comps?.queryItems?.filter { $0.name == "paths" } ?? []
            var paths: [String] = []
            for item in items {
                guard let v = item.value, !v.isEmpty else { continue }
                paths.append(contentsOf: legacyPaths(in: v) ?? [v])
            }
            return paths.isEmpty ? nil : .tags(paths: paths)
        default:
            return nil
        }
    }

    /// The paths of a legacy comma-joined value, or `nil` when `value` is one
    /// path. A tag name can contain a comma ("Places/Buenos Aires, AR"), so
    /// the value counts as a list only when every part is a path of its own,
    /// with a namespace and a `/`.
    private static func legacyPaths(in value: String) -> [String]? {
        let parts = value.split(separator: ",").map(String.init)
        guard parts.count > 1, parts.allSatisfy({ $0.contains("/") }) else { return nil }
        return parts
    }
}
