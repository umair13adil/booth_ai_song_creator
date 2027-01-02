import Foundation

// What each part sounds like in a style, and the ready-made briefs. The players' jobs stay the same in every style
// (a driving part, a big low part, drums, a bed, a lead, and the rest of the orchestra), so the agents, the board and
// the controls don't change: only the sound and the name of some players do.

public enum StringsVoice: Sendable { case bowed, pizzicato }
public enum LeadVoice: Sendable { case piano, gayageum, harmonium }
public enum DrumsVoice: Sendable { case taiko, janggu, dhol }
public enum BedVoice: Sendable { case pulse, drone }
public enum WindsVoice: Sendable { case orchestral, daegeum, bansuri }

/// The sounds a style plays its parts with.
public struct OrchestraPalette: Hashable, Sendable {
    public var strings: StringsVoice
    public var lead: LeadVoice
    public var drums: DrumsVoice
    public var bed: BedVoice
    public var winds: WindsVoice = .orchestral

    public static let hybrid = OrchestraPalette(strings: .bowed, lead: .piano, drums: .taiko, bed: .pulse)

    public static func `for`(_ s: OrchestraStyle) -> OrchestraPalette {
        switch s {
        case .kDramaBallad: return OrchestraPalette(strings: .bowed, lead: .piano, drums: .taiko, bed: .drone)
        case .koreanThriller: return OrchestraPalette(strings: .pizzicato, lead: .piano, drums: .taiko, bed: .pulse)
        case .gugakFusion: return OrchestraPalette(strings: .bowed, lead: .gayageum, drums: .janggu, bed: .drone, winds: .daegeum)
        case .sufiEpic: return OrchestraPalette(strings: .bowed, lead: .harmonium, drums: .dhol, bed: .drone, winds: .bansuri)
        default: return hybrid
        }
    }

    public func title(_ i: Instrument) -> String {
        switch i {
        case .strings: return strings == .pizzicato ? "Pizzicato strings" : "Strings"
        case .piano:
            switch lead { case .gayageum: return "Gayageum"; case .harmonium: return "Harmonium"; case .piano: return "Piano" }
        case .percussion:
            switch drums { case .janggu: return "Janggu"; case .dhol: return "Dhol"; case .taiko: return "Percussion" }
        case .synth: return bed == .drone ? "Drone" : "Hybrid synth"
        case .woodwinds:
            switch winds { case .daegeum: return "Daegeum"; case .bansuri: return "Bansuri"; case .orchestral: return "Woodwinds" }
        case .choir where winds == .bansuri: return "Chorus"
        default: return i.title
        }
    }

    /// What the player does, for its agent.
    public func job(_ i: Instrument) -> String {
        switch i {
        case .strings where strings == .pizzicato: return "nervous plucked strings: short, quiet repeated notes that tighten the tension"
        case .piano where lead == .gayageum: return "the gayageum, a Korean plucked zither: the pentatonic melody, with bends at the end of long notes"
        case .piano where lead == .harmonium: return "the harmonium: the devotional melody, long sung-like lines that rise with the energy"
        case .percussion where drums == .janggu: return "the janggu, the Korean hourglass drum: 1 is the deep kung side, 2 the sharp deok side, in flowing dance rhythms"
        case .percussion where drums == .dhol: return "the dhol: 1 is the deep dagga side, 2 the bright tilli side; steady at first, then driving and ecstatic"
        case .synth where bed == .drone: return "a warm drone: long held roots and fifths under everything, a slow change at most once a section"
        case .woodwinds where winds == .daegeum: return "the daegeum, a Korean bamboo flute: breathy long notes with slow bends that answer the melody"
        case .woodwinds where winds == .bansuri: return "the bansuri, a bamboo flute: ornamented lines around the melody that soar at the peak"
        case .choir where winds == .bansuri: return "the chorus: long sung refrains that answer the lead and lift the dhamaal"
        default: return i.job
        }
    }

