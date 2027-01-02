import Foundation

/// Where a phrase on the board came from.
public enum PhraseSource: Sendable { case agent, fallback, `repeat` }

/// A phrase placed on the board, from `startBar` for `checked.phrase.bars` bars.
public struct BoardPhrase: Sendable {
    public var instrument: Instrument
    public var startBar: Int
    public var checked: CheckedPhrase
    public var source: PhraseSource
    public var notes: [OrchestraNote]
    /// It held the motif when it was written.
    public var holdsMotif = false
    /// The energy it was written for, so the knob can play a composed score louder or softer.
    public var energy = 5
    public var endBar: Int { startBar + checked.phrase.bars - 1 }
}

/// What the person, as the Maestro, can tell one instrument.
public enum Cue: CaseIterable, Sendable { case enter, rest, takeMotif, swell, accent }

/// The shared score every agent reads and writes, and the one place the person's live controls land. The audio
/// thread reads notes from it; agents and the UI write to it. One lock keeps it simple: every call is short.
public final class ScoreBoard: @unchecked Sendable {
    private let gate = NSLock()
    private var phrases: [Instrument: [Int: BoardPhrase]] = [:]
    private var dynamics: [Instrument: Double] = [:]
    private var muted: Set<Instrument> = []
    private var roleOverride: [Instrument: PartRole] = [:]
    private var swellFrom: [Instrument: Int] = [:]
    private var accentAt: [Instrument: Int] = [:]
    private var energyNudge: [Int: Int] = [:]      // section index -> +/- from agents' pushes
    private var answers: [(bar: Int, from: Instrument, to: Instrument)] = []
    private var votes: [VoteKey: Set<Instrument>] = [:]
    private var solo: Instrument?
    private var energyOverride: Int?
    private var motifHolder: Instrument
    private var version = 0
    private var keeps = false

    private struct VoteKey: Hashable { var bar: Int; var direction: Int }

    public let plan: ScorePlan
    public let phraseBars: Int

    public init(_ plan: ScorePlan, phraseBars: Int = 4) {
        self.plan = plan
        self.phraseBars = min(max(phraseBars, 1), 8)
        motifHolder = plan.brief.band.contains(.piano) ? .piano : (plan.brief.band.first ?? .piano)
        for i in plan.brief.band { phrases[i] = [:]; dynamics[i] = 1 }
    }

    @discardableResult @inline(__always) private func locked<T>(_ f: () -> T) -> T { gate.lock(); defer { gate.unlock() }; return f() }

    public var band: [Instrument] { plan.brief.band }
    public var motif: Instrument { locked { motifHolder } }
    /// Bumped on every change a view might show.
    public var changes: Int { locked { version } }

    /// The phrase boundary at or after `bar` (phrases start on bars 1, 1 + phraseBars, ...).
    public func phraseStart(_ bar: Int) -> Int {
        1 + Int((Double(max(1, bar) - 1) / Double(phraseBars)).rounded(.up)) * phraseBars
    }

    // MARK: - The person's controls

    public func setMuted(_ i: Instrument, _ on: Bool) { locked { if on { muted.insert(i) } else { muted.remove(i) }; version += 1 } }
    public func isMuted(_ i: Instrument) -> Bool { locked { muted.contains(i) } }
    public func setSolo(_ i: Instrument?) { locked { solo = i; version += 1 } }
    public var soloed: Instrument? { locked { solo } }
    /// 0..1.5, how loud the person wants this instrument.
    public func setDynamic(_ i: Instrument, _ v: Double) { locked { dynamics[i] = min(max(v, 0), 1.5); version += 1 } }
    public func dynamicOf(_ i: Instrument) -> Double { locked { dynamics[i] ?? 1 } }
    /// The energy knob. Nil hands energy back to the plan.
    public func setEnergy(_ energy: Int?) { locked { energyOverride = energy.map { min(max($0, 0), 10) }; version += 1 } }
    public var energyOverridden: Int? { locked { energyOverride } }

