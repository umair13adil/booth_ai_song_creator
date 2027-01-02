import Foundation

/// What the dropped-in writing is. It decides how Booth spots the music: a film or a book gets cues that play once and
/// end, a game gets loops that can play for as long as the player stays.
enum StoryMedium: String, Codable, CaseIterable, Identifiable {
    case film = "Film", book = "Book", game = "Game"
    var id: String { rawValue }
    var title: String {
        switch self { case .film: return "Film or series script"; case .book: return "Book or story"; case .game: return "Game" }
    }
    var about: String {
        switch self {
        case .film: return "A cue for each scene that starts and ends, plus a main title and end credits."
        case .book: return "A track for each chapter, like an audiobook or a soundtrack album."
        case .game: return "A seamless loop for each level, with a calm and an intense layer that line up bar for bar, plus menu and stingers."
        }
    }
}

/// One scene, chapter or level of the writing, with its own text. `hints` holds what a spreadsheet or JSON level file
/// said outright (a "mood", "tempo" or "length" column). Booth follows those over what it reads from the words.
struct StoryPart {
    var heading: String
    var text: String
    var hints: [String: String] = [:]
    var words: Int { StoryText.countWords(text) }
}

/// The writing Booth read, split into the parts the music follows.
struct StoryDocument {
    var title: String
    var medium: StoryMedium
    var parts: [StoryPart]
    /// What the file was, in plain words ("EPUB book", "Fountain screenplay"...).
    var sourceKind = "Text"
    var sourceName = ""
    var words: Int { parts.reduce(0) { $0 + $1.words } }
}

/// Turns plain text (from any file, or pasted) into the parts music follows: scenes of a script, chapters of a book,
/// levels of a game. A port of StoryText.cs: pure functions, tested.
enum StoryText {
    static func countWords(_ text: String) -> Int {
        var n = 0
        var inWord = false
        for ch in text.unicodeScalars {
            let w = CharacterSet.letters.contains(ch) || CharacterSet.decimalDigits.contains(ch) || ch == "'"
            if w && !inWord { n += 1 }
            inWord = w
        }
        return n
    }

    private static let slugline = #"^(?:(?:INT|EXT|EST|INT\.?/EXT|I/E)[\.\s]|\.(?!\.)\p{L})"#
    private static let chapter = #"^(?:#{1,3}\s+\S|(?:prologue|epilogue|interlude|chapter)\b\W*$|(?:prologue|epilogue|interlude)\s*[:\-–—]|(?:chapter|part|book|act)\s+(?:\d+|[ivxlcdm]+\b|(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty)\b))"#
    /// Level 1, Stage 2-3, World 1-1, Zone: Lava Caves, Boss: The Warden, Mission 4, Area 51, Map 3.
    private static let level = #"^(?:level|stage|world|zone|area|mission|boss|map|quest|dungeon|round|wave|episode)(?:\s*[\d#]|\s*[:\-–—]\s*\S|\s+(?:one|two|three|four|five|six|seven|eight|nine|ten)\b)"#
    private static let gameWords = #"\b(level|levels|stage|player|players|enemy|enemies|boss|checkpoint|spawn|spawns|npc|npcs|quest|power-?up|loot|respawn|hp|xp|platform|puzzle|gameplay|biome|minimap|cutscene)\b"#

    static func isChapter(_ s: String) -> Bool { Rx.test(chapter, s, [.caseInsensitive]) }
    static func isLevel(_ s: String) -> Bool { Rx.test(level, s, [.caseInsensitive]) }

    static func isSlugline(_ line: String) -> Bool { line.count <= 90 && Rx.test(slugline, line) && !line.hasPrefix("..") }

