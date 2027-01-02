import Foundation

enum CueLength: String, Codable, CaseIterable, Identifiable {
    case short = "Short", standard = "Standard", long = "Long"
    var id: String { rawValue }
    var title: String { self == .short ? "Shorter cues" : self == .long ? "Longer cues" : "Standard" }
}

/// What the person chose before Booth writes the score.
struct ScoreOptions {
    /// Overrides what Booth guessed the writing is.
    var medium: StoryMedium?
    var palette: ScorePalette = .auto
    var length: CueLength = .standard
    /// The most cues (scenes are grouped when there are more). Games count each level once, whatever its layers.
    var maxCues = 24
    /// Explore and intense layers for every game level.
    var layers = true
    var title = ""
}

/// Spotting: deciding where music goes and what it does, the way a composer and director go through a film scene by
/// scene. Booth groups the parts into cues, gives the story a key and a theme, gives each main character a theme of
/// their own, and builds a composition for every cue. A port of Spotter.cs: pure functions, tested.
enum Spotter {
    static func plan(_ doc: StoryDocument, _ reading: StoryReading, _ o: ScoreOptions = ScoreOptions()) -> Soundtrack {
        let medium = o.medium ?? doc.medium
        let given = o.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = given.isEmpty ? doc.title : given
        let palette: ScorePalette = o.palette == .auto && reading.southAsian ? .southAsian : o.palette
        let main = reading.main
        // The home key: D minor for a minor story, D major for a bright one. Strings, horns and most voices sit well in D.
        let home = MusicalKey(root: 2, minor: main.isMinor)
        let slow = [.calm, .sad, .romantic].contains(main)
        var main0 = Leitmotif.forName(title.isEmpty ? "theme" : title, slow: slow)
        main0.name = "Main theme"
        var themes = [main0]
        for name in reading.characters.prefix(3) { themes.append(Leitmotif.forName(name)) }

        var s = Soundtrack(title: title, medium: medium, palette: o.palette, source: doc.sourceName, sourceKind: doc.sourceKind, main: main,
                           homeKey: home, southAsian: reading.southAsian, themes: themes)
        let scale = o.length == .short ? 0.7 : o.length == .long ? 1.4 : 1.0
        let groups = group(doc, reading, medium, max: max(1, o.maxCues - (medium == .game ? 1 : 2)))
        if medium == .game { planGame(&s, doc, reading, groups, palette, scale, layers: o.layers) }
        else { planLinear(&s, doc, reading, groups, palette, scale) }
        return s
    }

    typealias Group = (from: Int, to: Int)

    // MARK: - Grouping parts into cues

    /// Parts that become one cue, as index ranges. Neighbouring parts with the same feeling are joined first, then
    /// the shortest pairs, until there are no more than `max`. In a script, very short scenes in a row with the same
    /// feeling always share a cue: a composer scores the sequence, not each cut.
    static func group(_ doc: StoryDocument, _ reading: StoryReading, _ medium: StoryMedium, max: Int) -> [Group] {
        var groups: [Group] = doc.parts.indices.map { ($0, $0) }
        let words = doc.parts.map(\.words)
        func count(_ g: Group) -> Int { (g.from...g.to).reduce(0) { $0 + words[$1] } }
        func same(_ a: Group, _ b: Group) -> Bool { reading.parts[a.from].mood == reading.parts[b.from].mood }

        if medium == .film {
            var i = 0
            while i + 1 < groups.count {
                if same(groups[i], groups[i + 1]) && count(groups[i]) + count(groups[i + 1]) < 600 && !reading.parts[groups[i + 1].from].given {
                    groups[i] = (groups[i].from, groups[i + 1].to); groups.remove(at: i + 1)
                } else { i += 1 }
            }
        }
        while groups.count > max {
            var best = -1
            var bestCost = Int.max
            for i in 0..<(groups.count - 1) {
                let cost = count(groups[i]) + count(groups[i + 1]) + (same(groups[i], groups[i + 1]) ? 0 : 1_000_000)
                if cost < bestCost { bestCost = cost; best = i }
            }
            groups[best] = (groups[best].from, groups[best + 1].to)
            groups.remove(at: best + 1)
        }
        return groups
    }

