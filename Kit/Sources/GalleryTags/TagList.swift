import Foundation

/// The tags that the app finds, from `Tags/tags.txt`. Its first lines say how
/// to read it.
struct TagList: Sendable {
    /// Those that SigLIP 2 looks for, such as `Places/Historic/Aqueduct`, in
    /// the order of `words.bin` and `choice.json`.
    private(set) var paths: [String] = []
    /// The tag for each of the classifier's labels. A label that isn't in the
    /// list says too little, such as `structure` or `chair`.
    private(set) var labels: [String: String] = [:]

    init(_ text: String) {
        var group = ""
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count > 1 else {
                group = parts[0]
                continue
            }
            let path = group + "/" + parts[0]
            if !parts[1].isEmpty { paths.append(path) }
            if parts.count > 2 { for label in parts[2].split(separator: " ") { labels[String(label)] = path } }
        }
    }
}
