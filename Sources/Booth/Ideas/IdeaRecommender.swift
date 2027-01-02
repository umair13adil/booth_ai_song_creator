import Foundation

/// Everything about the vocal the recommender needs. `song` holds the key, tempo and parts every idea shares.
struct IdeaInput {
    var traits: VocalTraits
    var song: Arrangement
    var chords: [ChordFinder.Style: [Chord]]
    var chordFit: [ChordFinder.Style: Double]
    var sounds: [IdeaSound] = []
    var freeTime = false
}

/// Chooses three productions for a vocal. Plain rules: no AI, nothing leaves the Mac, and the same vocal with the
/// same choices always gives the same ideas. A port of IdeaRecommender.cs.
enum IdeaRecommender {
    static let chordClash = 0.2   // how much worse than the best chords a set may fit the melody

    typealias Scored = (spec: IdeaSpec, score: Double)

    /// Three ideas that suit the vocal and differ from each other. `shown` are ideas the singer has already heard.
    static func three(_ input: IdeaInput, _ choices: IdeaChoices, shown: [String] = []) -> [Idea] {
        let heard = IdeaBrief.heard(input.traits, key: input.song.key, bpm: input.song.exactBPM)
        let brief = IdeaBrief.from(choices, heard)
        let all: [Scored] = candidates(input, brief, choices).map { ($0, score($0, input, brief, choices)) }
        var fresh = shown.isEmpty ? all : all.filter { !shown.contains($0.spec.signature) }
        if fresh.count < 3 { fresh = all }
        fresh = sorted(fresh)
        guard !fresh.isEmpty else { return [] }

        var picked: [(spec: IdeaSpec, role: IdeaRole)] = []
        // The closest match keeps every choice that was made, locked or not.
        let closest = (fresh.first { keeps($0.spec, choices, input.freeTime) } ?? fresh[0]).spec
        picked.append((closest, .closest))

        // Same genre, but the band has to play differently (unless the style is locked, or there is no beat to change).
        let sameGenre = fresh.filter { $0.spec.genre == closest.genre }
        if let different = pick(sameGenre.filter { IdeaRules.feel(of: $0.spec.groove) != IdeaRules.feel(of: closest.groove) }, picked, input)
            ?? pick(sameGenre, picked, input) ?? pick(fresh, picked, input) {
            picked.append((different, .differentFeel))
        }

        // Another genre if it may, and a third way of playing.
        let elsewhere = choices.isLocked(.genre) ? [] : fresh.filter { $0.spec.genre != closest.genre }
        func newFeel(_ x: IdeaSpec) -> Bool { picked.allSatisfy { IdeaRules.feel(of: $0.spec.groove) != IdeaRules.feel(of: x.groove) } }
        if let surprise = pick(elsewhere.filter { newFeel($0.spec) }, picked, input) ?? pick(elsewhere, picked, input)
            ?? pick(fresh.filter { newFeel($0.spec) }, picked, input) ?? pick(fresh, picked, input) {
            picked.append((surprise, .surprise))
        }
        return finish(picked, input, choices)
    }

    /// "More like this": three close variations. Same genre and mood, one or two things changed.
    static func moreLike(_ input: IdeaInput, _ choices: IdeaChoices, _ like: IdeaSpec, shown: [String] = []) -> [Idea] {
        let brief = IdeaBrief(mood: like.mood, type: like.type, ambience: like.ambience, style: IdeaRules.feel(of: like.groove) ?? .laidBack, genre: like.genre)
        var near: [Scored] = candidates(input, brief, choices)
            .filter { $0.genre == like.genre && $0.signature != like.signature && (1...2).contains(changes($0, like)) }
            .map { ($0, score($0, input, brief, choices) - 0.1 * Double(changes($0, like))) }
        let fresh = near.filter { !shown.contains($0.spec.signature) }
        if fresh.count >= 3 { near = fresh }
        near = sorted(near)
        var picked: [(spec: IdeaSpec, role: IdeaRole)] = []
        while picked.count < 3, let s = pick(near, picked, input, atLeast: 1) { picked.append((s, .variation)) }
        return finish(picked, input, choices)
    }

    static func sorted(_ x: [Scored]) -> [Scored] { x.sorted { bestFirst($0.spec, $0.score, $1.spec, $1.score) < 0 } }

    /// Highest score first. The name only settles ties.
    static func bestFirst(_ a: IdeaSpec, _ sa: Double, _ b: IdeaSpec, _ sb: Double) -> Int {
        if sa != sb { return sa > sb ? -1 : 1 }
        let x = a.signature, y = b.signature
        return x == y ? 0 : x < y ? -1 : 1
    }

