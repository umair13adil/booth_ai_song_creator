import BoothOrchestra
import SwiftUI

/// Colours and pictures for the players, the same on the stage, in the live waveform and in a short.
enum OrchestraLook {
    static func hex(_ i: Instrument) -> UInt32 {
        switch i {
        case .strings: return 0xB9A8FF        // lilac
        case .brass: return 0xE8C27A
        case .percussion: return 0xFF6A3D     // coral
        case .synth: return 0x7FB2FF          // blue
        case .lowStrings: return 0x8E7CE0
        case .horns: return 0xF0A35E
        case .woodwinds: return 0x8FE3D0
        case .timpani: return 0xD98C6A
        case .harp: return 0xF2DC8E
        case .choir: return 0xE7DDF7
        case .piano: return 0x7EE0A8          // mint
        }
    }

    static func color(_ i: Instrument) -> Color { Color(hex: hex(i)) }

    static func cgColor(_ i: Instrument, alpha: CGFloat = 1) -> CGColor {
        let h = hex(i)
        return CGColor(srgbRed: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: alpha)
    }

    /// An SF Symbol for each player.
    static func symbol(_ i: Instrument) -> String {
        switch i {
        case .strings: return "guitars.fill"
        case .brass: return "megaphone.fill"
        case .percussion: return "circle.hexagongrid.fill"
        case .synth: return "waveform.path"
        case .lowStrings: return "guitars"
        case .horns: return "horn.blast.fill"
        case .woodwinds: return "wind"
        case .timpani: return "cylinder.fill"
        case .harp: return "music.quarternote.3"
        case .choir: return "person.3.fill"
        case .piano: return "pianokeys"
        }
    }
}

extension Cue {
    var name: String {
        switch self {
        case .enter: return "Enter"
        case .rest: return "Rest"
        case .takeMotif: return "Take the motif"
        case .swell: return "Swell"
        case .accent: return "Accent"
        }
    }

    var landed: String {
        switch self {
        case .enter: return "In ✓"
        case .rest: return "Resting ✓"
        case .takeMotif: return "Has the motif ✓"
        case .swell: return "Swelling ✓"
        case .accent: return "Hit ✓"
        }
    }

    var tip: String {
        switch self {
        case .enter: return "Enter: bring this player in now"
        case .rest: return "Rest: let this player drop out"
        case .takeMotif: return "Motif: hand the main theme to this player"
        case .swell: return "Swell: grow louder over four bars"
        case .accent: return "Accent: a big hit on the next downbeat"
        }
    }

    var symbol: String {
        switch self {
        case .enter: return "arrow.up.right"
        case .rest: return "pause"
        case .takeMotif: return "music.note"
        case .swell: return "chevron.left.2"
        case .accent: return "bolt.fill"
        }
    }
}