    static func isHeading(_ line: String) -> (yes: Bool, slug: Bool) {
        if line.isEmpty || line.count > 90 { return (false, false) }
        if isSlugline(line) { return (true, true) }
        if line.hasSuffix(".") && !line.hasPrefix("#") && countWords(line) > 6 { return (false, false) }
        return (isChapter(line) || isLevel(line) || Rx.test(#"^scene\s+\d+"#, line, [.caseInsensitive]), false)
    }

    /// The heading as people would read it: no markdown hashes, no Fountain dot, no trailing colon.
    static func cleanHeading(_ line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s = String(s.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces) }
        else if s.hasPrefix(".") && !s.hasPrefix("..") { s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces) }
        while s.hasSuffix(":") { s.removeLast() }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// Whether this is a script, a book or a game, from the words alone.
    static func guessMedium(_ text: String, sluglines: Int) -> StoryMedium {
        let words = max(1, countWords(text))
        if sluglines >= 2 { return .film }
        let game = Rx.count(gameWords, text, [.caseInsensitive])
        if game >= 3 && Double(game) * 1000 / Double(words) >= 4 { return .game }
        return .book
    }

    /// Splits text at its scene, chapter or level headings. Writing with no headings is cut into even parts at paragraph
    /// breaks, so a short story still gets more than one cue. `medium` forces the kind; otherwise Booth guesses it.
    static func split(_ text: String, title: String, medium: StoryMedium? = nil, sourceKind: String = "Text") -> StoryDocument {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n").map { l in String(l.reversed().drop { $0.isWhitespace }.reversed()) }
        var parts: [StoryPart] = []
        var sluglines = 0
        var heading: String?
        var body = ""
        var titleFound = title

        func flush() {
            let t = body.trimmingCharacters(in: .whitespacesAndNewlines)
            // Writing before the first heading only counts when there's enough of it to score.
            if heading != nil || countWords(t) >= 40, heading != nil || !t.isEmpty { parts.append(StoryPart(heading: heading ?? "Opening", text: t)) }
            body = ""
        }

        for (i, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            // A Fountain title page ("Title: ...") or a top-level markdown title names the story, not a scene.
            if i < 12 && line.lowercased().hasPrefix("title:") && line.count > 6 {
                titleFound = String(line.dropFirst(6)).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "_*")))
                continue
            }
            if parts.isEmpty && heading == nil && body.isEmpty && line.hasPrefix("# "),
               !isChapter(String(line.dropFirst(2))), !isLevel(String(line.dropFirst(2))), lines[(i + 1)...].contains(where: { $0.hasPrefix("## ") }) {
                titleFound = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                continue
            }
            let h = isHeading(line)
            if h.yes {
                if h.slug { sluglines += 1 }
                flush()
                heading = cleanHeading(line)
                continue
            }
            body += raw + "\n"
        }
        flush()

        let kind = medium ?? guessMedium(text, sluglines: sluglines)
        // One long part with no headings in it reads better as a few: a short story still gets more than one cue.
        if parts.isEmpty || (parts.count == 1 && parts[0].words > 700) { parts = chunk(parts.count == 1 ? parts[0].text : text, kind) }
        return StoryDocument(title: titleFound.isEmpty ? "Untitled story" : titleFound, medium: kind, parts: parts, sourceKind: sourceKind)
    }

    /// Writing with no headings, cut at paragraph breaks into parts of about the same length.
    static func chunk(_ text: String, _ medium: StoryMedium) -> [StoryPart] {
        let paragraphs = Rx.split(#"\n\s*\n"#, text.trimmingCharacters(in: .whitespacesAndNewlines))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let words = countWords(text)
        if words == 0 { return [] }
        // About 350 words a part, between 1 and 12 parts.
        var count = min(12, max(1, Int((Double(words) / 350).rounded())))
        count = min(count, max(1, paragraphs.count))
        let per = Double(words) / Double(count)
        var output: [StoryPart] = []
        var sb = ""
        var have = 0
        for p in paragraphs {
            sb += p + "\n\n"
            have += countWords(p)
            if Double(have) >= per * Double(output.count + 1) && output.count < count - 1 {
                output.append(StoryPart(heading: partName(medium, output.count + 1), text: sb.trimmingCharacters(in: .whitespacesAndNewlines)))
                sb = ""
            }
        }
        if !sb.isEmpty { output.append(StoryPart(heading: partName(medium, output.count + 1), text: sb.trimmingCharacters(in: .whitespacesAndNewlines))) }
        return output
    }

    static func partName(_ m: StoryMedium, _ n: Int) -> String {
        switch m { case .film: return "Scene \(n)"; case .game: return "Level \(n)"; case .book: return "Part \(n)" }
    }

    // MARK: - Tables (Excel sheets, CSV)

    static let headingColumns = ["title", "name", "scene", "chapter", "level", "stage", "cue", "track", "episode", "mission", "world", "zone"]

    /// The kind of value a column holds, from its header.
    static func hintFor(_ header: String) -> String? {
        let h = header.trimmingCharacters(in: .whitespaces).lowercased()
        if Rx.test(#"\b(mood|feel|feeling|emotion|tone|vibe|atmosphere)\b"#, h) { return "mood" }
        if Rx.test(#"\b(bpm|tempo)\b"#, h) { return "bpm" }
        if Rx.test(#"\b(length|duration|seconds|secs|minutes|mins|time|runtime)\b"#, h) { return "length" }
        if Rx.test(#"\b(style|genre|music)\b"#, h) { return "style" }
        if Rx.test(#"\b(intensity|energy|danger|difficulty)\b"#, h) { return "intensity" }
        return nil
    }

    /// Rows of a sheet to parts. The first row is read as the header when it looks like one: its "title", "level" or
    /// "scene" column names each part, the other columns become the text Booth reads, and "mood", "tempo", "length" and
    /// "style" columns are taken as they are.
    static func fromTable(_ rows: [[String]], title: String, sourceKind: String) -> StoryDocument {
        let data = rows.filter { $0.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
        guard let first = data.first else { return StoryDocument(title: title, medium: .book, parts: [], sourceKind: sourceKind) }
        let header = first.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count >= 2
            && first.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty || Double($0.trimmingCharacters(in: .whitespaces)) == nil } && data.count > 1
        let names = header ? first.map { $0.trimmingCharacters(in: .whitespaces) } : first.indices.map { "Column \($0 + 1)" }
        let body = header ? Array(data.dropFirst()) : data
        var headingCol = header ? (names.firstIndex { n in headingColumns.contains { Rx.test("\\b\($0)\\b", n, [.caseInsensitive]) } } ?? -1) : -1
        if headingCol < 0 && header && names.count > 1 { headingCol = 0 }

        var parts: [StoryPart] = []
        var all = ""
        for (r, row) in body.enumerated() {
            var hints: [String: String] = [:]
            var text = ""
            for (c, cell) in row.enumerated() {
                let v = cell.trimmingCharacters(in: .whitespacesAndNewlines)
                if v.isEmpty || c == headingCol { continue }
                let name = c < names.count ? names[c] : "Column \(c + 1)"
                if header, let hint = hintFor(name) { hints[hint] = v }
                text += header ? "\(name): \(v). " : v + " "
            }
            var heading = headingCol >= 0 && headingCol < row.count && !row[headingCol].trimmingCharacters(in: .whitespaces).isEmpty
                ? row[headingCol].trimmingCharacters(in: .whitespaces) : "Row \(r + 1)"
            if headingCol >= 0 && header && Rx.test(#"^\d+$"#, heading) { heading = "\(names[headingCol]) \(heading)" }
            parts.append(StoryPart(heading: heading, text: text.trimmingCharacters(in: .whitespaces), hints: hints))
            all += heading + " " + text + " "
        }

        let columns = names.joined(separator: " ").lowercased()
        let medium: StoryMedium = Rx.test(#"\b(level|stage|world|boss|enemy|enemies|biome|zone|wave|mission)\b"#, columns) ? .game
            : Rx.test(#"\b(scene|shot|int|ext|location)\b"#, columns) ? .film
            : Rx.test(#"\b(chapter|page)\b"#, columns) ? .book
            : guessMedium(all, sluglines: parts.filter { isSlugline($0.heading) }.count)
        return StoryDocument(title: title, medium: medium, parts: parts, sourceKind: sourceKind)
    }

    /// Comma- or tab-separated text, with quoted fields.
    static func parseDelimited(_ text: String, _ separator: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if quoted {
                if ch == "\"" && i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 1 }
                else if ch == "\"" { quoted = false }
                else { field.append(ch) }
                i += 1
                continue
            }
            if ch == "\"" && field.isEmpty { quoted = true }
            else if ch == separator { row.append(field); field = "" }
            else if ch == "\n" || ch == "\r" || ch == "\r\n" {
                row.append(field); field = ""
                rows.append(row); row = []
            } else { field.append(ch) }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    // MARK: - Markup

    /// HTML or XHTML to plain text, keeping paragraph breaks and marking headings so `split` sees them.
    static func fromHtml(_ html: String) -> String {
        var s = Rx.replace(#"<(script|style|head)\b.*?</\1>"#, html, "", [.dotMatchesLineSeparators, .caseInsensitive])
        s = Rx.replace(#"<h[1-3]\b[^>]*>(.*?)</h[1-3]>"#, s, [.dotMatchesLineSeparators, .caseInsensitive]) { m in
            "\n\n## " + Rx.replace("<[^>]+>", m[1], " ").trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n"
        }
        s = Rx.replace(#"<br\s*/?>"#, s, "\n", [.caseInsensitive])
        s = Rx.replace(#"</(p|div|li|tr|blockquote|section|h[4-6])>"#, s, "\n\n", [.caseInsensitive])
        s = Rx.replace("<[^>]+>", s, " ")
        s = decodeEntities(s)
        s = Rx.replace("[ \\t\\u00a0]+", s, " ")
        s = Rx.replace(" *\\n *", s, "\n")
        s = Rx.replace("\\n{3,}", s, "\n\n")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The HTML entities books use: named ones for quotes and dashes, and numbered ones.
    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00a0}", "mdash": "—", "ndash": "–", "hellip": "…",
            "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "copy": "©", "eacute": "é", "egrave": "è", "aacute": "á", "uuml": "ü",
        ]
        return Rx.replace(#"&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);"#, s) { m in
            let e = m[1]
            if e.hasPrefix("#x"), let v = UInt32(e.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { return String(Character(u)) }
            if e.hasPrefix("#"), let v = UInt32(e.dropFirst()), let u = Unicode.Scalar(v) { return String(Character(u)) }
            return named[e] ?? m[0]
        }
    }
}