    /// A cue lands on the next bar after `nowBar`; phrases already written are adjusted by the reflex layer.
    public func give(_ i: Instrument, _ cue: Cue, nowBar: Int) {
        locked {
            switch cue {
            case .enter: roleOverride[i] = .lead; muted.remove(i)
            case .rest: roleOverride[i] = .rest
            case .takeMotif: motifHolder = i; roleOverride[i] = .lead
            case .swell: swellFrom[i] = nowBar + 1
            case .accent: accentAt[i] = nowBar + 1
            }
            version += 1
        }
    }

    /// The role the person's cue set, if any.
    public func roleOverrideOf(_ i: Instrument) -> PartRole? { locked { roleOverride[i] } }
    public func clearRole(_ i: Instrument) { locked { roleOverride[i] = nil; version += 1 } }

    // MARK: - The plan as it stands

    public func energyAt(_ bar: Int) -> Int { locked { energyAtLocked(bar) } }

    private func energyAtLocked(_ bar: Int) -> Int {
        if let e = energyOverride { return e }
        let (s, index, _) = plan.at(bar)
        return min(max(s.energy + (energyNudge[index] ?? 0), 0), 10)
    }

    public func roleAt(_ i: Instrument, _ bar: Int) -> PartRole {
        locked { roleOverride[i] ?? plan.at(bar).section.roleOf(i) }
    }

    // MARK: - Phrases

    /// Puts a checked phrase on the board and returns it with its notes. Replaces whatever started on that bar.
    @discardableResult
    public func put(_ i: Instrument, startBar: Int, _ c: CheckedPhrase, source: PhraseSource) -> BoardPhrase {
        let notes = PhraseChecker.notes(c, i, startBar: startBar, plan: plan)
        var bp = BoardPhrase(instrument: i, startBar: startBar, checked: c, source: source, notes: notes)
        locked {
            bp.holdsMotif = motifHolder == i && c.hits > 0
            bp.energy = energyAtLocked(startBar)
            phrases[i, default: [:]][startBar] = bp
            apply(bp.checked.phrase.signals, from: i, nextBar: bp.endBar + 1)
            version += 1
        }
        return bp
    }

    private func apply(_ s: PhraseSignals, from: Instrument, nextBar: Int) {
        if let to = Instrument.parse(s.offerMotif), to != from, band.contains(to) { motifHolder = to }
        if let partner = Instrument.parse(s.answerMe), partner != from, band.contains(partner) { answers.append((nextBar, from, partner)) }
        if s.pushEnergy != 0 && energyOverride == nil {
            // Two agents pushing the same way in one phrase move the next section: the rise comes from the band.
            let (_, index, _) = plan.at(nextBar)
            let key = index + 1
            let dir = s.pushEnergy > 0 ? 1 : -1
            let vk = VoteKey(bar: nextBar, direction: dir)
            var who = votes[vk] ?? []
            let added = who.insert(from).inserted
            votes[vk] = who
            if added && who.count == 2 && key < plan.sections.count {
                energyNudge[key] = min(max((energyNudge[key] ?? 0) + dir, -2), 2)
            }
        }
    }

    public func phraseAt(_ i: Instrument, _ bar: Int) -> BoardPhrase? { locked { phraseAtLocked(i, bar) } }

    private func phraseAtLocked(_ i: Instrument, _ bar: Int) -> BoardPhrase? {
        guard let list = phrases[i] else { return nil }
        var best: BoardPhrase?
        for p in list.values where p.startBar <= bar && bar <= p.endBar {
            if best == nil || p.startBar > best!.startBar { best = p }
        }
        return best
    }

    public func lastBefore(_ i: Instrument, _ bar: Int) -> BoardPhrase? { locked { lastBeforeLocked(i, bar) } }

    private func lastBeforeLocked(_ i: Instrument, _ bar: Int) -> BoardPhrase? {
        guard let list = phrases[i] else { return nil }
        var best: BoardPhrase?
        for p in list.values where p.startBar < bar {
            if best == nil || p.startBar > best!.startBar { best = p }
        }
        return best
    }

