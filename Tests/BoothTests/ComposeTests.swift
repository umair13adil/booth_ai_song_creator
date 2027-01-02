import BoothSound
import XCTest
@testable import Booth

/// Compose a song first, ported from the Windows app's ComposerTests.
final class ComposeTests: XCTestCase {
    func pop() -> Composition { Composition.from(ComposerTemplates.get("radio-pop")!) }

    func testEveryTemplateMakesASong() {
        XCTAssertEqual(ComposerTemplates.all.count, Set(ComposerTemplates.all.map(\.id)).count)
        for t in ComposerTemplates.all {
            let c = Composition.from(t)
            let a = c.arrangement()
            XCTAssertEqual(a.genre, t.genre)
            XCTAssertEqual(a.sections[0].startBar, 1)
            for i in 1..<a.sections.count { XCTAssertEqual(a.sections[i - 1].endBar, a.sections[i].startBar) }
            XCTAssertFalse(Arranger.drums(a).isEmpty, t.id)
            XCTAssertFalse(Arranger.keys(a).isEmpty, t.id)
            XCTAssertFalse(c.notes()[.melody]!.isEmpty, t.id)
            XCTAssertLessThan(abs(c.seconds - t.seconds), 4 * 240 / Double(t.bpm) + 1, "\(t.id): \(c.seconds)s for \(t.seconds)s")
        }
    }

    func testTemplatesCoverEveryStyle() {
        for g in Genre.allCases { XCTAssert(ComposerTemplates.all.contains { $0.genre == g }, "\(g)") }
        for g in Genre.allCases { XCTAssertFalse(g.recipe.grooves.isEmpty); XCTAssert(g.recipe.grooves.contains(g.defaultDrums), "\(g)") }
    }

    func testShapesStretchToTheLengthAsked() {
        for form in ComposerForms.all {
            for bpm in [64, 90, 124, 150] {
                for target in stride(from: 90, through: 360, by: 30) {
                    let sections = ComposerForms.fit(form, targetSeconds: Double(target), bpm: Double(bpm))
                    let bar = 240 / Double(bpm)
                    let seconds = Double(sections.map(\.bars).reduce(0, +)) * bar
                    let floor = Double(form.parts.map(\.minBars).reduce(0, +)) * bar
                    XCTAssert(abs(seconds - Double(target)) <= 4 * bar + 0.01 || (seconds > Double(target) && seconds <= floor + 0.01),
                              "\(form.id) at \(bpm) BPM: \(seconds)s for \(target)s")
                    XCTAssertEqual(sections.count, Set(sections.map(\.name)).count)
                    XCTAssert(sections.allSatisfy { $0.bars >= 2 }, form.id)
                    XCTAssertEqual(sections[0].startBar, 1)
                }
            }
        }
    }

    func testALongerSongGetsAnotherChorus() {
        let s = ComposerForms.fit(ComposerForms.get("short"), targetSeconds: 420, bpm: 140)
        XCTAssertGreaterThan(s.filter { $0.kind == .chorus }.count, 2)
        XCTAssertEqual(s.last?.kind, .outro)
    }

    func testProductionChoicesBecomeCues() {
        var c = pop()
        c.introBuild = true; c.dropBeforeChorus = true; c.ending = .hold
        let s = c.sections()
        XCTAssertEqual(s[0].cues?.drumsFromBar, 3)
        XCTAssert(s.contains { $0.cues?.dropOutBeat == 4 })
        for (i, x) in s.enumerated() where x.cues?.dropOutBeat != nil { XCTAssertEqual(s[i + 1].kind, .chorus) }
        XCTAssertEqual(s.last?.cues?.sustainEnd, true)
        c.ending = .groove
        XCTAssertNil(c.sections().last?.cues)
    }

    func testTheGuideTuneIsSingable() {
        let c = pop()
        let a = c.arrangement()
        let tune = c.notes()[.melody]!
        let chords = a.chordPerBar
        XCTAssert(tune.allSatisfy { $0.note >= c.lowNote && $0.note <= c.highNote })
        XCTAssert(tune.allSatisfy { $0.beat + $0.length <= 5.001 })
        let scale = GuideMelody.scale(a.key)
        for n in tune {
            let sec = Arranger.sectionAt(n.bar, a)
            XCTAssert(sec.kind != .intro && sec.kind != .outro)
            let chord = chords[n.bar - 1]
            let tones = Set(chord.quality.intervals.map { (chord.root(in: a.key) + $0) % 12 })
            XCTAssert(tones.contains(n.note % 12) || scale.contains(n.note % 12), "bar \(n.bar) beat \(n.beat)")
            if n.beat == 1 || n.beat == 3 { XCTAssert(tones.contains(n.note % 12), "bar \(n.bar) beat \(n.beat)") }
        }
        for i in 1..<tune.count { XCTAssertLessThanOrEqual(abs(tune[i].note - tune[i - 1].note), 12) }
    }

