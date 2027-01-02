import BoothSound
import Compression
import XCTest
@testable import Booth

/// Score a story or game, ported from the Windows app's SoundtrackTests.
final class ScoreTests: XCTestCase {
    static let script = """
        Title: The Last Monsoon

        INT. AYESHA'S KITCHEN - MORNING

        Soft light. A kettle hums. AYESHA makes tea in the quiet, calm morning. The house is peaceful and still.

        AYESHA
        Bilal, the tea is ready.

        BILAL
        Coming, Ayesha.

        EXT. LAHORE STREETS - NIGHT

        A chase! Bilal runs through traffic. Gunshots. He dodges a car, the attackers charge, a fight breaks out.
        He punches, kicks, and runs again. An explosion rocks the street!

        BILAL
        Run, Ayesha!

        AYESHA
        I'm running!

        EXT. GRAVEYARD - DAY

        A funeral. Ayesha cries at the grave. Tears, grief and loss. She is alone. Bilal stands with her in sorrow, saying goodbye.

        AYESHA
        I miss him already.

        INT. HAVELI - EVENING

        A wedding. Music, laughter and dancing. Ayesha and Bilal smile; everyone celebrates with joy. The mehndi party is happy and bright.

        BILAL
        We made it, Ayesha.
        """

    static func temp(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("booth-story-\(UUID().uuidString).\(ext)")
    }