    struct Feel {
        var mood: Mood
        var second: Mood?
        var intensity: Double
        var setting: Setting
        var cast: [String]
        var evidence: [String]
        var given: Bool
    }

    /// The feeling of a group: the mood of its longest part, the highest intensity, the setting most of it has.
    static func feel(_ r: StoryReading, _ g: Group) -> Feel {
        let parts = Array(r.parts[g.from...g.to])
        let lead = parts.enumerated().max { a, b in
            (a.element.given ? 1 : 0, a.element.words, -a.offset) < (b.element.given ? 1 : 0, b.element.words, -b.offset)
        }!.element
        let second = parts.first { $0.mood != lead.mood }?.mood ?? lead.second
        var castCount: [String: (Int, Int)] = [:]
        var order = 0
        for p in parts { for c in p.characters { castCount[c, default: (0, order)].0 += 1; order += 1 } }
        let cast = castCount.sorted { ($0.value.0, -$0.value.1) > ($1.value.0, -$1.value.1) }.map(\.key)
        var settings: [Setting: (Int, Int)] = [:]
        for (i, p) in parts.enumerated() where p.setting != .nowhere { settings[p.setting, default: (0, i)].0 += 1 }
        let setting = settings.max { ($0.value.0, -$0.value.1) < ($1.value.0, -$1.value.1) }?.key ?? Setting.nowhere
        return Feel(mood: lead.mood, second: second, intensity: parts.map(\.intensity).max() ?? 0.5, setting: setting, cast: cast,
                    evidence: lead.evidence, given: lead.given)
    }

    // MARK: - Key, length and the theme of a cue

    /// The key a cue plays in: the home key, its relative major or minor for the other colour, and a step up for the
    /// big moments near the end, so the climax lifts.
    static func keyFor(_ home: MusicalKey, _ mood: Mood, _ intensity: Double, _ position: Double) -> MusicalKey {
        let minor = mood.isMinor
        var key = minor == home.minor ? home : minor ? MusicalKey(root: (home.root + 9) % 12, minor: true) : MusicalKey(root: (home.root + 3) % 12, minor: false)
        if position >= 0.7 && intensity >= 0.85 { key = MusicalKey(root: (key.root + 2) % 12, minor: key.minor) }
        return key
    }