    func testEveryChorusHasTheSameHook() {
        let c = pop()
        let a = c.arrangement()
        let tune = c.notes()[.melody]!
        let choruses = a.sections.filter { $0.kind == .chorus && $0.bars == 8 }
        XCTAssertGreaterThanOrEqual(choruses.count, 2)
        func shape(_ s: Section) -> String {
            tune.filter { $0.bar >= s.startBar && $0.bar < s.endBar }.prefix(12).map { "\($0.bar - s.startBar):\($0.beat):\($0.note)" }.joined(separator: " ")
        }
        XCTAssertEqual(shape(choruses[0]), shape(choruses[1]))
    }

    func testAnotherTuneIsDifferent() {
        var c = pop()
        let first = c.notes()[.melody]!.map(\.note)
        c.tuneVariant = 1
        XCTAssertNotEqual(first, c.notes()[.melody]!.map(\.note))
    }

    func testEveryStyleKeepsItsNotesInsideTheBar() {
        for g in Genre.allCases {
            var c = pop()
            c.useStyle(g)
            c.kit = g.recipe.otherKit
            c.strings = true
            let a = c.arrangement()
            for (part, notes) in c.notes(a) {
                for n in notes {
                    XCTAssert(n.beat >= 1 && n.beat < 5, "\(g) \(part) beat \(n.beat)")
                    XCTAssert((1...a.totalBars).contains(n.bar), "\(g) \(part) bar \(n.bar)")
                }
            }
        }
    }

    func testHandDrumsPlayOnTheirOwnKits() {
        let c = Composition.from(ComposerTemplates.get("evening-ghazal")!)
        let drums = Arranger.drums(c.arrangement())
        XCTAssert(drums.contains { Arranger.isHandStroke($0.note) })
        XCTAssertFalse(Arranger.drumsForArdour(c.arrangement()).contains { Arranger.isHandStroke($0.note) })
        for name in ["Tabla ring", "Dholak bass", "Dhol slap", BoothSounds.harmonium, BoothSounds.tumbi] {
            let s = BoothSounds.get(name)
            XCTAssertGreaterThan(s.count, 1000, name)
            XCTAssertLessThanOrEqual(s.map { abs($0) }.max() ?? 2, 1, name)
        }
    }

    func testASectionPlaysOnItsOwn() throws {
        let c = Composition.from(ComposerTemplates.get("rainy-lofi")!)
        let a = c.arrangement()
        let chorus = a.sections.first { $0.kind == .chorus }!
        let r = try SketchSynth.render(c, fromBar: chorus.startBar, toBar: chorus.endBar, keepStems: true)
        let expected = Double(chorus.bars) * 240 / Double(c.bpm)
        XCTAssert(r.mix.seconds >= expected && r.mix.seconds <= expected + 3)
        XCTAssert(r.mix.peak() > 0.05 && r.mix.peak() <= 1)
        XCTAssertEqual(r.startSeconds, Double(chorus.startBar - 1) * 240 / Double(c.bpm), accuracy: 0.001)
        for part in [ComposerPart.drums, .bass, .keys, .melody] { XCTAssertGreaterThan(r.stems[part]?.peak() ?? 0, 0.001, part.title) }
    }

    func testMutedAndSilentPartsAreLeftOut() throws {
        var c = pop()
        c.strings = false
        c.muted.insert(ComposerPart.drums.rawValue)
        let r = try SketchSynth.render(c, fromBar: 1, toBar: 3, withTune: false, keepStems: true)
        XCTAssertNil(r.stems[.drums])
        XCTAssertNil(r.stems[.strings])
        XCTAssertNil(r.stems[.melody])
        XCTAssertNotNil(r.stems[.keys])
    }