    /// A ZIP with deflated entries, the way EPUB, Word and Excel files are made.
    static func zip(_ url: URL, _ files: [(String, String)]) throws {
        var out = Data(), central = Data()
        func w16(_ d: inout Data, _ v: Int) { d.append(UInt8(v & 0xff)); d.append(UInt8((v >> 8) & 0xff)) }
        func w32(_ d: inout Data, _ v: Int) { w16(&d, v & 0xffff); w16(&d, (v >> 16) & 0xffff) }
        for (name, text) in files {
            let raw = Data(text.utf8)
            var packed = Data(count: raw.count + 1024)
            let n = packed.withUnsafeMutableBytes { d in
                raw.withUnsafeBytes { s in
                    compression_encode_buffer(d.bindMemory(to: UInt8.self).baseAddress!, raw.count + 1024,
                                              s.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
                }
            }
            packed = packed.prefix(n)
            let nameData = Data(name.utf8)
            let offset = out.count
            w32(&out, 0x04034b50); w16(&out, 20); w16(&out, 0); w16(&out, 8); w16(&out, 0); w16(&out, 0)
            w32(&out, 0); w32(&out, packed.count); w32(&out, raw.count); w16(&out, nameData.count); w16(&out, 0)
            out.append(nameData); out.append(packed)
            w32(&central, 0x02014b50); w16(&central, 20); w16(&central, 20); w16(&central, 0); w16(&central, 8); w16(&central, 0); w16(&central, 0)
            w32(&central, 0); w32(&central, packed.count); w32(&central, raw.count); w16(&central, nameData.count)
            w16(&central, 0); w16(&central, 0); w16(&central, 0); w16(&central, 0); w32(&central, 0); w32(&central, offset)
            central.append(nameData)
        }
        let start = out.count
        out.append(central)
        w32(&out, 0x06054b50); w16(&out, 0); w16(&out, 0); w16(&out, files.count); w16(&out, files.count)
        w32(&out, central.count); w32(&out, start); w16(&out, 0)
        try out.write(to: url)
    }

    // MARK: - Reading

    func testAScriptSplitsAtItsScenes() {
        let doc = StoryText.split(Self.script, title: "file")
        XCTAssertEqual(doc.medium, .film)
        XCTAssertEqual(doc.title, "The Last Monsoon")
        XCTAssertEqual(doc.parts.count, 4)
        XCTAssertEqual(doc.parts.first?.heading, "INT. AYESHA'S KITCHEN - MORNING")
        XCTAssert(doc.parts[2].text.contains("funeral"))
    }

    func testScenesGetTheMoodTheirWordsHave() {
        let doc = StoryText.split(Self.script, title: "file")
        let r = ThemeReader.read(doc)
        XCTAssertEqual(r.parts.map(\.mood), [.calm, .action, .sad, .joyful])
        XCTAssertGreaterThan(r.parts[1].intensity, r.parts[2].intensity)
        XCTAssertEqual(r.parts[1].setting, .city)
        XCTAssertEqual(r.parts[3].setting, .castle)   // a haveli
        XCTAssert(r.characters.contains("Ayesha"))
        XCTAssert(r.characters.contains("Bilal"))
        XCTAssert(r.southAsian, "Lahore, haveli and mehndi set it in South Asia")
    }

    func testNotTakesAFeelingBack() {
        XCTAssertGreaterThan(ThemeReader.score("she was happy and smiled")[.joyful]!, ThemeReader.score("she was not happy and never smiled")[.joyful]!)
    }

    func testOrdinarySentencesAreNotHeadings() {
        let doc = StoryText.split("Part of me wanted to run\nLevel with me, she said\nThe boss walked in and sat down\n\nChapter 2\n\nIt rained all day and the sea was grey.", title: "x", medium: .book)
        XCTAssertEqual(doc.parts.last?.heading, "Chapter 2")
        XCTAssertFalse(doc.parts.contains { $0.heading.hasPrefix("Part of") || $0.heading.hasPrefix("Level with") })
    }

    func testTextWithNoHeadingsIsCutIntoParts() {
        let para = Array(repeating: "The wind moved over the quiet hills and the river ran slow.", count: 12).joined(separator: " ")
        let doc = StoryText.split(Array(repeating: para, count: 8).joined(separator: "\n\n"), title: "Hills")
        XCTAssert((2...12).contains(doc.parts.count))
        XCTAssertEqual(doc.parts.first?.heading, "Part 1")
    }

    func testReadsAFountainFile() throws {
        let url = Self.temp("fountain")
        try Self.script.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let doc = try StoryReader.read(url)
        XCTAssertEqual(doc.medium, .film)
        XCTAssertEqual(doc.parts.count, 4)
        XCTAssertEqual(doc.sourceKind, "Fountain screenplay")
    }

    func testReadsAnEpubInSpineOrderAndSkipsTheFrontMatter() throws {
        let url = Self.temp("epub")
        defer { try? FileManager.default.removeItem(at: url) }
        let calm = Array(repeating: "The garden was quiet and peaceful in the soft morning light.", count: 10).joined(separator: " ")
        let dark = Array(repeating: "A monster screamed in the dark crypt and blood ran with terror.", count: 10).joined(separator: " ")
        try Self.zip(url, [
            ("mimetype", "application/epub+zip"),
            ("META-INF/container.xml", #"<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles></container>"#),
            ("OEBPS/content.opf", #"<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>The Glass Forest</dc:title></metadata><manifest><item id="c" href="copy.xhtml"/><item id="one" href="text/one.xhtml"/><item id="two" href="text/two.xhtml"/></manifest><spine><itemref idref="c"/><itemref idref="two"/><itemref idref="one"/></spine></package>"#),
            ("OEBPS/copy.xhtml", "<html><body><h1>Copyright</h1><p>\(calm)</p></body></html>"),
            ("OEBPS/text/one.xhtml", "<html><body><h1>The Crypt</h1><p>\(dark)</p></body></html>"),
            ("OEBPS/text/two.xhtml", "<html><body><h2>Morning</h2><p>\(calm)</p><p>Mira&apos;s tea.</p></body></html>"),
        ])
        let doc = try StoryReader.read(url)
        XCTAssertEqual(doc.title, "The Glass Forest")
        XCTAssertEqual(doc.medium, .book)
        XCTAssertEqual(doc.parts.map(\.heading), ["Morning", "The Crypt"])
        XCTAssert(doc.parts[0].text.contains("Mira's tea"))
        let r = ThemeReader.read(doc)
        XCTAssertEqual(r.parts.map(\.mood), [.calm, .dark])
    }

    func testReadsAWordDocumentWithItsHeadings() throws {
        let url = Self.temp("docx")
        defer { try? FileManager.default.removeItem(at: url) }
        func para(_ text: String, _ style: String? = nil) -> String {
            "<w:p>\(style.map { "<w:pPr><w:pStyle w:val=\"\($0)\"/></w:pPr>" } ?? "")<w:r><w:t>\(text)</w:t></w:r></w:p>"
        }
        let body = para("Storm Riders", "Title") + para("Arrival", "Heading1") + para(Array(repeating: "They arrived in a gentle calm breeze.", count: 8).joined(separator: " "))
            + para("The Siege", "Heading1") + para(Array(repeating: "The army marched to the castle for the final battle of the kingdom.", count: 8).joined(separator: " "))
        try Self.zip(url, [("word/document.xml", "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>\(body)</w:body></w:document>")])
        let doc = try StoryReader.read(url)
        XCTAssertEqual(doc.title, "Storm Riders")
        XCTAssertEqual(doc.parts.map(\.heading), ["Arrival", "The Siege"])
    }

    func testReadsAnExcelLevelSheetAndKeepsItsMoodColumn() throws {
        let url = Self.temp("xlsx")
        defer { try? FileManager.default.removeItem(at: url) }
        let ns = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let strings = ["Level", "Description", "Mood", "Length", "Sunny Meadow", "Collect coins and jump over puddles", "playful", "Lava Boss", "The boss attacks with fire waves", "1:30"]
        func s(_ r: String, _ i: Int) -> String { "<c r=\"\(r)\" t=\"s\"><v>\(i)</v></c>" }
        try Self.zip(url, [
            ("xl/workbook.xml", "<workbook xmlns=\"\(ns)\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Notes\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Levels\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>"),
            ("xl/_rels/workbook.xml.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Target=\"worksheets/sheet2.xml\"/></Relationships>"),
            ("xl/sharedStrings.xml", "<sst xmlns=\"\(ns)\">" + strings.map { "<si><t>\($0)</t></si>" }.joined() + "</sst>"),
            ("xl/worksheets/sheet1.xml", "<worksheet xmlns=\"\(ns)\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>todo</t></is></c></row></sheetData></worksheet>"),
            ("xl/worksheets/sheet2.xml", "<worksheet xmlns=\"\(ns)\"><sheetData>"
                + "<row r=\"1\">\(s("A1", 0))\(s("B1", 1))\(s("C1", 2))\(s("D1", 3))</row>"
                + "<row r=\"2\">\(s("A2", 4))\(s("B2", 5))\(s("C2", 6))<c r=\"D2\"><v>75</v></c></row>"
                + "<row r=\"3\">\(s("A3", 7))\(s("B3", 8))\(s("D3", 9))</row></sheetData></worksheet>"),
        ])
        let doc = try StoryReader.read(url)
        XCTAssertEqual(doc.medium, .game)
        XCTAssertEqual(doc.parts.map(\.heading), ["Sunny Meadow", "Lava Boss"])
        XCTAssertEqual(doc.parts[0].hints["mood"], "playful")
        let r = ThemeReader.read(doc)
        XCTAssertEqual(r.parts[0].mood, .playful)
        XCTAssert(r.parts[0].given)
        XCTAssertGreaterThanOrEqual(r.parts[1].intensity, 0.9, "a boss level is intense")
        let plan = Spotter.plan(doc, r)
        XCTAssert((60...90).contains(plan.get("L1", .explore)!.seconds))   // 75 s asked, in whole bars, never under a minute
        XCTAssert((84...96).contains(plan.get("L2", .explore)!.seconds))
    }

    func testReadsACsvWithQuotes() {
        let rows = StoryText.parseDelimited("Scene,Description,Mood\n1,\"A quiet, slow dawn\",calm\n2,\"He said \"\"run\"\"\",tense\n", ",")
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[1][1], "A quiet, slow dawn")
        XCTAssertEqual(rows[2][1], "He said \"run\"")
        let doc = StoryText.fromTable(rows, title: "csv", sourceKind: "CSV")
        XCTAssertEqual(doc.parts.first?.heading, "Scene 1")
        XCTAssertEqual(doc.medium, .film)
    }