    /// A few words for the player's card.
    public func short(_ i: Instrument) -> String {
        switch i {
        case .strings: return strings == .pizzicato ? "Nervous plucks" : "Driving ostinato"
        case .brass: return "Motif and swells"
        case .percussion:
            switch drums { case .janggu: return "Dance rhythms"; case .dhol: return "Dhamaal beat"; case .taiko: return "Taiko and toms" }
        case .synth: return bed == .drone ? "Held drone" : "Pulse and low hits"
        case .lowStrings: return "Low foundation"
        case .horns: return "Warm chords"
        case .woodwinds: return winds == .orchestral ? "High figures" : "Breathy answers"
        case .timpani: return "Rolls and hits"
        case .harp: return "Arpeggios"
        case .choir: return winds == .bansuri ? "Sung refrain" : "Big sung chords"
        case .piano:
            switch lead { case .gayageum: return "Pentatonic melody"; case .harmonium: return "Sung melody"; case .piano: return "Quiet motif" }
        }
    }

    /// General MIDI program for the MIDI export.
    public func program(_ i: Instrument) -> Int {
        switch i {
        case .strings where strings == .pizzicato: return 45
        case .piano where lead == .gayageum: return 107
        case .piano where lead == .harmonium: return 20
        case .synth where bed == .drone: return 89
        case .woodwinds where winds == .daegeum: return 77
        case .woodwinds where winds == .bansuri: return 72
        default: return i.program
        }
    }
}

/// A ready-made brief: everything the Maestro needs, filled in, one click away.
public struct OrchestraPreset: Hashable, Identifiable, Sendable {
    public var name: String
    public var line: String
    public var style: OrchestraStyle
    public var key: OrchestraKey
    public var bpm: Int
    public var bars: Int
    public var idea: String
    public var motif: [Int]
    public var id: String { name }

    public func brief() -> OrchestraBrief { OrchestraBrief(style: style, bpm: bpm, key: key, bars: bars, idea: idea, motif: motif) }

    public static let all: [OrchestraPreset] = [
        OrchestraPreset(name: "Blockbuster epic", line: "A slow build to one huge final stand", style: .epicHybrid, key: OrchestraKey(root: 2, minor: true), bpm: 100, bars: 96,
                        idea: "a hero rises against impossible odds, building to one huge final stand", motif: [1, 5, 4, 3]),
        OrchestraPreset(name: "Tense countdown", line: "Ticking drums, a low pulse, rising strings", style: .tenseBuild, key: OrchestraKey(root: 0, minor: true), bpm: 80, bars: 64,
                        idea: "a countdown to something that can't be stopped", motif: [1, 2, 1, 7]),
        OrchestraPreset(name: "K-drama ballad", line: "Piano and lush strings, a slow swell", style: .kDramaBallad, key: OrchestraKey(root: 2, minor: false), bpm: 72, bars: 64,
                        idea: "two people who never said it meet again in the rain", motif: [3, 2, 1, 5, 6, 5]),
        OrchestraPreset(name: "Korean thriller", line: "Nervous plucks and sudden hits", style: .koreanThriller, key: OrchestraKey(root: 4, minor: true), bpm: 96, bars: 64,
                        idea: "something is wrong in a quiet neighbourhood, and it comes closer", motif: [1, 2, 3, 2, 1, 7]),
        OrchestraPreset(name: "Gugak fusion", line: "Gayageum and janggu over strings", style: .gugakFusion, key: OrchestraKey(root: 9, minor: true), bpm: 84, bars: 64,
                        idea: "a mountain at dawn, an old song carried into the present", motif: [1, 3, 4, 5, 3]),
        OrchestraPreset(name: "Sufi epic", line: "Harmonium, dhol and strings, rising to ecstasy", style: .sufiEpic, key: OrchestraKey(root: 0, minor: true), bpm: 92, bars: 80,
                        idea: "a slow prayer that grows into an ecstatic, whirling climax", motif: [1, 2, 3, 5, 4, 3]),
    ]

    /// Gugak melodies live on a five-note scale; notes of the key outside it move to the nearest one.
    public static func pentatonic(_ midi: Int, _ key: OrchestraKey) -> Int {
        let steps = key.minor ? [0, 3, 5, 7, 10] : [0, 2, 4, 7, 9]
        let pc = ((midi - key.root) % 12 + 12) % 12
        func dist(_ s: Int) -> Int { min(abs(s - pc), 12 - abs(s - pc)) }
        let best = steps.min { dist($0) < dist($1) } ?? 0
        var d = best - pc
        if d > 6 { d -= 12 }
        if d < -6 { d += 12 }
        return midi + d
    }
}
