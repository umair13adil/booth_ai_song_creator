using Booth.Core.Music;

namespace Booth.Core.Orchestra;

// What each part sounds like in a style, and the ready-made briefs. The players' jobs stay the same in every style
// (a driving part, a big low part, drums, a bed, a lead, and the rest of the orchestra), so the agents, the board and
// the controls don't change: only the sound and the name of some players do.

public enum StringsVoice { Bowed, Pizzicato }
public enum LeadVoice { Piano, Gayageum, Harmonium }
public enum DrumsVoice { Taiko, Janggu, Dhol }
public enum BedVoice { Pulse, Drone }
public enum WindsVoice { Orchestral, Daegeum, Bansuri }

/// The sounds a style plays its parts with.
public sealed record OrchestraPalette(StringsVoice Strings, LeadVoice Lead, DrumsVoice Drums, BedVoice Bed, WindsVoice Winds = WindsVoice.Orchestral)
{
    public static readonly OrchestraPalette Hybrid = new(StringsVoice.Bowed, LeadVoice.Piano, DrumsVoice.Taiko, BedVoice.Pulse);

    public static OrchestraPalette For(OrchestraStyle s) => s switch
    {
        OrchestraStyle.KDramaBallad => new(StringsVoice.Bowed, LeadVoice.Piano, DrumsVoice.Taiko, BedVoice.Drone),
        OrchestraStyle.KoreanThriller => new(StringsVoice.Pizzicato, LeadVoice.Piano, DrumsVoice.Taiko, BedVoice.Pulse),
        OrchestraStyle.GugakFusion => new(StringsVoice.Bowed, LeadVoice.Gayageum, DrumsVoice.Janggu, BedVoice.Drone, WindsVoice.Daegeum),
        OrchestraStyle.SufiEpic => new(StringsVoice.Bowed, LeadVoice.Harmonium, DrumsVoice.Dhol, BedVoice.Drone, WindsVoice.Bansuri),
        _ => Hybrid,
    };

    public string Title(Instrument i) => i switch
    {
        Instrument.Strings => Strings == StringsVoice.Pizzicato ? "Pizzicato strings" : "Strings",
        Instrument.Piano => Lead switch { LeadVoice.Gayageum => "Gayageum", LeadVoice.Harmonium => "Harmonium", _ => "Piano" },
        Instrument.Percussion => Drums switch { DrumsVoice.Janggu => "Janggu", DrumsVoice.Dhol => "Dhol", _ => "Percussion" },
        Instrument.Synth => Bed == BedVoice.Drone ? "Drone" : "Hybrid synth",
        Instrument.Woodwinds => Winds switch { WindsVoice.Daegeum => "Daegeum", WindsVoice.Bansuri => "Bansuri", _ => "Woodwinds" },
        Instrument.Choir when Winds == WindsVoice.Bansuri => "Chorus",
        _ => i.Title(),
    };

    /// What the player does, for its agent.
    public string Job(Instrument i) => i switch
    {
        Instrument.Strings when Strings == StringsVoice.Pizzicato => "nervous plucked strings: short, quiet repeated notes that tighten the tension",
        Instrument.Piano when Lead == LeadVoice.Gayageum => "the gayageum, a Korean plucked zither: the pentatonic melody, with bends at the end of long notes",
        Instrument.Piano when Lead == LeadVoice.Harmonium => "the harmonium: the devotional melody, long sung-like lines that rise with the energy",
        Instrument.Percussion when Drums == DrumsVoice.Janggu => "the janggu, the Korean hourglass drum: 1 is the deep kung side, 2 the sharp deok side, in flowing dance rhythms",
        Instrument.Percussion when Drums == DrumsVoice.Dhol => "the dhol: 1 is the deep dagga side, 2 the bright tilli side; steady at first, then driving and ecstatic",
        Instrument.Synth when Bed == BedVoice.Drone => "a warm drone: long held roots and fifths under everything, a slow change at most once a section",
        Instrument.Woodwinds when Winds == WindsVoice.Daegeum => "the daegeum, a Korean bamboo flute: breathy long notes with slow bends that answer the melody",
        Instrument.Woodwinds when Winds == WindsVoice.Bansuri => "the bansuri, a bamboo flute: ornamented lines around the melody that soar at the peak",
        Instrument.Choir when Winds == WindsVoice.Bansuri => "the chorus: long sung refrains that answer the lead and lift the dhamaal",
        _ => i.Job(),
    };