    func testReadsAJsonLevelFile() throws {
        let url = Self.temp("json")
        defer { try? FileManager.default.removeItem(at: url) }
        try """
            { "game": "Sky Lantern", "world": { "levels": [
              { "id": 1, "name": "Cloud Village", "description": "A peaceful village above the clouds. Explore and talk to the NPCs.", "tileset": "clouds.png" },
              { "id": 2, "name": "Storm Tower", "description": "Enemies attack in waves while the storm rages. Fight to the top.", "bpm": 150 },
              { "id": 3, "name": "The Warden", "description": "Final boss battle against the dark Warden.", "musicMood": "epic" }
            ] } }
            """.write(to: url, atomically: true, encoding: .utf8)
        let doc = try StoryReader.read(url)
        XCTAssertEqual(doc.title, "Sky Lantern")
        XCTAssertEqual(doc.medium, .game)
        XCTAssertEqual(doc.parts.map(\.heading), ["Cloud Village", "Storm Tower", "The Warden"])
        XCTAssertFalse(doc.parts[0].text.contains("clouds.png"))
        XCTAssertEqual(doc.parts[1].hints["bpm"], "150")
        XCTAssertEqual(doc.parts[2].hints["mood"], "epic")
        let plan = Spotter.plan(doc, ThemeReader.read(doc))
        XCTAssertEqual(plan.get("L2", .explore)?.composition.bpm, 150)
        XCTAssertEqual(plan.get("L3", .explore)?.mood, .epic)
    }