    /// The best candidate that differs enough from the ones picked so far, preferring bigger differences. Asks for two
    /// kinds of difference; settles for less only when the singer's locks leave nothing else.
    static func pick(_ from: [Scored], _ picked: [(spec: IdeaSpec, role: IdeaRole)], _ input: IdeaInput, atLeast: Int = 2) -> IdeaSpec? {
        let pool = from.filter { x in picked.allSatisfy { $0.spec != x.spec } }
            .map { x in (spec: x.spec, score: x.score, apart: picked.isEmpty ? 4 : picked.map { differences(x.spec, $0.spec, input).count }.min()!) }
        var need = atLeast
        while need >= 1 {
            let ok = pool.filter { $0.apart >= need }
            if let first = ok.first {
                return ok.dropFirst().reduce(first) { a, b in
                    bestFirst(a.spec, a.score + 0.15 * Double(a.apart), b.spec, b.score + 0.15 * Double(b.apart)) <= 0 ? a : b
                }.spec
            }
            need -= 1
        }
        return nil
    }

    /// What a listener would notice between two ideas: groove, instruments, chords, energy.
    static func differences(_ a: IdeaSpec, _ b: IdeaSpec, _ input: IdeaInput) -> [String] {
        var o: [String] = []
        if a.groove != b.groove { o.append("groove") }
        if a.keys != b.keys || a.type != b.type { o.append("instruments") }
        let ca = input.chords[a.chords] ?? [], cb = input.chords[b.chords] ?? []
        if a.chords != b.chords && !ca.isEmpty && Double(zip(ca, cb).filter { $0 != $1 }.count) >= Double(ca.count) * 0.25 { o.append("chords") }
        if abs(a.energy - b.energy) >= 0.2 { o.append("energy") }
        return o
    }

    static func changes(_ a: IdeaSpec, _ b: IdeaSpec) -> Int {
        (a.groove != b.groove ? 1 : 0) + (a.kit != b.kit ? 1 : 0) + (a.chords != b.chords ? 1 : 0) + (a.type != b.type ? 1 : 0) + (a.keys != b.keys ? 1 : 0)
    }

    static func keeps(_ s: IdeaSpec, _ c: IdeaChoices, _ freeTime: Bool) -> Bool {
        (c.type == nil || s.type == c.type) && (c.genre == nil || s.genre == c.genre) && (c.style.map { keepsFeel(s, $0, freeTime) } ?? true)
    }

    /// With no drums there is no groove to break; that only counts when the vocal has no beat.
    static func keepsFeel(_ s: IdeaSpec, _ f: IdeaFeel, _ freeTime: Bool) -> Bool {
        IdeaRules.feel(of: s.groove).map { $0 == f } ?? freeTime
    }

    static func candidates(_ input: IdeaInput, _ brief: IdeaBrief, _ c: IdeaChoices) -> [IdeaSpec] {
        let bestFit = input.chordFit.values.max() ?? 0
        let chordStyles = ChordFinder.Style.allCases.filter { input.chords[$0] != nil && (input.chordFit[$0] ?? -.infinity) >= bestFit - chordClash }
        let keysSounds = input.sounds.filter { $0.role == .keys }.map { Optional($0.id) }
        let keys: [String?] = keysSounds.isEmpty ? [nil] : keysSounds
        var out: [IdeaSpec] = []
        for genre in Genre.allCases {
            if c.isLocked(.genre) && genre != c.genre { continue }
            let grooves: [DrumStyle?] = input.freeTime ? [nil] : [nil] + IdeaRules.grooves(genre).map { Optional($0) }
            for type in Production.allCases {
                if c.isLocked(.type) && type != c.type { continue }
                if input.freeTime && type == .beatLed && !c.isLocked(.type) { continue }
                for groove in grooves {
                    // Only stripped-back and cinematic ideas work without drums.
                    if groove == nil && !input.freeTime && (type == .fullBand || type == .beatLed) { continue }
                    if c.isLocked(.style), let style = c.style,
                       !keepsFeel(IdeaSpec(genre: genre, groove: groove, kit: .dusty, chords: .follow, type: type, keys: nil, mood: .happy, ambience: .close), style, input.freeTime) { continue }
                    let kits: [DrumKit] = groove == nil ? [genre.defaultKit] : [genre.defaultKit, IdeaRules.otherKit(genre)]
                    for kit in kits {
                        for ch in chordStyles {
                            for k in keys {
                                out.append(IdeaSpec(genre: genre, groove: groove, kit: kit, chords: ch, type: type, keys: k, mood: brief.mood, ambience: brief.ambience))
                            }
                        }
                    }
                }
            }
        }
        return out
    }

