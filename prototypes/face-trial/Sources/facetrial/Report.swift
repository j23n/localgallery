import Foundation

/// What the page shows. It's written into the page as JSON.
struct Report: Codable {
    struct Face: Codable {
        var photo: String
        /// The file with its picture.
        var picture: String
    }

    /// One way to find faces and tell them apart.
    struct Way: Codable {
        var finder: String
        var recognizer: String
        /// The numbers of the faces that this finder found.
        var likeness: [Double]
        /// For each likeness, the groups, largest first.
        var groups: [[[Int]]]
    }

    struct Line: Codable {
        var what: String
        var value: String
    }

    var photos: Int
    var faces: [Face]
    var ways: [Way]
    /// Faces that only one of the finders found.
    var onlyYuNet: [Int]
    var onlyApple: [Int]
    var numbers: [Line]

    func page() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        // A file's name can't end the script.
        let data = String(decoding: try encoder.encode(self), as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")
        return Self.html.replacingOccurrences(of: "/*DATA*/null", with: data)
    }

    private static let html = #"""
        <!doctype html>
        <html lang="en">
        <meta charset="utf-8">
        <title>Face trial</title>
        <style>
            body { font: 15px/1.45 system-ui; margin: 0 auto; max-width: 1100px; padding: 24px; color: #1c1a16; background: #faf7f2; }
            h1 { font-size: 26px; } h2 { font-size: 18px; margin: 28px 0 8px; }
            .bar { position: sticky; top: 0; background: #faf7f2; padding: 12px 0; display: flex; gap: 24px; flex-wrap: wrap; border-bottom: 1px solid #ddd5c8; }
            .faces { display: flex; flex-wrap: wrap; gap: 4px; }
            .faces img { width: 84px; height: 84px; border-radius: 6px; background: #eee; }
            .group { margin: 14px 0; padding: 10px; background: #fff; border-radius: 12px; }
            .group p { margin: 0 0 6px; color: #5e574d; }
            td { padding: 2px 18px 2px 0; }
        </style>
        <h1>Face trial</h1>
        <p>Each box should be one person, and each person should have one box. Move the slider to the place with the fewest mistakes, for each of the choices. Look for two people in one box first: that's worse than one person in two.</p>
        <div class="bar">
            <label>Method <select id="way"></select></label>
            <label>How alike <input id="likeness" type="range" min="0" step="1"> <span id="value"></span></label>
            <span id="summary"></span>
        </div>
        <div id="groups"></div>
        <h2 id="aloneTitle"></h2><div class="faces" id="alone"></div>
        <h2 id="yunetTitle"></h2><div class="faces" id="yunet"></div>
        <h2 id="appleTitle"></h2><div class="faces" id="apple"></div>
        <h2>Numbers</h2><table id="numbers"></table>
        <script>
            const data = /*DATA*/null;
            const $ = id => document.getElementById(id);
            function count(number, word) {
                return `${number} ${word}${number === 1 ? "" : "s"}`;
            }
            function faces(into, list) {
                into.replaceChildren(...list.map(index => {
                    const image = new Image();
                    image.loading = "lazy";
                    image.src = data.faces[index].picture;
                    image.title = image.alt = data.faces[index].photo;
                    return image;
                }));
            }
            function show() {
                const way = data.ways[$("way").value], step = Number($("likeness").value), all = way.groups[step];
                const groups = all.filter(group => group.length > 1), alone = all.filter(group => group.length === 1).flat();
                $("value").textContent = way.likeness[step].toFixed(2);
                $("summary").textContent = `${count(groups.length, "group")}, ${count(alone.length, "face")} alone`;
                $("groups").replaceChildren(...groups.map(group => {
                    const box = document.createElement("div"), title = document.createElement("p"), row = document.createElement("div");
                    box.className = "group"; row.className = "faces"; title.textContent = `${group.length} faces`;
                    faces(row, group); box.append(title, row);
                    return box;
                }));
                $("aloneTitle").textContent = `Alone (${alone.length})`;
                faces($("alone"), alone);
            }
            function choose() {
                const way = data.ways[$("way").value];
                $("likeness").max = way.likeness.length - 1;
                $("likeness").value = Math.floor(way.likeness.length / 2);
                show();
            }
            data.ways.forEach((way, index) => $("way").add(new Option(`${way.finder} finds, ${way.recognizer} compares`, index)));
            $("way").onchange = choose;
            $("likeness").oninput = show;
            $("yunetTitle").textContent = `Only YuNet found these (${data.onlyYuNet.length})`;
            faces($("yunet"), data.onlyYuNet);
            $("appleTitle").textContent = `Only Apple found these (${data.onlyApple.length})`;
            faces($("apple"), data.onlyApple);
            for (const line of data.numbers) {
                const row = $("numbers").insertRow();
                row.insertCell().textContent = line.what;
                row.insertCell().textContent = line.value;
            }
            if (data.ways.length) choose();
        </script>
        </html>
        """#
}