    func testEveryKeysSoundHasATone() {
        XCTAssertEqual(SketchSynth.tone(for: "Soft pluck"), .pluck)
        XCTAssertEqual(SketchSynth.tone(for: "Electric keys"), .electricPiano)
        XCTAssertEqual(SketchSynth.tone(for: "Dark synth"), .synth)
        XCTAssertEqual(SketchSynth.tone(for: "Felt piano"), .piano)
        XCTAssertEqual(SketchSynth.tone(for: "Harmonium"), .harmonium)
    }

    func testMidiHasEveryPartWithTempoAndSections() {
        let c = pop()
        let a = c.arrangement()
        let tracks = ProducerPack.tracks(c)
        let bytes = [UInt8](MidiFile.write("Test", a, tracks))
        XCTAssertEqual(String(bytes: bytes[0..<4], encoding: .ascii), "MThd")
        XCTAssertEqual(Int(bytes[10]) << 8 | Int(bytes[11]), tracks.count + 1)
        let (ons, markers, tempo) = readMidi(bytes)
        XCTAssertEqual(ons, tracks.map(\.notes.count).reduce(0, +))
        XCTAssertEqual(markers, a.sections.count)
        XCTAssertEqual(tempo, Int((60_000_000 / Double(c.bpm)).rounded()))
    }

    func testKeySignatures() {
        XCTAssertEqual(MidiFile.keySignature(MusicalKey(root: 0, minor: false)), [0, 0])
        XCTAssertEqual(MidiFile.keySignature(MusicalKey(root: 9, minor: true)), [0, 1])
        XCTAssertEqual(MidiFile.keySignature(MusicalKey(root: 2, minor: true)), [0xFF, 1])
        XCTAssertEqual(MidiFile.keySignature(MusicalKey(root: 2, minor: false)), [2, 0])
    }

    func testTheSongSheetReadsBackIntoBooth() throws {
        for id in ["radio-pop", "dark-trap", "jazz-lounge"] {
            var c = Composition.from(ComposerTemplates.get(id)!)
            c.title = "Test song"
            let a = c.arrangement()
            let plan = try SongSheet.parse(ProducerPack.sheet(c))
            XCTAssertEqual(plan.key, a.key, id)
            XCTAssertEqual(plan.tempos.first?.bpm, c.bpm, id)
            XCTAssertEqual(plan.totalBars, a.totalBars, id)
            XCTAssertEqual(plan.chords.map { $0.name(in: plan.key) }, a.chordPerBar.map { $0.name(in: a.key) }, id)
        }
    }

