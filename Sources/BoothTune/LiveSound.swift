import Foundation

/// A second voice beside the singer's, made from the same breath: a few cents and milliseconds off for a double, whole
/// octaves or steps of the scale away for a harmony.
public struct LiveCopy: Hashable, Sendable {
    public var cents: Double, delayMs: Double, gain: Double, pan: Double
    public var octaves = 0, scaleSteps = 0
    public var size = 1.0
    public init(_ cents: Double, _ delayMs: Double, _ gain: Double, _ pan: Double, octaves: Int = 0, scaleSteps: Int = 0, size: Double = 1) {
        self.cents = cents; self.delayMs = delayMs; self.gain = gain; self.pan = pan; self.octaves = octaves; self.scaleSteps = scaleSteps; self.size = size
    }
}

/// How a live voice sounds. Every one is made from the singer's own voice with these numbers; none is modelled on a real person.
public struct LiveSound: Hashable, Sendable, Identifiable {
    public var name: String
    public var about: String
    /// Whole octaves only: anything else would take the singer out of the song's key.
    public var octaves = 0
    /// The size of the throat and mouth: above 1 is smaller and brighter, below 1 bigger and deeper. The note stays.
    public var size = 1.0
    public var air = 0.0, rasp = 0.0, ring = 0.0
    /// How strongly the voice is pulled to the notes, 0 to 1, until the singer moves the slider.
    public var tune = 0.0
    public var bodyDb = 0.0, presenceDb = 0.0, airDb = 0.0
    /// How much loud and soft words are evened out, 0 to 1.
    public var smooth = 0.35
    public var copies: [LiveCopy] = []
    public var echoMs = 330.0, echo = 0.0, roomSize = 0.5, room = 0.0
    public var id: String { name }

    public init(_ name: String, _ about: String, _ f: (inout LiveSound) -> Void = { _ in }) {
        self.name = name; self.about = about
        f(&self)
    }

    public static let voices: [LiveSound] = [
        LiveSound("My own voice", "Nothing changed. Turn up the tuning to sing with that alone."),
        LiveSound("Deeper", "A bigger, darker voice on the same notes.") { $0.size = 0.84; $0.bodyDb = 2.5; $0.airDb = -1 },
        LiveSound("Brighter", "A smaller, lighter voice on the same notes.") { $0.size = 1.17; $0.bodyDb = -2; $0.presenceDb = 1 },
        LiveSound("Airy", "Soft and breathy, close to the ear.") { $0.size = 1.04; $0.air = 0.6; $0.bodyDb = -4; $0.airDb = 4; $0.room = 0.1 },
        LiveSound("Raspy", "Rough at the edges, like after a long night.") { $0.size = 0.97; $0.rasp = 0.6; $0.presenceDb = 2 },
        LiveSound("Low voice", "An octave down, from a much bigger singer.") { $0.octaves = -1; $0.size = 0.8; $0.presenceDb = 2; $0.airDb = 2 },
        LiveSound("High voice", "An octave up, from a much smaller singer.") { $0.octaves = 1; $0.size = 1.2; $0.bodyDb = -1 },
        LiveSound("Robot", "Notes snap like steps, with a metal ring.") { $0.tune = 1; $0.ring = 0.55; $0.smooth = 0.7; $0.presenceDb = 2 },
    ]

    public static let styles: [LiveSound] = [
        LiveSound("Glossy pop", "Tight, bright and doubled on both sides.") {
            $0.tune = 0.8; $0.size = 1.02; $0.bodyDb = -2; $0.presenceDb = 2; $0.airDb = 4; $0.smooth = 0.7; $0.room = 0.16; $0.roomSize = 0.4; $0.echo = 0.1; $0.echoMs = 250
            $0.copies = [LiveCopy(-9, 17, 0.4, -0.8), LiveCopy(8, 24, 0.4, 0.8)]
        },
        LiveSound("Moody melodic rap", "Hard-tuned and dark, with a low shadow and long echoes.") {
            $0.tune = 0.95; $0.size = 0.96; $0.bodyDb = 2; $0.presenceDb = 1; $0.airDb = 1; $0.smooth = 0.75; $0.room = 0.2; $0.roomSize = 0.75; $0.echo = 0.3; $0.echoMs = 420
            $0.copies = [LiveCopy(0, 8, 0.28, 0, octaves: -1, size: 0.88)]
        },
        LiveSound("Dreamy R&B", "Breathy, warm and far away, with a harmony above.") {
            $0.tune = 0.45; $0.air = 0.25; $0.bodyDb = 1; $0.airDb = 3; $0.smooth = 0.6; $0.room = 0.42; $0.roomSize = 0.85; $0.echo = 0.14; $0.echoMs = 380
            $0.copies = [LiveCopy(5, 20, 0.3, 0.5, scaleSteps: 2), LiveCopy(-6, 14, 0.3, -0.6)]
        },
        LiveSound("Arena rock", "Rough and loud, bouncing off the back wall.") {
            $0.tune = 0.2; $0.rasp = 0.35; $0.presenceDb = 3; $0.smooth = 0.65; $0.room = 0.24; $0.roomSize = 0.8; $0.echo = 0.22; $0.echoMs = 120
            $0.copies = [LiveCopy(-7, 21, 0.25, 0.6)]
        },
    ]

    public static var all: [LiveSound] { voices + styles }
    public static func find(_ name: String?) -> LiveSound { all.first { $0.name == name } ?? voices[0] }
}

/// Everything the singer can set while singing. Never changed in place, so the sound thread can take a new one at any moment.
public struct LiveSettings: Hashable, Sendable {
    public var sound: LiveSound
    /// How far to go towards the sound, 0 (the singer's own voice) to 1. The tuning, echo and room have their own controls.
    public var amount = 1.0
    public var tune: Double
    /// Echo and room against how the sound comes, 0 to 2.
    public var space = 1.0
    public var key = TuneKey(root: 0, minor: false)
    /// The notes the voice may land on, twelve from C.
    public var notes: [Bool] = VoiceScale.all[VoiceScale.all.count - 1].from(0)

    public init(sound: LiveSound) { self.sound = sound; tune = sound.tune }

    /// How long the voice takes to be pulled over, in milliseconds.
    public var speedMs: Double { 220 * pow(1 - min(max(tune, 0), 1), 1.5) }
}