    public string Short(Instrument i) => i switch
    {
        Instrument.Strings => Strings == StringsVoice.Pizzicato ? "Nervous plucks" : "Driving ostinato",
        Instrument.Brass => "Motif and swells",
        Instrument.Percussion => Drums switch { DrumsVoice.Janggu => "Dance rhythms", DrumsVoice.Dhol => "Dhamaal beat", _ => "Taiko and toms" },
        Instrument.Synth => Bed == BedVoice.Drone ? "Held drone" : "Pulse and low hits",
        Instrument.LowStrings => "Low foundation",
        Instrument.Horns => "Warm chords",
        Instrument.Woodwinds => Winds == WindsVoice.Orchestral ? "High figures" : "Breathy answers",
        Instrument.Timpani => "Rolls and hits",
        Instrument.Harp => "Arpeggios",
        Instrument.Choir => Winds == WindsVoice.Bansuri ? "Sung refrain" : "Big sung chords",
        _ => Lead switch { LeadVoice.Gayageum => "Pentatonic melody", LeadVoice.Harmonium => "Sung melody", _ => "Quiet motif" },
    };

    /// General MIDI program for the MIDI export.
    public int Program(Instrument i) => i switch
    {
        Instrument.Strings when Strings == StringsVoice.Pizzicato => 45,
        Instrument.Piano when Lead == LeadVoice.Gayageum => 107,
        Instrument.Piano when Lead == LeadVoice.Harmonium => 20,
        Instrument.Synth when Bed == BedVoice.Drone => 89,
        Instrument.Woodwinds when Winds == WindsVoice.Daegeum => 77,
        Instrument.Woodwinds when Winds == WindsVoice.Bansuri => 72,
        _ => i.Program(),
    };
}

/// A ready-made brief: everything the Maestro needs, filled in, one click away.
public sealed record OrchestraPreset(string Name, string Line, OrchestraStyle Style, MusicalKey Key, int Bpm, int Bars, string Idea, int[] Motif)
{
    public OrchestraBrief Brief() => new() { Style = Style, Key = Key, Bpm = Bpm, Bars = Bars, Idea = Idea, Motif = Motif };

    public static readonly OrchestraPreset[] All =
    [
        new("Blockbuster epic", "A slow build to one huge final stand",
            OrchestraStyle.EpicHybrid, new(2, true), 100, 96,
            "a hero rises against impossible odds, building to one huge final stand", [1, 5, 4, 3]),
        new("Tense countdown", "Ticking drums, a low pulse, rising strings",
            OrchestraStyle.TenseBuild, new(0, true), 80, 64,
            "a countdown to something that can't be stopped", [1, 2, 1, 7]),
        new("K-drama ballad", "Piano and lush strings, a slow swell",
            OrchestraStyle.KDramaBallad, new(2, false), 72, 64,
            "two people who never said it meet again in the rain", [3, 2, 1, 5, 6, 5]),
        new("Korean thriller", "Nervous plucks and sudden hits",
            OrchestraStyle.KoreanThriller, new(4, true), 96, 64,
            "something is wrong in a quiet neighbourhood, and it comes closer", [1, 2, 3, 2, 1, 7]),
        new("Gugak fusion", "Gayageum and janggu over strings",
            OrchestraStyle.GugakFusion, new(9, true), 84, 64,
            "a mountain at dawn, an old song carried into the present", [1, 3, 4, 5, 3]),
        new("Sufi epic", "Harmonium, dhol and strings, rising to ecstasy",
            OrchestraStyle.SufiEpic, new(0, true), 92, 80,
            "a slow prayer that grows into an ecstatic, whirling climax", [1, 2, 3, 5, 4, 3]),
    ];

    /// Gugak melodies live on a five-note scale; notes of the key outside it move to the nearest one.
    public static int Pentatonic(int midi, MusicalKey key)
    {
        int[] steps = key.Minor ? [0, 3, 5, 7, 10] : [0, 2, 4, 7, 9];
        var pc = ((midi - key.Root) % 12 + 12) % 12;
        var best = steps.MinBy(s => Math.Min(Math.Abs(s - pc), 12 - Math.Abs(s - pc)));
        var d = best - pc;
        if (d > 6) d -= 12;
        if (d < -6) d += 12;
        return midi + d;
    }
}