    /// True when the phrase starting at `startBar` is already on the board.
    public func has(_ i: Instrument, _ startBar: Int) -> Bool { locked { phrases[i]?[startBar] != nil } }

    /// Drops every phrase that starts at or after `fromBar`, so it is written again (after a cue or a jump).
    public func forget(from fromBar: Int, only: Instrument? = nil) {
        locked {
            for i in Array(phrases.keys) {
                if let o = only, o != i { continue }
                phrases[i] = phrases[i]?.filter { $0.key < fromBar }
            }
            version += 1
        }
    }

    /// Drops one player's phrases that start from `fromBar` through `throughBar`, so only that stretch is written again.
    public func forget(from fromBar: Int, through throughBar: Int, only: Instrument) {
        locked {
            phrases[only] = phrases[only]?.filter { $0.key < fromBar || $0.key > throughBar }
            version += 1
        }
    }

    /// A composed score is kept whole while it plays, so it can jump back and play again.
    public func keepScore(_ on: Bool) { locked { keeps = on } }
    public var keepsScore: Bool { locked { keeps } }

    /// How many phrases are on the board.
    public var phraseCount: Int { locked { phrases.values.reduce(0) { $0 + $1.count } } }

    /// Who holds the motif in `bar`, as the score was written.
    public func motifAt(_ bar: Int) -> Instrument? {
        locked { band.first { phraseAtLocked($0, bar)?.holdsMotif == true } }
    }

    /// Clears the person's live controls, for a fresh performance of the same score.
    public func resetLive() {
        locked {
            for i in band { dynamics[i] = 1 }
            muted = []; solo = nil; roleOverride = [:]; swellFrom = [:]; accentAt = [:]; energyOverride = nil
            version += 1
        }
    }

    /// Forgets phrases that ended long ago, so a long performance doesn't grow without end.
    public func trim(before beforeBar: Int) {
        locked {
            if keeps { return }
            for i in Array(phrases.keys) { phrases[i] = phrases[i]?.filter { $0.value.endBar >= beforeBar } }
            answers.removeAll { $0.bar < beforeBar }
            votes = votes.filter { $0.key.bar >= beforeBar }
        }
    }

    /// The notes to play in `bar`, after the person's live controls (the reflex layer: mute, solo, loudness, swells, accents).
    public func notesFor(_ bar: Int) -> [OrchestraNote] {
        let from = (bar - 1) * PhraseChecker.stepsPerBar
        let to = from + PhraseChecker.stepsPerBar
        var output: [OrchestraNote] = []
        gate.lock(); defer { gate.unlock() }
        for i in band {
            if muted.contains(i) { continue }
            if let s = solo, s != i { continue }
            if (roleOverride[i] ?? .support) == .rest { continue }
            let p = phraseAtLocked(i, bar)
            var gain = dynamics[i] ?? 1
            // The knob on a composed score: louder or softer than written, and the heavy parts drop out when it's turned well down.
            if let e = energyOverride, let p {
                let d = e - p.energy
                let role = roleOverride[i] ?? plan.at(bar).section.roleOf(i)
                if d <= -3 && role != .lead && [.percussion, .timpani, .brass, .synth].contains(i) { continue }
                gain *= min(max(1 + 0.09 * Double(d), 0.3), 1.6)
            }
            if let sw = swellFrom[i], bar >= sw {
                let k = bar - sw
                if k < 4 { gain *= 0.55 + 0.2 * Double(k) } else { swellFrom[i] = nil }
            }
            var hadDownbeat = false
            let accentHere = accentAt[i] == bar
            if let p {
                for n in p.notes where n.step >= from && n.step < to {
                    if n.step == from { hadDownbeat = true }
                    let accent = accentHere && n.step == from
                    let v = Int((Double(n.velocity) * gain * (accent ? 1.3 : 1)).rounded(.toNearestOrEven))
                    if v > 0 {
                        var m = n
                        m.velocity = min(max(v, 1), 127)
                        m.accent = n.accent || accent
                        output.append(m)
                    }
                }
            }
            if accentHere {
                // An accent on a bar with no downbeat adds one: the root, or the low drum.
                if !hadDownbeat {
                    let midi = i == .percussion ? Drums.midi(Drums.taikoLow, plan.brief.palette.drums)
                        : fold(PhraseChecker.pitch(plan.brief.key, chord: plan.chordAt(bar), degree: 1, octave: i.homeOctave), i)
                    output.append(OrchestraNote(i, step: from, steps: 4, midi: midi, velocity: Int(min(max(120 * max(gain, 0.5), 1), 127)), accent: true))
                }
                accentAt[i] = nil
            }
        }
        return output
    }