    /// A small PDF written by hand: one page, scene headings and lines.
    static func pdf(_ lines: [String]) -> Data {
        var content = "BT /F1 12 Tf 72 720 Td 14 TL\n"
        for l in lines { content += "(" + l.replacingOccurrences(of: "(", with: "\\(").replacingOccurrences(of: ")", with: "\\)") + ") Tj T*\n" }
        content += "ET"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>",
        ]
        var s = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (i, o) in objects.enumerated() { offsets.append(s.utf8.count); s += "\(i + 1) 0 obj\n\(o)\nendobj\n" }
        let xref = s.utf8.count
        s += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for o in offsets { s += String(format: "%010d 00000 n \n", o) }
        s += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF"
        return Data(s.utf8)
    }

    func testReadsAScriptFromAPdf() throws {
        let url = Self.temp("pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.pdf(["INT. CAVE - NIGHT", "", "Bilal creeps in the dark. A monster screams.", "", "EXT. BEACH - DAY", "", "Ayesha laughs and dances in the sun."]).write(to: url)
        let doc = try StoryReader.read(url)
        XCTAssertEqual(doc.medium, .film)
        XCTAssertEqual(doc.parts.map(\.heading), ["INT. CAVE - NIGHT", "EXT. BEACH - DAY"])
        XCTAssert(doc.parts[0].text.contains("monster"))
    }

    func testAnEmptyFileSaysSo() throws {
        let url = Self.temp("txt")
        defer { try? FileManager.default.removeItem(at: url) }
        try "  \n ".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try StoryReader.read(url)) { e in XCTAssert(e.localizedDescription.contains("couldn't find any words")) }
    }

    // MARK: - Themes

    func testAMotifIsTheSameForTheSameNameAndStaysInKey() {
        XCTAssertEqual(Leitmotif.forName("Ayesha"), Leitmotif.forName("Ayesha"))
        XCTAssertNotEqual(Leitmotif.forName("Ayesha").steps, Leitmotif.forName("Bilal").steps)
        for key in [MusicalKey(root: 2, minor: true), MusicalKey(root: 7, minor: false)] {
            let m = Leitmotif.forName("Hero")
            let scale = Set(Leitmotif.scale(key).map { ($0 + key.root) % 12 })
            let tonic = Leitmotif.tonic(m, key, low: 60, high: 79)
            XCTAssertEqual(tonic % 12, key.root)
            for n in Leitmotif.notes(m, key, tonic: tonic, startBeats: 0, velocity: 80) { XCTAssert(scale.contains(n.note % 12)) }
            XCTAssert((4...8).contains(m.beats.last! + m.lengths.last!))   // two bars
        }
    }

    func testACuePlaysItsThemeInsteadOfTheGuideTune() throws {
        var c = MoodSound.compose(.romantic, intensity: 0.4, palette: .cinematic, southAsian: false, key: MusicalKey(root: 5, minor: false), seconds: 90, form: "cue")
        let guide = c.notes()[.melody]!
        c.theme = CueTheme(lead: Leitmotif.forName("Zara"))
        let theme = c.notes()[.melody]!
        XCTAssertFalse(theme.isEmpty)
        XCTAssertNotEqual(guide.map(\.note), theme.map(\.note))
        let a = c.arrangement()
        for n in theme { XCTAssertGreaterThan(n.bar, a.sections[0].bars, "the opening is left to the band") }
        // It survives saving.
        let back = try JSONDecoder.iso.decode(Composition.self, from: c.json())
        XCTAssertEqual(back.theme, c.theme)
        XCTAssertEqual(back.notes()[.melody]!, theme)
    }

    // MARK: - Spotting

    func testAFilmGetsAMainTitleAScoreForEverySceneAndEndCredits() {
        let doc = StoryText.split(Self.script, title: "file")
        var o = ScoreOptions(); o.palette = .cinematic
        let plan = Spotter.plan(doc, ThemeReader.read(doc), o)
        XCTAssertEqual(plan.cues.first?.kind, .mainTitle)
        XCTAssertEqual(plan.cues.first?.number, "1M1")
        XCTAssertEqual(plan.cues.last?.kind, .endCredits)
        XCTAssertEqual(Set(plan.cues.map(\.number)).count, plan.cues.count)
        XCTAssertEqual(plan.themes.map(\.name), ["Main theme", "Ayesha", "Bilal"])
        let scenes = plan.cues.filter { $0.kind == .scene }
        XCTAssertEqual(scenes.count, 4)
        XCTAssertEqual(scenes[0].title, "Ayesha's Kitchen, morning")
        XCTAssertEqual(scenes[1].composition.genre, .rock)   // the chase
        XCTAssert(scenes[2].composition.isMuted(.drums), "the funeral has no drums")
        XCTAssert(scenes[2].composition.arrangement().key.minor)
        XCTAssertFalse(scenes[3].composition.arrangement().key.minor)
        for c in plan.cues {
            let a = c.arrangement
            for i in 1..<a.sections.count { XCTAssertEqual(a.sections[i - 1].endBar, a.sections[i].startBar) }
            XCTAssertFalse(c.composition.notes()[.melody]!.isEmpty)
            XCTAssertFalse(c.why.isEmpty)
            XCTAssertFalse(c.loop)
        }
    }

    func testASouthAsianStoryGetsSouthAsianStylesWhenBoothPicks() {
        let doc = StoryText.split(Self.script, title: "file")
        let plan = Spotter.plan(doc, ThemeReader.read(doc))
        XCTAssert(plan.southAsian)
        XCTAssertEqual(plan.cues.filter { $0.kind == .scene }.last?.composition.genre, .bhangra)
    }

    func testManyScenesAreGroupedIntoTheMostCuesAsked() {
        var sb = ""
        let filler = Array(repeating: "word", count: 300).joined(separator: " ")
        for i in 0..<40 { sb += "INT. ROOM \(i) - DAY\n\n\(i % 2 == 0 ? "They laugh and dance with joy." : "A fight. He punches and runs.") \(filler)\n\n" }
        let doc = StoryText.split(sb, title: "Long")
        XCTAssertEqual(doc.parts.count, 40)
        var o = ScoreOptions(); o.maxCues = 12
        let plan = Spotter.plan(doc, ThemeReader.read(doc), o)
        XCTAssertEqual(plan.cues.count, 12)
        XCTAssert(plan.cues[1].scene.contains(" to "))
    }

    func testGameLayersLineUpBarForBar() {
        let doc = StoryText.split("Level 1: Forest\n\nExplore the quiet forest and collect coins.\n\nLevel 2: Fortress\n\nEnemies attack. Fight the guards and escape the fire!", title: "Quest")
        XCTAssertEqual(doc.medium, .game)
        let plan = Spotter.plan(doc, ThemeReader.read(doc))
        XCTAssertEqual(plan.cues.first?.number, "MENU")
        XCTAssert(plan.cues.contains { $0.kind == .victory })
        XCTAssert(plan.cues.contains { $0.kind == .defeat })
        for n in ["L1", "L2"] {
            let e = plan.get(n, .explore)!.composition.arrangement()
            let i = plan.get(n, .intense)!.composition.arrangement()
            XCTAssertEqual(e.totalBars, i.totalBars)
            XCTAssertEqual(e.bpm, i.bpm)
            XCTAssertEqual(e.key, i.key)
            XCTAssertEqual(e.chordPerBar, i.chordPerBar)
            XCTAssertFalse(e.sections.contains { $0.kind == .intro || $0.kind == .outro })
        }
        for c in plan.cues where c.kind.isSting {
            XCTAssertLessThan(c.seconds, 10, "\(c.title) is \(c.seconds) s; stings are a few seconds")
            XCTAssertFalse(c.composition.notes()[.melody]!.isEmpty)
        }
    }

    func testThePlanIsTheSameEveryTime() throws {
        let doc = StoryText.split(Self.script, title: "file")
        func plan() throws -> Data {
            var p = Spotter.plan(doc, ThemeReader.read(doc))
            p.id = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
            p.created = Date(timeIntervalSince1970: 0)
            for i in p.cues.indices {
                p.cues[i].composition.id = p.id
                p.cues[i].composition.created = p.created
                p.cues[i].composition.changed = p.created
            }
            return try p.json()
        }
        XCTAssertEqual(try plan(), try plan())
    }

    func testLengthsFromASheetAreRead() {
        XCTAssertEqual(Spotter.parseSeconds("1:30"), 90)
        XCTAssertEqual(Spotter.parseSeconds("2 min"), 120)
        XCTAssertEqual(Spotter.parseSeconds("45s"), 45)
        XCTAssertEqual(Spotter.parseSeconds("75"), 75)
        XCTAssertNil(Spotter.parseSeconds("long"))
    }

    func testChangingALevelsMoodKeepsItsLayersInStep() {
        let doc = StoryText.split("Level 1: Forest\n\nExplore the quiet forest and collect coins.", title: "Quest", medium: .game)
        var plan = Spotter.plan(doc, ThemeReader.read(doc))
        let i = plan.cues.firstIndex { $0.number == "L1" && $0.layer == .explore }!
        let seconds = plan.cues[i].composition.targetSeconds
        Spotter.recompose(&plan, cueAt: i, mood: .dark)
        let explore = plan.cues[i]
        XCTAssertEqual(explore.mood, .dark)
        XCTAssertEqual(explore.composition.targetSeconds, seconds)
        XCTAssertNotNil(explore.composition.theme)
        let e = explore.composition.arrangement()
        let n = plan.get("L1", .intense)!.composition.arrangement()
        XCTAssertEqual(e.totalBars, n.totalBars)
        XCTAssertEqual(e.bpm, n.bpm)
        XCTAssertEqual(e.chordPerBar, n.chordPerBar)
        XCTAssert(e.key.minor)
    }

    // MARK: - Audio helpers

    func testAWrappedLoopKeepsEverySample() {
        let x = (0..<1000).map { Float(sin(Double($0) * 0.05)) }
        let b = AudioBuffer(sampleRate: 48000, channels: [x, x])
        let w = SoundtrackKit.wrap(b, 600)
        XCTAssertEqual(w.length, 600)
        XCTAssertEqual(Double(w.channels[0].reduce(0, +)), Double(x.reduce(0, +)), accuracy: 1e-2)
        XCTAssertEqual(w.channels[0][10], x[10] + x[610], accuracy: 1e-5)
    }

    func testLoopFilesCarryTheirLoopPoints() throws {
        let url = Self.temp("wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let x = [Float](repeating: 0.1, count: 4800)
        try SoundtrackKit.writeLoop(url, AudioBuffer(sampleRate: 48000, channels: [x, x]), loopEnd: 4800)
        XCTAssertEqual(SoundtrackKit.loopEnd(url), 4800)
        XCTAssertEqual(try WAVFile.read(url).length, 4800)
    }
}

