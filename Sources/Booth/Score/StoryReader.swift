import Foundation
import PDFKit

/// Reads the writing a soundtrack is made for, from whatever file it comes in: a screenplay (Fountain, Final Draft,
/// PDF), a book (EPUB, Word, PDF, text), a story, a game design document, or a level list (Excel, CSV, JSON).
/// Everything is read on this Mac, with no AI and nothing sent anywhere. A port of StoryReader.cs.
enum StoryReader {
    static let extensions = ["txt", "md", "markdown", "fountain", "spmd", "fdx", "epub", "pdf", "docx", "xlsx", "xlsm", "csv", "tsv",
                             "json", "yaml", "yml", "html", "htm", "xhtml"]

    static func canRead(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    /// The largest file Booth reads: a long novel as EPUB or PDF is well under this.
    static let maxBytes = 80 * 1024 * 1024

    struct Failure: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    static func read(_ url: URL) throws -> StoryDocument {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
        if size < 0 { throw Failure(message: "Booth couldn't find that file.") }
        if size > maxBytes { throw Failure(message: "That file is too big to read (over 80 MB).") }
        let name = url.deletingPathExtension().lastPathComponent
        var doc: StoryDocument
        switch url.pathExtension.lowercased() {
        case "fountain", "spmd": doc = StoryText.split(try text(url), title: name, medium: .film, sourceKind: "Fountain screenplay")
        case "fdx": doc = try finalDraft(url, name)
        case "epub": doc = try epub(url, name)
        case "pdf": doc = try pdf(url, name)
        case "docx": doc = try docx(url, name)
        case "xlsx", "xlsm": doc = try excel(url, name)
        case "csv": doc = StoryText.fromTable(StoryText.parseDelimited(try text(url), ","), title: name, sourceKind: "CSV sheet")
        case "tsv": doc = StoryText.fromTable(StoryText.parseDelimited(try text(url), "\t"), title: name, sourceKind: "TSV sheet")
        case "json": doc = try json(try text(url), name)
        case "html", "htm", "xhtml": doc = StoryText.split(StoryText.fromHtml(try text(url)), title: name, sourceKind: "Web page")
        case "yaml", "yml": doc = StoryText.split(try text(url), title: name, medium: .game, sourceKind: "YAML file")
        default: doc = StoryText.split(try text(url), title: name, sourceKind: "Text")
        }
        if doc.parts.isEmpty || doc.words < 3 {
            throw Failure(message: "Booth couldn't find any words in that file. If it's a scanned PDF, export it with text, or paste the text instead.")
        }
        doc.sourceName = url.lastPathComponent
        return doc
    }

    /// Text pasted straight into Booth.
    static func fromPasted(_ text: String, medium: StoryMedium? = nil) -> StoryDocument {
        var doc = StoryText.split(text, title: "", medium: medium, sourceKind: "Pasted text")
        if doc.title == "Untitled story" { doc.title = "My story" }
        return doc
    }

    /// UTF-8 with or without a mark; anything that isn't valid UTF-8 is read as Windows Latin.
    static func text(_ url: URL) throws -> String {
        let d = try Data(contentsOf: url)
        if let s = String(data: d, encoding: .utf8) { return s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s }
        return String(data: d, encoding: .windowsCP1252) ?? String(decoding: d, as: UTF8.self)
    }

    // MARK: - XML

    /// No DTDs and no outside entities: an EPUB or Word file can't make Booth fetch anything.
    static func xml(_ data: Data?) -> XMLDocument? {
        guard let data, !data.isEmpty else { return nil }
        return try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
    }

    static func descendants(_ n: XMLNode?) -> [XMLElement] {
        var out: [XMLElement] = []
        func walk(_ n: XMLNode) {
            for c in n.children ?? [] {
                if let e = c as? XMLElement { out.append(e) }
                walk(c)
            }
        }
        if let n { walk(n) }
        return out
    }

    static func local(_ e: XMLNode) -> String { e.localName ?? e.name ?? "" }

    static func attribute(_ e: XMLElement, _ name: String) -> String? {
        e.attributes?.first { local($0) == name }?.stringValue
    }

    static func combine(_ folder: String, _ href: String) -> String {
        let path = (folder.isEmpty ? "" : folder + "/") + (href.components(separatedBy: "#")[0].removingPercentEncoding ?? href)
        var stack: [String] = []
        for bit in path.components(separatedBy: "/") {
            if bit == ".." { if !stack.isEmpty { stack.removeLast() } } else if bit != "." && !bit.isEmpty { stack.append(bit) }
        }
        return stack.joined(separator: "/")
    }

    // MARK: - EPUB

    private static let frontMatter = #"^(copyright|contents|table of contents|acknowledg|dedication|about the author|also by|title page|cover|index|imprint|colophon)"#

    /// An EPUB is a ZIP of XHTML pages in reading order (the "spine"). Each page that holds a chapter becomes a part;
    /// covers, contents and copyright pages are left out.
    static func epub(_ url: URL, _ name: String) throws -> StoryDocument {
        let zip = try ZipReader(url)
        let container = xml(try zip.read("META-INF/container.xml"))
        guard let opfPath = descendants(container).first(where: { local($0) == "rootfile" }).flatMap({ attribute($0, "full-path") })
                ?? zip.entries.first(where: { $0.name.lowercased().hasSuffix(".opf") })?.name else {
            throw Failure(message: "That EPUB has no table of its pages.")
        }
        guard let opf = xml(try zip.read(opfPath)) else { throw Failure(message: "That EPUB's page list can't be read.") }
        let folder = opfPath.contains("/") ? String(opfPath[..<opfPath.lastIndex(of: "/")!]) : ""
        let all = descendants(opf)
        let title = all.first { local($0) == "title" }?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        var manifest: [String: String] = [:]
        for e in all where local(e) == "item" {
            if let id = attribute(e, "id"), let href = attribute(e, "href") { manifest[id] = href }
        }
        let spine = all.filter { local($0) == "itemref" }.compactMap { attribute($0, "idref") }

        var parts: [StoryPart] = []
        for id in spine {
            guard let href = manifest[id] else { continue }
            let html = try zip.text(combine(folder, href))
            if html.isEmpty { continue }
            var heading = ""
            if let h = Rx.first(#"<h[1-3]\b[^>]*>(.*?)</h[1-3]>"#, html, [.dotMatchesLineSeparators, .caseInsensitive]) {
                heading = StoryText.decodeEntities(Rx.replace("<[^>]+>", h[1], " ")).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if let t = Rx.first(#"<title>(.*?)</title>"#, html, [.dotMatchesLineSeparators, .caseInsensitive]) {
                heading = StoryText.decodeEntities(t[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            heading = Rx.replace(#"\s+"#, heading, " ")
            let text = StoryText.fromHtml(html)
            if StoryText.countWords(text) < 60 || Rx.test(frontMatter, heading, [.caseInsensitive]) { continue }
            if heading.isEmpty || heading.count > 90 { heading = "Chapter \(parts.count + 1)" }
            parts.append(StoryPart(heading: heading, text: text))
        }
        return StoryDocument(title: (title?.isEmpty ?? true) ? name : title!, medium: .book, parts: parts, sourceKind: "EPUB book")
    }

    // MARK: - Word

    /// A Word document's paragraphs, with its Heading styles marked as headings.
    static func docx(_ url: URL, _ name: String) throws -> StoryDocument {
        let zip = try ZipReader(url)
        guard let doc = xml(try zip.read("word/document.xml")) else { throw Failure(message: "That Word file has no text in it.") }
        var sb = ""
        for p in descendants(doc) where local(p) == "p" {
            let inner = descendants(p)
            let text = inner.compactMap { e -> String? in
                switch local(e) {
                case "t": return e.stringValue ?? ""
                case "tab": return "\t"
                case "br": return "\n"
                default: return nil
                }
            }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { sb += "\n"; continue }
            let style = inner.first { local($0) == "pStyle" }.flatMap { attribute($0, "val") } ?? ""
            if Rx.test(#"^(Heading|Titre|berschrift)[12]$"#, style, [.caseInsensitive]) || style.caseInsensitiveCompare("SceneHeading") == .orderedSame { sb += "\n## " }
            else if style.caseInsensitiveCompare("Title") == .orderedSame { sb += "Title: " }
            sb += text + "\n\n"
        }
        return StoryText.split(sb, title: name, sourceKind: "Word document")
    }

    // MARK: - Final Draft

    /// Final Draft's .fdx: paragraphs typed as Scene Heading, Action, Character and Dialogue.
    static func finalDraft(_ url: URL, _ name: String) throws -> StoryDocument {
        guard let x = xml(try Data(contentsOf: url)) else { throw Failure(message: "That Final Draft file can't be read.") }
        var sb = ""
        for p in descendants(x) where local(p) == "Paragraph" {
            let type = attribute(p, "Type") ?? ""
            let text = (p.children ?? []).compactMap { $0 as? XMLElement }.filter { local($0) == "Text" }.map { $0.stringValue ?? "" }
                .joined().trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            if type == "Scene Heading" {
                var heading = text.uppercased()
                if !StoryText.isSlugline(heading) { heading = "." + heading }
                sb += "\n" + heading + "\n\n"
            } else {
                sb += (type == "Character" ? text.uppercased() : text) + "\n"
            }
        }
        return StoryText.split(sb, title: name, medium: .film, sourceKind: "Final Draft screenplay")
    }

    // MARK: - PDF

    /// A PDF's lines in reading order, with a blank line wherever the gap to the next line is wider than a line.
    /// Scanned pages (pictures of text) have no words to read.
    static func pdf(_ url: URL, _ name: String) throws -> StoryDocument {
        guard let pdf = PDFDocument(url: url) else { throw Failure(message: "That PDF can't be opened. It may be locked with a password.") }
        var sb = ""
        for i in 0..<pdf.pageCount {
            guard let page = pdf.page(at: i) else { continue }
            let lines = (page.selection(for: page.bounds(for: .mediaBox))?.selectionsByLine() ?? [])
                .map { (y: $0.bounds(for: page).minY, height: max(1, $0.bounds(for: page).height), text: ($0.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) }
            var last: CGFloat?
            for l in lines {
                if l.text.isEmpty || Rx.test(#"^\d+\.?$"#, l.text) { continue }   // page numbers
                if let y = last, y - l.y > l.height * 2.1 { sb += "\n" }
                sb += l.text + "\n"
                last = l.y
            }
            sb += "\n"
        }
        let title = (pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return StoryText.split(sb, title: (title?.isEmpty ?? true) ? name : title!, sourceKind: "PDF")
    }

    // MARK: - Excel

    /// An Excel workbook (.xlsx): the sheet that looks like a level, scene or chapter list, or the biggest one.
    static func excel(_ url: URL, _ name: String) throws -> StoryDocument {
        let sheets = try excelSheets(try ZipReader(url))
        guard !sheets.isEmpty else { throw Failure(message: "That workbook has no sheets Booth can read.") }
        func filled(_ rows: [[String]]) -> Int { rows.filter { $0.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }.count }
        let pick = sheets.enumerated().max { a, b in
            let ka = (Rx.test("level|stage|scene|chapter|world|mission|story|cue", a.element.name, [.caseInsensitive]) ? 1 : 0, filled(a.element.rows), -a.offset)
            let kb = (Rx.test("level|stage|scene|chapter|world|mission|story|cue", b.element.name, [.caseInsensitive]) ? 1 : 0, filled(b.element.rows), -b.offset)
            return ka < kb
        }!.element
        return StoryText.fromTable(pick.rows, title: name, sourceKind: sheets.count > 1 ? "Excel sheet \"\(pick.name)\"" : "Excel sheet")
    }

    static func excelSheets(_ zip: ZipReader) throws -> [(name: String, rows: [[String]])] {
        var shared: [String] = []
        if let ss = xml(try zip.read("xl/sharedStrings.xml")), let root = ss.rootElement() {
            for si in (root.children ?? []).compactMap({ $0 as? XMLElement }) where local(si) == "si" {
                shared.append(descendants(si).filter { local($0) == "t" }.map { $0.stringValue ?? "" }.joined())
            }
        }
        var rels: [String: String] = [:]
        if let r = xml(try zip.read("xl/_rels/workbook.xml.rels"))?.rootElement() {
            for e in (r.children ?? []).compactMap({ $0 as? XMLElement }) {
                if let id = attribute(e, "Id"), let target = attribute(e, "Target") { rels[id] = target }
            }
        }
        var output: [(name: String, rows: [[String]])] = []
        let sheetEls = descendants(xml(try zip.read("xl/workbook.xml"))).filter { local($0) == "sheet" }
        for (i, s) in sheetEls.enumerated() {
            let rid = attribute(s, "id")
            let target = rid.flatMap { rels[$0] } ?? "worksheets/sheet\(i + 1).xml"
            let file = target.hasPrefix("/") ? String(target.drop { $0 == "/" }) : combine("xl", target)
            guard let sheet = xml(try zip.read(file)) else { continue }
            output.append((attribute(s, "name") ?? "Sheet \(i + 1)", sheetRows(sheet, shared)))
        }
        if output.isEmpty, let only = xml(try zip.read("xl/worksheets/sheet1.xml")) { output.append(("Sheet 1", sheetRows(only, shared))) }
        return output
    }

    static func sheetRows(_ sheet: XMLDocument, _ shared: [String]) -> [[String]] {
        var rows: [[String]] = []
        for row in descendants(sheet) where local(row) == "row" {
            var cells: [Int: String] = [:]
            var next = 0
            for c in (row.children ?? []).compactMap({ $0 as? XMLElement }) where local(c) == "c" {
                let col = attribute(c, "r").map(column) ?? next
                next = col + 1
                let type = attribute(c, "t")
                let v = (c.children ?? []).compactMap { $0 as? XMLElement }.first { local($0) == "v" }?.stringValue ?? ""
                switch type {
                case "s": cells[col] = Int(v).flatMap { $0 >= 0 && $0 < shared.count ? shared[$0] : nil } ?? v
                case "inlineStr": cells[col] = descendants(c).filter { local($0) == "t" }.map { $0.stringValue ?? "" }.joined()
                case "b": cells[col] = v == "1" ? "Yes" : "No"
                default: cells[col] = v
                }
            }
            guard let width = cells.keys.max().map({ $0 + 1 }) else { continue }
            rows.append((0..<width).map { cells[$0] ?? "" })
        }
        return rows
    }

    /// "C7" is column 2 (from 0).
    static func column(_ reference: String) -> Int {
        var n = 0
        for ch in reference.uppercased() {
            guard let a = ch.asciiValue, a >= 65 && a <= 90 else { break }
            n = n * 26 + Int(a - 64)
        }
        return max(0, n - 1)
    }

    // MARK: - JSON level files

    static let nameKeys = ["name", "title", "level", "levelName", "scene", "chapter", "stage", "id"]

    private static func isBool(_ v: Any) -> Bool { (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false }

    private static func spaced(_ key: String) -> String { Rx.replace("([a-z])([A-Z])", key, "$1 $2") }

    /// A game's level file: the longest list of objects with names in it, one part per object. Every string in an
    /// object is read; "mood", "tempo", "length" and "style" keys are taken as they are.
    static func json(_ text: String, _ name: String) throws -> StoryDocument {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed, .fragmentsAllowed]) else {
            throw Failure(message: "That JSON file can't be read.")
        }
        var best: [Any]?
        var bestScore = 0
        func named(_ o: [String: Any]) -> Bool { o.keys.contains { k in nameKeys.contains { $0.caseInsensitiveCompare(k) == .orderedSame } } }
        func find(_ e: Any, _ depth: Int) {
            if depth > 6 { return }
            if let a = e as? [Any] {
                let score = a.filter { ($0 as? [String: Any]).map(named) ?? false }.count
                if score > bestScore { bestScore = score; best = a }
                for x in a { find(x, depth + 1) }
            } else if let o = e as? [String: Any] {
                for k in o.keys.sorted() { find(o[k]!, depth + 1) }
            }
        }
        find(root, 0)
        var title = name
        if let o = root as? [String: Any], let t = (o["title"] ?? o["name"] ?? o["game"]) as? String { title = t }

        guard let list = best else {
            var all = ""
            flatten(root, "", &all, 0)
            return StoryText.split(all, title: title, medium: .game, sourceKind: "JSON file")
        }
        var parts: [StoryPart] = []
        for case let item as [String: Any] in list {
            var heading: String?
            for k in nameKeys {
                guard let key = item.keys.first(where: { $0.caseInsensitiveCompare(k) == .orderedSame }), let v = item[key] else { continue }
                if let s = v as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty { heading = s; break }
                if let n = v as? NSNumber, !isBool(n) { heading = "Level \(n)"; break }
            }
            var hints: [String: String] = [:]
            for (k, v) in item {
                guard let hint = StoryText.hintFor(spaced(k)) else { continue }
                if let s = v as? String { hints[hint] = s } else if let n = v as? NSNumber, !isBool(n) { hints[hint] = n.stringValue }
            }
            var sb = ""
            flatten(item, "", &sb, 0)
            parts.append(StoryPart(heading: heading ?? "Level \(parts.count + 1)", text: sb.trimmingCharacters(in: .whitespaces), hints: hints))
        }
        return StoryDocument(title: title, medium: .game, parts: parts, sourceKind: "JSON level file")
    }

    static func flatten(_ e: Any, _ key: String, _ sb: inout String, _ depth: Int) {
        if depth > 5 { return }
        if let o = e as? [String: Any] {
            for k in o.keys.sorted() { flatten(o[k]!, k, &sb, depth + 1) }
        } else if let a = e as? [Any] {
            for x in a { flatten(x, key, &sb, depth + 1) }
        } else if let s = e as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty && !Rx.test(#"^[#\w\-/\.]+\.(png|jpg|wav|ogg|mp3|tmx|prefab|asset)$"#, t, [.caseInsensitive]) {
                sb += key.isEmpty ? t + ". " : "\(spaced(key)): \(t). "
            }
        } else if isBool(e), (e as? NSNumber)?.boolValue == true, !key.isEmpty {
            sb += "\(spaced(key)). "
        }
    }
}