    static func score(_ s: IdeaSpec, _ input: IdeaInput, _ brief: IdeaBrief, _ c: IdeaChoices) -> Double {
        let t = input.traits
        let bpm = input.song.exactBPM
        let energyOf = IdeaRules.grooveEnergy(s.groove)
        var score = 0.0

        // What the singer asked for counts more than what Booth guessed.
        func weight(_ asked: Bool) -> Double { asked ? 1 : 0.5 }
        score += weight(c.genre != nil) * (s.genre == brief.genre ? 1 : GenreFit.neighbours(brief.genre).contains(s.genre) ? 0.5 : 0.15)
        score += weight(c.type != nil) * (s.type == brief.type ? 0.7 : 0)
        score += weight(c.style != nil) * (IdeaRules.feel(of: s.groove) == brief.style ? 0.6 : 0)

        let target = 0.65 * IdeaRules.energy(s.mood) + 0.35 * IdeaBrief.energy(t, bpm: bpm)
        score -= 0.9 * abs(s.energy - target)

        // Half-time drums make a fast vocal feel slow.
        let felt = s.groove == .halftime && bpm > 110 ? bpm / 2 : bpm
        score -= 1.2 * GenreFit.tempoGap(s.genre, felt)
        // Someone who asks for house and says nothing about the style expects house drums, whatever the voice suggests.
        if s.groove == s.genre.defaultDrums { score += c.genre == s.genre && c.style == nil ? 0.8 : 0.2 }
        if s.kit != s.genre.defaultKit { score -= 0.12 }

        score += 0.8 * ((input.chordFit[s.chords] ?? 0) - (input.chordFit.values.max() ?? 0))
        if s.chords == IdeaRules.chords(s.mood) { score += 0.2 }

        if let keys = input.sounds.first(where: { $0.role == .keys && $0.id == s.keys }) {
            score += (keys.suits.contains(s.genre) ? 0.35 : 0) - 0.3 * abs(keys.brightness - IdeaRules.brightness(s.mood))
        }

        // Leave room for the words, and fill the space under held notes.
        if t.notesPerSecond > 3.5 && energyOf > 0.7 { score -= 0.35 }
        if t.longNotes > 0.5 && s.groove != nil { score += 0.1 }
        return score
    }

    // MARK: - From decisions to a production

    static func finish(_ picked: [(spec: IdeaSpec, role: IdeaRole)], _ input: IdeaInput, _ choices: IdeaChoices) -> [Idea] {
        var ideas = picked.map { make($0.spec, $0.role, input, choices) }
        // Two cards never share a name: say what sets the second one apart.
        for i in ideas.indices {
            guard ideas[..<i].contains(where: { $0.title == ideas[i].title }) else { continue }
            let s = ideas[i].spec
            let extras = [
                (ideas[i].lanes.first { $0.role == .keys }?.sound ?? s.genre.keysSound).lowercased(),
                s.chords == .rich ? "7th chords" : s.chords == .simple ? "simple chords" : "chords that follow you",
                s.kit.name.lowercased(),
            ]
            let title = extras.map { "\(ideas[i].title), \($0)" }.first { n in ideas[..<i].allSatisfy { $0.title != n } }
            ideas[i].title = title ?? "\(ideas[i].title) \(i + 1)"
        }
        return ideas
    }

    static func make(_ s: IdeaSpec, _ role: IdeaRole, _ input: IdeaInput, _ choices: IdeaChoices) -> Idea {
        let (swing, human) = IdeaRules.timing(s.groove)
        let chords = input.chords[s.chords] ?? []
        let cinematic = s.type == .cinematic
        var a = input.song
        a.genre = s.genre
        a.drumStyle = s.groove ?? s.genre.defaultDrums
        a.kit = s.kit
        a.swing = swing
        a.feel = human
        a.fills = s.type == .stripped ? 0.1 : (min(0.8, max(0.1, s.energy)) * 100).rounded(.toNearestOrEven) / 100
        a.strings = cinematic
        a.padThroughout = cinematic
        a.heldKeys = cinematic || input.freeTime
        a.stripped = s.type == .stripped
        a.keysLow = IdeaRules.keysLow(input.traits.midNote)
        a.groove = nil
        a.chorusLift = false
        a.customChords = chords.isEmpty ? nil : chords

        // Voice clearly on top, band a step back; then each sound's own correction.
        let keys = best(.keys, s, input, id: s.keys)
        let bass = best(.bass, s, input)
        let pad = best(.pad, s, input)
        let kitTrim = input.sounds.first { $0.role == .drums && $0.id == IdeaSound.kitId(s.kit) }?.trimDb ?? 0
        let beatLed = s.type == .beatLed
        let noBand = s.groove == nil
        func lane(_ r: LaneRole, _ sound: IdeaSound?, _ name: String, _ db: Double, muted: Bool = false) -> IdeaLane {
            IdeaLane(role: r, sound: sound?.name ?? name, levelDb: db + (sound?.trimDb ?? 0), muted: muted)
        }
        var lanes = [
            lane(.click, nil, "Click", -8, muted: true),
            lane(.keys, keys, s.genre.keysSound, beatLed ? -12 : noBand ? -6 : -8),
            lane(.bass, bass, "Warm sub", beatLed ? -7 : -9, muted: noBand && !cinematic),
            lane(.drums, nil, s.kit.name, (beatLed ? -5 : cinematic ? -9 : -7) + kitTrim, muted: noBand),
        ]
        if cinematic { lanes.append(lane(.pad, pad, "Soft strings", -11)) }

        return Idea(id: mixId(s, input.song), role: role, title: titleOf(s), why: whyOf(s, role, input, choices),
                    chordNames: chordNames(chords, key: input.song.key), spec: s, arrangement: a,
                    vocal: IdeaRules.vocal(s.ambience, s.mood, input.traits), vocalDb: 1, lanes: lanes)
    }