/// Rendering and the kit play the band, so they run in the release build, where that takes seconds.
final class ScoreKitTests: XCTestCase {
    func testARenderedLoopIsExactlyItsBars() throws {
        let doc = StoryText.split("Level 1: Cave\n\nSneak past the guards in the dark cave.", title: "Loop", medium: .game)
        var o = ScoreOptions(); o.length = .short
        let plan = Spotter.plan(doc, ThemeReader.read(doc), o)
        let cue = plan.get("L1", .explore)!
        let r = try SoundtrackKit.render(cue, rate: 48000)
        let a = cue.arrangement
        XCTAssertEqual(r.mix.length, Int((Double(a.totalBars) * a.barSeconds * 48000).rounded()))
        XCTAssertEqual(r.mix.length, r.loopSamples)
        // No click where it goes round: the jump from the last sample to the first is no bigger than the usual step.
        let x = r.mix.channels[0]
        let steps = (1..<x.count).map { abs(x[$0] - x[$0 - 1]) }.sorted()
        let typical = steps[Int(Double(x.count) * 0.999)]
        XCTAssertLessThanOrEqual(abs(x[0] - x[x.count - 1]), typical + 1e-3)
    }

    func testTheKitHasEverythingAProductionNeeds() throws {
        let doc = StoryText.split("Level 1: Meadow\n\nA calm meadow with butterflies.", title: "Tiny Quest", medium: .game)
        var o = ScoreOptions(); o.length = .short
        let plan = Spotter.plan(doc, ThemeReader.read(doc), o)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("booth-kit-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        final class Steps: @unchecked Sendable { var all: [String] = [] }
        let steps = Steps()
        let zip = try SoundtrackKit.write(plan, to: folder, progress: { s, _ in steps.all.append(s) })
        XCTAssertEqual(steps.all.last, "Done")
        let size = (try zip.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let guess = SoundtrackKit.estimateBytes(plan, stems: true)
        XCTAssert(Double(size) > Double(guess) * 0.6 && Double(size) < Double(guess) * 1.4, "\(size) vs \(guess)")
        let z = try ZipReader(zip)
        let names = z.entries.map(\.name)
        let root = "Tiny Quest soundtrack kit/"
        for n in ["Read me first.txt", "Cue sheet.csv", "Score.json", "Themes/Themes.mid"] { XCTAssert(names.contains(root + n), n) }
        XCTAssertEqual(names.filter { $0.hasPrefix(root + "Loops/") && $0.hasSuffix(".wav") }.count, plan.cues.count)
        XCTAssert(names.contains { $0.contains("Stems and MIDI/L1 Meadow (Intense)/MIDI/All parts.mid") })
        XCTAssert(names.contains { $0.contains("Stems and MIDI/L1 Meadow (Explore)/Stems/") && $0.hasSuffix("Theme.wav") })
        let sheet = try z.text(root + "Cue sheet.csv").trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        XCTAssertEqual(sheet.count, plan.cues.count + 1)
        XCTAssert(sheet[0].replacingOccurrences(of: "\u{FEFF}", with: "").hasPrefix("Order,ScoreCue,Title"))
        let back = try JSONDecoder.iso.decode(Soundtrack.self, from: try z.read(root + "Score.json")!)
        XCTAssertEqual(back.cues.count, plan.cues.count)
        // A loop at 48 kHz, with its loop points.
        let loop = z.entries.first { $0.name.hasPrefix(root + "Loops/") && $0.name.contains("Explore") }!
        let tmp = folder.appendingPathComponent("loop.wav")
        try z.read(loop).write(to: tmp)
        let wav = try WAVFile.read(tmp)
        XCTAssertEqual(wav.sampleRate, 48000)
        XCTAssertEqual(SoundtrackKit.loopEnd(tmp), wav.length)
    }

    func testAKitWithoutStemsKeepsTheMidi() throws {
        let doc = StoryText.split("INT. ROOM - DAY\n\nThey laugh and smile.\n\nEXT. ROAD - NIGHT\n\nA quiet walk home.", title: "Small", medium: .film)
        var o = ScoreOptions(); o.length = .short
        let plan = Spotter.plan(doc, ThemeReader.read(doc), o)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("booth-kit-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let names = try ZipReader(try SoundtrackKit.write(plan, to: folder, stems: false)).entries.map(\.name)
        XCTAssertFalse(names.contains { $0.contains("/Stems/") })
        XCTAssertEqual(names.filter { $0.hasSuffix("/MIDI/All parts.mid") }.count, plan.cues.count)
        XCTAssertEqual(names.filter { $0.contains("/Score/") && $0.hasSuffix(".wav") }.count, plan.cues.count)
        XCTAssert(names.contains { $0.hasSuffix("/Score/01 1M1 Main Title.wav") })
    }
}

extension JSONDecoder {
    static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