    /// Seconds from a sheet's length column: "90", "1:30", "2 min", "45s".
    static func parseSeconds(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let m = Rx.first(#"^(\d+):(\d{1,2})$"#, t) { return Double(Int(m[1])! * 60 + Int(m[2])!) }
        if let m = Rx.first(#"^(\d+(?:\.\d+)?)\s*(m|min|mins|minutes?)$"#, t) { return Double(m[1])! * 60 }
        if let m = Rx.first(#"^(\d+(?:\.\d+)?)\s*(s|sec|secs|seconds?)?$"#, t) { return Double(m[1]) }
        return nil
    }

    static func hint(_ doc: StoryDocument, _ g: Group, _ key: String) -> String? {
        (g.from...g.to).compactMap { doc.parts[$0].hints[key] }.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// A style the sheet asked for by name ("rock", "lo-fi", "qawwali").
    static func styleHint(_ text: String?) -> Genre? {
        guard let text else { return nil }
        func plain(_ x: String) -> String { Rx.replace("[^a-z&]", x.lowercased(), "") }
        let t = plain(text)
        return Genre.allCases.first { plain($0.title) == t || plain(String(describing: $0)) == t }
    }

    /// Applies what the sheet said outright: a tempo and a style.
    static func follow(_ c: inout Composition, _ doc: StoryDocument, _ g: Group, _ why: inout [String]) {
        if let style = styleHint(hint(doc, g, "style")) {
            c.useStyle(style)
            why.append("\(style.title), as the sheet asks.")
        }
        if let raw = hint(doc, g, "bpm"), let d = Rx.first(#"\d+"#, raw), let bpm = Int(d[0]), (50...180).contains(bpm) {
            c.bpm = bpm
            why.append("\(bpm) BPM, as the sheet asks.")
        }
    }

    static func themeFor(_ s: Soundtrack, _ cast: [String], underscore: Bool, loop: Bool) -> (theme: CueTheme, name: String) {
        let mainTheme = s.themes[0]
        let character = cast.lazy.compactMap { c in s.themes.first { $0.name == c } }.first
        return (CueTheme(lead: character ?? mainTheme, answer: character == nil ? nil : mainTheme, waitForIntro: !loop, sparse: underscore),
                character.map { "\($0.name)'s theme" } ?? mainTheme.name)
    }

    static func facts(_ c: Composition) -> String {
        "\(c.genre.title) at \(c.bpm) BPM in \(c.key.longName)\(c.isMuted(.drums) ? ", no drums" : "")."
    }

    static func why(_ f: Feel, _ c: Composition) -> String {
        let feel = f.given ? "\(f.mood.title), as the sheet says"
            : "Reads as \(f.mood.title.lowercased())\(f.second.map { " with some \($0.title.lowercased())" } ?? "")"
              + (f.evidence.isEmpty ? "" : " (\(f.evidence.prefix(4).joined(separator: ", ")))")
        let how = f.intensity >= 0.75 ? "high intensity" : f.intensity >= 0.45 ? "medium intensity" : "low intensity"
        let place = f.setting == .nowhere ? "" : ", set \(settingWords(f.setting))"
        return "\(feel)\(place); \(how). \(facts(c))"
    }

    static func settingWords(_ s: Setting) -> String {
        switch s {
        case .night: return "at night"
        case .city: return "in a city"
        case .nature: return "outdoors"
        case .sea: return "by the sea"
        case .desert: return "in a desert"
        case .snow: return "in snow"
        case .space: return "in space"
        case .castle: return "in a castle or palace"
        case .village: return "in a village"
        case .underground: return "underground"
        case .rain: return "in the rain"
        case .nowhere: return ""
        }
    }

    /// The setting nudges the sound: nights and underground places darker and sparser, open places wider.
    static func colour(_ c: inout Composition, _ setting: Setting) {
        switch setting {
        case .night, .underground:
            c.levels[ComposerPart.drums.rawValue] = c.level(.drums) - 2
            if !c.strings { c.strings = true; c.stringsThroughout = true }
        case .space, .snow, .desert, .sea:
            c.strings = true
            c.stringsThroughout = true
            c.heldKeys = true
        case .rain:
            c.master = "warm"
        default: break
        }
    }

    // MARK: - Films and books

    static func planLinear(_ s: inout Soundtrack, _ doc: StoryDocument, _ r: StoryReading, _ groups: [Group], _ palette: ScorePalette, _ scale: Double) {
        let film = s.medium == .film
        let southAsian = palette == .southAsian
        // Main title: the story's theme, in the home key, in its main feeling, a little more than a minute and a half.
        let titleMood: Mood = s.main == .calm || s.main == .sad ? s.main : s.main.isMinor ? .epic : .wonder
        var opening = MoodSound.compose(titleMood, intensity: 0.6, palette: palette, southAsian: southAsian, key: s.homeKey, seconds: 100 * scale, form: "suite")
        opening.title = film ? "Main Title" : "Prologue"
        opening.theme = CueTheme(lead: s.themes[0], waitForIntro: true)
        s.cues.append(ScoreCue(number: film ? "1M1" : "00", title: opening.title, scene: "Opening titles", kind: .mainTitle, mood: titleMood, intensity: 0.6,
                          theme: "Main theme",
                          why: ["The story's main feeling is \(s.main.title.lowercased()), so its theme opens the score in \(s.homeKey.longName)."],
                          composition: opening))

        for (i, g) in groups.enumerated() {
            let f = feel(r, g)
            let position = groups.count == 1 ? 0.5 : Double(i) / Double(groups.count - 1)
            let key = keyFor(s.homeKey, f.mood, f.intensity, position)
            let words = (g.from...g.to).reduce(0) { $0 + doc.parts[$1].words }
            // A script page (about 180 words) is about a minute on screen; the music covers most of it. A chapter gets an
            // album-length track, a little longer for long chapters.
            var seconds = film ? min(180, max(60, Double(words) / 180 * 60 * 0.8))
                               : min(210, max(90, 110 + log10(max(1, Double(words) / 300)) * 45))
            if let len = hint(doc, g, "length"), let given = parseSeconds(len) { seconds = given } else { seconds *= scale }
            let form = MoodSound.recipe(f.mood, palette, southAsianStory: southAsian).form
            var c = MoodSound.compose(f.mood, intensity: f.intensity, palette: palette, southAsian: southAsian, key: key, seconds: seconds, form: form)
            let heading = doc.parts[g.from].heading + (g.to > g.from ? " to \(doc.parts[g.to].heading)" : "")
            var whys: [String] = []
            colour(&c, f.setting)
            follow(&c, doc, g, &whys)
            let (theme, themeName) = themeFor(s, f.cast, underscore: form == "underscore", loop: false)
            c.theme = theme
            let reel = film ? min(9, 1 + Int((position * 3 - 1e-9).rounded(.down))) : 0
            let number = film ? "\(reel)M\(s.cues.filter { $0.number.hasPrefix("\(reel)M") }.count + 1)" : String(format: "%02d", i + 1)
            let short = shortTitle(doc.parts[g.from].heading, film: film)
            c.title = "\(number) \(short)"
            whys.insert(why(f, c), at: 0)
            if themeName != "Main theme" {
                whys.append(form == "underscore" ? "\(themeName) is hinted at, under the scene." : "\(themeName) leads; the main theme answers when the cue rises.")
            }
            s.cues.append(ScoreCue(number: number, title: short, scene: heading, kind: .scene, mood: f.mood, second: f.second, intensity: f.intensity,
                              setting: f.setting, theme: themeName, why: whys, composition: c))
        }

        // End credits: the main theme again, warmer if the story ends well.
        let last = r.parts.last?.mood ?? s.main
        let endMood: Mood = [.sad, .dark, .tense].contains(last) ? (last == .sad ? .sad : .epic) : .triumphant
        var end = MoodSound.compose(endMood, intensity: 0.7, palette: palette, southAsian: southAsian, key: keyFor(s.homeKey, endMood, 0.7, 1),
                                    seconds: 150 * scale, form: "suite")
        end.ending = .hold
        end.theme = CueTheme(lead: s.themes[0], answer: s.themes.count > 1 ? s.themes[1] : nil, waitForIntro: true)
        let lastReel = film ? (s.cues.compactMap { $0.number.first?.wholeNumberValue }.filter { (1...9).contains($0) }.max() ?? 1) : 0
        let endNumber = film ? "\(lastReel)M\(s.cues.filter { $0.number.hasPrefix("\(lastReel)M") }.count + 1)" : String(format: "%02d", groups.count + 1)
        end.title = film ? "End Credits" : "Epilogue"
        s.cues.append(ScoreCue(number: endNumber, title: end.title, scene: "End credits", kind: .endCredits, mood: endMood, intensity: 0.7, theme: "Main theme",
                          why: ["The story ends \(last.title.lowercased()), so the credits play the main theme as \(endMood.title.lowercased())."],
                          composition: end))
    }

    /// A heading short enough for a track list: "INT. KITCHEN - NIGHT" reads "Kitchen, night".
    static func shortTitle(_ heading: String, film: Bool, game: Bool = false) -> String {
        var h = heading.trimmingCharacters(in: .whitespacesAndNewlines)
        // "Level 2: Storm Tower" is cue L2 already, so its title is "Storm Tower".
        if game, let m = Rx.first(#"^(?:level|stage|world|zone|area|mission|map|round|wave)\s*[\w\-\.]*\s*[:\-–—]\s*(.+)$"#, h, [.caseInsensitive]) { h = m[1] }
        if film && StoryText.isSlugline(h) {
            h = Rx.replace(#"^(INT\.?/EXT|INT|EXT|EST|I/E)[\.\s]+"#, h, "", [.caseInsensitive]).trimmingCharacters(in: .whitespaces)
            h = String(h.drop { $0 == "." })
            let bits = h.components(separatedBy: " - ").flatMap { $0.components(separatedBy: " – ") }.flatMap { $0.components(separatedBy: " — ") }
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            h = bits.enumerated().map { $0.offset == 0 ? titleCase($0.element) : $0.element.lowercased() }.joined(separator: ", ")
        }
        h = Rx.replace(#"\s+"#, h, " ")
        return h.count > 48 ? String(h.prefix(45)).trimmingCharacters(in: .whitespaces) + "…" : h
    }

    static func titleCase(_ s: String) -> String {
        s.lowercased().split(separator: " ").enumerated().map { i, w in
            i > 0 && ["of", "the", "a", "and", "in", "on"].contains(w) ? String(w) : w.prefix(1).uppercased() + w.dropFirst()
        }.joined(separator: " ")
    }

    // MARK: - Games

    static func planGame(_ s: inout Soundtrack, _ doc: StoryDocument, _ r: StoryReading, _ groups: [Group], _ palette: ScorePalette, _ scale: Double, layers: Bool) {
        let southAsian = palette == .southAsian
        let menuMood: Mood = s.main == .dark || s.main == .tense ? .mystery : s.main == .action ? .epic : .wonder
        var menu = MoodSound.compose(menuMood, intensity: 0.4, palette: palette, southAsian: southAsian, key: keyFor(s.homeKey, menuMood, 0.4, 0),
                                     seconds: 64 * scale, form: "loop")
        menu.theme = CueTheme(lead: s.themes[0], waitForIntro: false)
        menu.title = "Main Menu"
        s.cues.append(ScoreCue(number: "MENU", title: "Main Menu", scene: "Title screen and menus", kind: .menu, mood: menuMood, intensity: 0.4, theme: "Main theme",
                          loop: true, why: ["The game's theme as a calm loop, so the menu can sit as long as the player wants."], composition: menu))

        for (i, g) in groups.enumerated() {
            let f = feel(r, g)
            let part = doc.parts[g.from]
            let boss = Rx.test(#"\bboss\b"#, part.heading + " " + String(part.text.prefix(200)), [.caseInsensitive])
            let position = groups.count == 1 ? 0.5 : Double(i) / Double(groups.count - 1)
            let key = keyFor(s.homeKey, f.mood, f.intensity, position)
            var seconds = (boss ? 120 : 90) * scale
            if let len = hint(doc, g, "length"), let given = parseSeconds(len) { seconds = given }
            let number = "L\(i + 1)"
            let name = shortTitle(part.heading, film: false, game: true)

            // The explore layer is the level's own feeling, held back; the intense layer is the same music with the
            // whole band: it shares the tempo, key, chords and length, so the game can fade between them on any bar.
            let held = layers ? min(f.intensity, 0.5) : f.intensity
            var explore = MoodSound.compose(f.mood, intensity: held, palette: palette, southAsian: southAsian, key: key, seconds: seconds, form: "loop")
            colour(&explore, f.setting)
            var whys: [String] = []
            follow(&explore, doc, g, &whys)
            var (theme, themeName) = themeFor(s, f.cast, underscore: false, loop: true)
            if boss { theme.lead = s.themes.count > 1 ? s.themes[s.themes.count - 1] : s.themes[0] }
            explore.theme = theme
            explore.title = "\(number) \(name)"
            whys.insert(why(f, explore), at: 0)
            s.cues.append(ScoreCue(number: number, title: name, scene: part.heading, kind: .level, layer: layers ? .explore : .full, mood: f.mood, second: f.second,
                              intensity: held, setting: f.setting, theme: themeName, loop: true, why: whys, composition: explore))
            if !layers { continue }

            var intense = intensify(explore, boss: boss)
            intense.title = "\(number) \(name) (intense)"
            s.cues.append(ScoreCue(number: number, title: name, scene: part.heading, kind: .level, layer: .intense, layerOf: number,
                              mood: f.mood.energy >= 0.8 ? f.mood : boss ? .epic : .action, second: f.mood, intensity: max(0.85, f.intensity),
                              setting: f.setting, theme: themeName, loop: true,
                              why: ["The same loop with the whole band, for fights, chases and timers: same tempo, key, chords and \(intense.arrangement().totalBars) bars, so it fades in on any bar."],
                              composition: intense))
        }

        var win = MoodSound.compose(.triumphant, intensity: 0.8, palette: palette, southAsian: southAsian,
                                    key: MusicalKey(root: s.homeKey.minor ? (s.homeKey.root + 3) % 12 : s.homeKey.root, minor: false), seconds: 6, form: "sting")
        win.theme = CueTheme(lead: s.themes[0], waitForIntro: false, sparse: true)
        win.title = "Victory"
        s.cues.append(ScoreCue(number: "WIN", title: "Victory", scene: "Level complete", kind: .victory, mood: .triumphant, intensity: 0.8, theme: "Main theme",
                          why: ["A short fanfare on the main theme, in a major key."], composition: win))
        var lose = MoodSound.compose(.sad, intensity: 0.3, palette: palette, southAsian: southAsian,
                                     key: MusicalKey(root: s.homeKey.minor ? s.homeKey.root : (s.homeKey.root + 9) % 12, minor: true), seconds: 6, form: "sting")
        lose.muted.insert(ComposerPart.drums.rawValue)
        lose.theme = CueTheme(lead: s.themes[0], waitForIntro: false, sparse: true)
        lose.title = "Game Over"
        s.cues.append(ScoreCue(number: "LOSE", title: "Game Over", scene: "Player loses", kind: .defeat, mood: .sad, intensity: 0.3, theme: "Main theme",
                          why: ["The main theme slowed into a minor key, with no drums."], composition: lose))
    }

    /// The cue played with another feeling, when the person hears it and wants it different. It keeps its place in the
    /// score, its length, its shape and its theme; a game level's other layer follows, so the two still line up.
    static func recompose(_ s: inout Soundtrack, cueAt index: Int, mood: Mood) {
        guard s.cues.indices.contains(index) else { return }
        let palette: ScorePalette = s.palette == .auto && s.southAsian ? .southAsian : s.palette
        let southAsian = palette == .southAsian
        let cue = s.cues[index]
        let old = cue.composition
        var shape = old.form.hasPrefix("score-") ? String(old.form.dropFirst(6)) : "cue"
        if shape == "cue" || shape == "underscore" { shape = MoodSound.recipe(mood, palette, southAsianStory: southAsian).form }
        let position = s.cues.count <= 1 ? 0.5 : Double(index) / Double(s.cues.count - 1)
        let key = cue.kind.isSting ? old.key : keyFor(s.homeKey, mood, cue.intensity, position)
        var c = MoodSound.compose(mood, intensity: cue.intensity, palette: palette, southAsian: southAsian, key: key, seconds: old.targetSeconds, form: shape)
        c.id = old.id
        c.title = old.title
        c.theme = old.theme
        if cue.layer == .intense, let explore = s.cues.first(where: { $0.number == cue.number && $0.layer == .explore }) {
            // The intense layer is always the explore layer played harder.
            c = intensify(explore.composition, boss: cue.intensity >= 0.9)
            c.id = old.id
            c.title = old.title
        }
        s.cues[index].composition = c
        s.cues[index].mood = mood
        s.cues[index].why = ["\(mood.title), as you picked. \(facts(c))"]
        if cue.layer == .explore, let j = s.cues.firstIndex(where: { $0.number == cue.number && $0.layer == .intense }) {
            let title = s.cues[j].composition.title
            let id = s.cues[j].composition.id
            var n = intensify(c, boss: s.cues[j].intensity >= 0.9)
            n.title = title
            n.id = id
            s.cues[j].composition = n
            s.cues[j].why = ["The \(mood.title.lowercased()) loop with the whole band: same tempo, key, chords and \(n.arrangement().totalBars) bars."]
        }
    }

    /// The intense layer of a game loop: everything that lines the two up stays (tempo, key, shape, length, chords), and
    /// the band plays harder.
    static func intensify(_ explore: Composition, boss: Bool) -> Composition {
        var c = explore
        c.id = UUID()
        c.muted.remove(ComposerPart.drums.rawValue)
        let style = c.genre.recipe
        c.drums = style.grooves.contains(.busy) ? .busy : style.drums
        c.groove = nil
        if [.ballad, .acoustic, .jazz, .lofi].contains(c.genre) { c.kit = .rock }
        c.fills = max(c.fills, 0.75)
        c.strings = true
        c.stringsThroughout = true
        c.heldKeys = false
        c.master = "loud"
        c.levels[ComposerPart.drums.rawValue] = c.level(.drums) + (boss ? 2 : 1)
        c.levels[ComposerPart.melody.rawValue] = -7
        return c
    }
}