    private func fold(_ midi: Int, _ i: Instrument) -> Int {
        var m = midi
        let (low, high) = i.range
        while m < low { m += 12 }
        while m > high { m -= 12 }
        return m
    }

    /// What an agent sees before it writes the phrase that starts on `startBar`: short, so it reads fast.
    public func snapshot(_ me: Instrument, _ startBar: Int) -> String {
        gate.lock(); defer { gate.unlock() }
        var lines: [String] = []
        let (section, index, inSection) = plan.at(startBar)
        let key = plan.brief.key
        let palette = plan.brief.palette
        lines.append("Piece: \(plan.brief.style.title) (\(plan.brief.style.sound)), \(key.longName), \(plan.brief.bpm) BPM.")
        if !plan.brief.idea.isEmpty { lines.append("Idea: \(plan.brief.idea)") }
        lines.append("Next phrase: bars \(startBar) to \(startBar + phraseBars - 1), in section \"\(section.name)\" (\(inSection + 1) of \(section.bars) bars), energy \(energyAtLocked(startBar)) of 10.")
        if index + 1 < plan.sections.count, startBar + phraseBars > plan.startBar(index + 1) {
            let next = plan.sections[index + 1]
            lines.append("The section changes to \"\(next.name)\" (energy \(next.energy)) inside this phrase.")
        }
        let chords = (startBar..<(startBar + phraseBars)).map { Self.roman(plan.chordAt($0), minor: key.minor) }
        lines.append("Chords, one per bar: \(chords.joined(separator: " "))")
        let role = roleOverride[me] ?? section.roleOf(me)
        lines.append("Your role here: \(role.rawValue).")
        lines.append(motifHolder == me
            ? "You hold the motif: degrees \(plan.motif.map(String.init).joined(separator: ",")). Play it, changed a little (longer notes, higher, or inverted)."
            : "The motif is with the \(palette.title(motifHolder).lowercased()).")
        for a in answers where a.to == me && a.bar >= startBar - phraseBars && a.bar <= startBar {
            lines.append("The \(palette.title(a.from).lowercased()) left space for you to answer.")
        }
        lines.append("What the others just played:")
        for i in band where i != me {
            guard let p = lastBeforeLocked(i, startBar) else { lines.append("- \(i.id): nothing yet"); continue }
            let ph = p.checked.phrase
            if ph.rhythm.allSatisfy({ $0 == "." }) { lines.append("- \(i.id): resting") } else {
                lines.append("- \(i.id): \(Self.firstBar(ph.rhythm)) (\(p.checked.hits) notes in \(ph.bars) bars, loudness \(String(format: "%.1f", ph.dynamic)))")
            }
        }
        if let mine = lastBeforeLocked(me, startBar) {
            lines.append("Your last phrase: rhythm \(mine.checked.phrase.rhythm), degrees \(mine.checked.phrase.degrees.prefix(16).map(String.init).joined(separator: ","))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The first bar of a rhythm, enough for another agent to hear the figure.
    static func firstBar(_ rhythm: String) -> String { rhythm.count <= 16 ? rhythm : String(rhythm.prefix(16)) + "..." }

    public static func roman(_ degree: Int, minor: Bool) -> String {
        let major = ["I", "ii", "iii", "IV", "V", "vi", "vii°"]
        let min = ["i", "ii°", "III", "iv", "v", "VI", "VII"]
        let d = Swift.min(Swift.max(degree, 1), 7) - 1
        return minor ? min[d] : major[d]
    }
}