    /// The chords as a short line: "Am → F → C → G".
    static func chordNames(_ chords: [Chord], key: MusicalKey) -> String {
        var names: [String] = []
        for c in chords.prefix(48) {
            let n = c.name(in: key)
            if names.last != n { names.append(n) }
            if names.count == 6 { break }
        }
        return names.joined(separator: " → ")
    }

    /// The same idea for the same vocal always has the same id, so its audition file is found again.
    static func mixId(_ s: IdeaSpec, _ song: Arrangement) -> String {
        let text = "\(s.signature)|\(song.key.root)\(song.key.minor ? "m" : "")|\(String(format: "%.2f", song.exactBPM))"
        var h: UInt64 = 1469598103934665603
        for b in text.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(String(h, radix: 16).prefix(10))
    }

    static func best(_ role: LaneRole, _ s: IdeaSpec, _ input: IdeaInput, id: String? = nil) -> IdeaSound? {
        input.sounds.filter { $0.role == role }.min { a, b in
            func key(_ x: IdeaSound) -> (Int, Int, Double, String) {
                (id != nil && x.id == id ? 0 : 1, x.suits.contains(s.genre) ? 0 : 1, abs(x.brightness - IdeaRules.brightness(s.mood)), x.id)
            }
            return key(a) < key(b)
        }
    }

    static func inSentence(_ g: Genre) -> String { g == .rnb || g == .afrobeats ? g.title : g.title.lowercased() }

    static func titleOf(_ s: IdeaSpec) -> String {
        switch s.type {
        case .stripped: return "Stripped-back \(inSentence(s.genre))"
        case .beatLed: return "Beat-led \(inSentence(s.genre))"
        case .cinematic: return "Cinematic \(inSentence(s.genre))"
        case .fullBand: return "\(IdeaRules.feel(of: s.groove)?.title ?? "Open") \(inSentence(s.genre))"
        }
    }

    static func whyOf(_ s: IdeaSpec, _ role: IdeaRole, _ input: IdeaInput, _ c: IdeaChoices) -> String {
        let t = input.traits
        var parts: [String] = []
        if role == .closest {
            var asked: [String] = []
            if let m = c.mood { asked.append(m.title.lowercased()) }
            if let ty = c.type { asked.append(ty.title.lowercased()) }
            if let f = c.style, keepsFeel(s, f, false) { asked.append(f.title.lowercased()) }
            if let g = c.genre { asked.append(inSentence(g)) }
            if !asked.isEmpty { parts.append("What you asked for: \(asked.joined(separator: ", ")).") }
        } else if role == .surprise, let g = c.genre, g != s.genre {
            parts.append("A step away from \(inSentence(g)).")
        }
        let e = IdeaRules.grooveEnergy(s.groove)
        let line: String
        if input.freeTime { line = "You sing in free time, so held chords follow you with no drums." }
        else if s.groove == nil { line = "No drums at all, so your words carry it." }
        else if s.groove == .halftime && t.longNotes > 0.5 { line = "Your notes are long, so the drums play half-time and leave them room." }
        else if t.notesPerSecond > 3.5 && e < 0.5 { line = "You sing a lot of notes, so the band stays simple underneath." }
        else if t.longNotes > 0.5 && e > 0.7 { line = "Your held notes leave space, and the drums fill it." }
        else if s.type == .stripped { line = "The verses stay bare and the band comes in with the chorus." }
        else if s.type == .cinematic { line = "Strings and long chords swell under your voice." }
        else if s.groove == .halftime { line = "Half-time drums give your voice a slower, wider feel." }
        else if e > 0.7 { line = "A busier beat pushes your melody forward." }
        else { line = "An easy groove at \(Int(input.song.exactBPM.rounded())) BPM that sits behind your voice." }
        parts.append(line)
        return parts.joined(separator: " ")
    }
}