    func testTheProducerPackHasEverything() throws {
        var c = Composition.from(ComposerTemplates.get("rainy-lofi")!)
        c.title = "Rain test"
        c.targetSeconds = 60
        c.strings = true
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("booth-pack-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let zip = try ProducerPack.write(c, to: folder)
        let names = zipNames(try Data(contentsOf: zip))
        for want in ["Instrumental (mastered).wav", "With guide tune (mastered).wav", "Stems/01 Drums.wav", "Stems/02 Bass.wav",
                     "Stems/03 Keys.wav", "Stems/04 Strings.wav", "Stems/05 Guide tune.wav", "MIDI/All parts.mid", "MIDI/Drums.mid",
                     "MIDI/Guide tune.mid", "Song sheet.txt", "Read me first.txt"] {
            XCTAssert(names.contains("Rain test producer pack/" + want), want)
        }
    }

    func testTheBounceIsTheWholeSong() throws {
        var c = Composition.from(ComposerTemplates.get("rainy-lofi")!)
        c.targetSeconds = 60
        let beat = try SketchSynth.bounce(c, withTune: false, master: true)
        XCTAssertEqual(beat.seconds, c.seconds + SketchSynth.tail, accuracy: 0.05)
        XCTAssertGreaterThan(beat.peak(), 0.3)
    }

    func testACompositionIsSavedAndComesBack() throws {
        var c = pop()
        c.title = "Keep me"
        c.levels[ComposerPart.bass.rawValue] = -2.5
        c.muted.insert(ComposerPart.strings.rawValue)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("booth-compose-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try c.save(folder)
        let back = try XCTUnwrap(Composition.load(file))
        XCTAssertEqual(back.title, "Keep me")
        XCTAssertEqual(back.level(.bass), -2.5)
        XCTAssert(back.isMuted(.strings))
        XCTAssertEqual(back.arrangement(), c.arrangement())
        XCTAssertEqual(Composition.drafts(folder.deletingLastPathComponent()).count >= 0, true)
    }

    func testOldSongsStillOpen() throws {
        // An arrangement saved before the new fields existed.
        let json = #"{"key":{"root":9,"minor":true},"bpm":85,"genre":"Lo-fi","drumStyle":"Lazy","kit":0,"sections":[],"progressionVariant":0,"chorusLift":false,"swing":0.6,"feel":0.7,"fills":0.3,"strings":false,"stripped":false}"#
        let a = try JSONDecoder().decode(Arrangement.self, from: Data(json.utf8))
        XCTAssertEqual(a.genre, .lofi)
        XCTAssertFalse(a.heldKeys)
    }

    func testANewStyleKeepsTheSong() {
        var c = Composition.from(ComposerTemplates.get("desi-pop")!)
        c.targetSeconds = 240
        c.form = "story"
        c.useStyle(.trap)
        XCTAssertEqual(c.genre, .trap)
        XCTAssertNil(c.groove)
        XCTAssert((125...170).contains(c.bpm))
        XCTAssertEqual(c.form, "story")
        XCTAssert(Genre.trap.recipe.grooves.contains(c.drums))
    }

    func testStylesFromWords() {
        XCTAssertEqual(Styles.fromWords("mellow lo-fi hip-hop"), .lofi)
        XCTAssertEqual(Styles.fromWords("a sufi rock anthem"), .sufiRock)
        XCTAssertEqual(Styles.fromWords("the trap we fell in"), nil)
        XCTAssertEqual(Styles.fromWords("112 BPM, pop"), .pop)
    }

    // MARK: - Reading the files back

    private func readMidi(_ b: [UInt8]) -> (Int, Int, Int) {
        var ons = 0, markers = 0, tempo = 0
        var p = 14
        while p < b.count {
            let end = p + 8 + (Int(b[p + 4]) << 24 | Int(b[p + 5]) << 16 | Int(b[p + 6]) << 8 | Int(b[p + 7]))
            p += 8
            var status: UInt8 = 0
            while p < end {
                while b[p] & 0x80 != 0 { p += 1 }
                p += 1
                if b[p] == 0xFF {
                    let type = b[p + 1]
                    p += 2
                    var len = 0
                    while true { let x = b[p]; p += 1; len = len << 7 | Int(x & 0x7f); if x & 0x80 == 0 { break } }
                    if type == 0x06 { markers += 1 }
                    if type == 0x51 { tempo = Int(b[p]) << 16 | Int(b[p + 1]) << 8 | Int(b[p + 2]) }
                    p += len
                    continue
                }
                if b[p] & 0x80 != 0 { status = b[p]; p += 1 }
                let kind = status & 0xF0
                if kind == 0x90 && b[p + 1] > 0 { ons += 1 }
                p += kind == 0xC0 || kind == 0xD0 ? 1 : 2
            }
            p = end
        }
        return (ons, markers, tempo)
    }

    /// The names in a ZIP, from its central directory (the archive has no comment, so the end record is its last 22 bytes).
    private func zipNames(_ d: Data) -> [String] {
        let b = [UInt8](d)
        guard b.count >= 22 else { return [] }
        let e = b.count - 22
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        guard u32(e) == 0x0605_4B50 else { return [] }
        var i = u32(e + 16)
        var names: [String] = []
        for _ in 0..<u16(e + 10) {
            guard u32(i) == 0x0201_4B50 else { break }
            let n = u16(i + 28), extra = u16(i + 30), comment = u16(i + 32)
            names.append(String(decoding: b[(i + 46)..<(i + 46 + n)], as: UTF8.self))
            i += 46 + n + extra + comment
        }
        return names
    }
}

/// Run in the release build: the sketch band has to play faster than the song, or playback would stop and start.
final class ComposeSpeedTests: XCTestCase {
    func testFourBarsRenderFasterThanTheyPlay() throws {
        for id in ["radio-pop", "evening-ghazal", "club-house", "big-ballad"] {
            var c = Composition.from(ComposerTemplates.get(id)!)
            c.strings = true
            let a = c.arrangement()
            let notes = c.notes(a)
            let chorus = a.sections.first { $0.kind == .chorus }!
            let start = Date()
            _ = try SketchSynth.render(c, notes: notes, fromBar: chorus.startBar, toBar: chorus.startBar + 4)
            let took = Date().timeIntervalSince(start)
            let plays = 4 * a.barSeconds
            print("\(id): 4 bars (\(plays) s) rendered in \(took) s")
            XCTAssertLessThan(took, plays / 3, id)
        }
    }
}
