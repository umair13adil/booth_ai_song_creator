using System.Text.Json.Serialization;
using Booth.Core.Music;

namespace Booth.Core.Orchestra;

// Realtime Orchestra: a band of small AI agents, one per instrument, led by a Maestro.
//
// The agents never make sound. Each writes its next phrase (a few bars of rhythm and scale degrees) a phrase or two
// ahead onto a shared score board; OrchestraBand turns the board into sound on the audio clock. So a slow model
// makes the band repeat itself, never stop. This file holds the score: instruments, the Maestro's brief and plan,
// and the phrase format the agents write.

/// The players. The first five were the original band; the rest complete the orchestra. New players go at the end,
/// because saved numbers (meters, envelopes, MIDI channels) follow this order.
public enum Instrument { Strings, Brass, Percussion, Synth, Piano, LowStrings, Horns, Woodwinds, Timpani, Harp, Choir }

public static class InstrumentInfo
{
    public static readonly Instrument[] All = Enum.GetValues<Instrument>();

    /// The order the stage shows them in, roughly where they sit: winds and brass at the back, strings in front.
    public static readonly Instrument[] Stage =
    [
        Instrument.Woodwinds, Instrument.Horns, Instrument.Brass, Instrument.Timpani, Instrument.Percussion, Instrument.Choir,
        Instrument.Strings, Instrument.LowStrings, Instrument.Harp, Instrument.Piano, Instrument.Synth,
    ];

    public static string Title(this Instrument i) => i switch
    {
        Instrument.Strings => "Strings", Instrument.Brass => "Low brass", Instrument.Percussion => "Percussion",
        Instrument.Synth => "Hybrid synth", Instrument.LowStrings => "Cellos and basses", Instrument.Horns => "French horns",
        Instrument.Woodwinds => "Woodwinds", Instrument.Timpani => "Timpani", Instrument.Harp => "Harp", Instrument.Choir => "Choir",
        _ => "Piano",
    };

    /// Drums read their degrees as strokes, not notes.
    public static bool IsDrums(this Instrument i) => i == Instrument.Percussion;

    /// Lower-case id, as the agents and the JSON schemas spell it.
    public static string Id(this Instrument i) => i.ToString().ToLowerInvariant();

    public static Instrument? Parse(string? id) =>
        All.Cast<Instrument?>().FirstOrDefault(i => string.Equals(i!.Value.Id(), id?.Trim(), StringComparison.OrdinalIgnoreCase));

    /// What the instrument does in a cinematic hybrid score, for its agent and the stage.
    public static string Job(this Instrument i) => i switch
    {
        Instrument.Strings => "the driving ostinato: repeated 8th or 16th notes on chord tones, low strings, short and tight",
        Instrument.Brass => "the big low brass: states the main motif in long notes and swells into the climaxes",
        Instrument.Percussion => "taiko-style drums, toms and cymbal swells: the rhythm spine, fills at the end of a section",
        Instrument.Synth => "the hybrid synth: a pulsing bass under everything, and a huge low hit at the start of big sections",
        Instrument.LowStrings => "cellos and basses: the foundation, long bowed roots and fifths, and a driving low 8th-note pulse when the energy is high",
        Instrument.Horns => "French horns: warm, noble held chords and counter-lines, and the motif in unison at the heroic moments",
        Instrument.Woodwinds => "flutes and clarinets: light flowing figures and arpeggios high above the strings, short answers to the motif",
        Instrument.Timpani => "timpani: rolls and hits on the root and the fifth, a roll into each big section, silent when the music is quiet",
        Instrument.Harp => "the harp: rising arpeggios through the chord, a sweep into a new section, gentle colour when the band is soft",
        Instrument.Choir => "the choir: long sung chords that swell in the big moments, and the motif in slow notes at the climax",
        _ => "the exposed piano: quiet, simple statements of the motif when the band is soft",
    };

    /// MIDI range the instrument plays in; the checker keeps every note inside it.
    public static (int Low, int High) Range(this Instrument i) => i switch
    {
        Instrument.Strings => (36, 72),
        Instrument.Brass => (34, 67),
        Instrument.Synth => (24, 52),
        Instrument.Piano => (48, 88),
        Instrument.LowStrings => (28, 57),
        Instrument.Horns => (41, 72),
        Instrument.Woodwinds => (60, 93),
        Instrument.Timpani => (38, 55),
        Instrument.Harp => (36, 91),
        Instrument.Choir => (48, 79),
        _ => (0, 127),
    };

    /// The octave a phrase starts from when the agent doesn't say (C2 = octave 2 = MIDI 36).
    public static int HomeOctave(this Instrument i) => i switch
    {
        Instrument.Strings => 3, Instrument.Brass => 2, Instrument.Synth => 1, Instrument.Piano => 4,
        Instrument.Horns => 3, Instrument.Woodwinds => 5, Instrument.Harp => 3, Instrument.Choir => 4, _ => 2,
    };

    /// Most hits a bar may hold at full energy (16 steps a bar).
    public static int MaxHits(this Instrument i) => i switch
    {
        Instrument.Strings => 16, Instrument.Brass => 6, Instrument.Percussion => 12, Instrument.Synth => 16,
        Instrument.LowStrings => 8, Instrument.Horns => 6, Instrument.Woodwinds => 12, Instrument.Timpani => 16,
        Instrument.Harp => 16, Instrument.Choir => 4, _ => 8,
    };

    /// General MIDI program, for the MIDI export.
    public static int Program(this Instrument i) => i switch
    {
        Instrument.Strings => 48, Instrument.Brass => 57, Instrument.Synth => 38, Instrument.Piano => 0,
        Instrument.LowStrings => 42, Instrument.Horns => 60, Instrument.Woodwinds => 73, Instrument.Timpani => 47,
        Instrument.Harp => 46, Instrument.Choir => 52, _ => 116,
    };
}

/// Percussion reads a phrase's degrees as drums, not notes.
public static class Drums
{
    public const int TaikoLow = 1, TaikoHigh = 2, Toms = 3, Hit = 4, Swell = 5;
    public static int Midi(int degree, DrumsVoice voice = DrumsVoice.Taiko) => (degree, voice) switch
    {
        (Hit, _) => 39,
        (Swell, _) => 49,
        (TaikoLow, DrumsVoice.Janggu) => 60,
        (TaikoHigh or Toms, DrumsVoice.Janggu) => 61,
        (TaikoLow, DrumsVoice.Dhol) => 64,
        (TaikoHigh or Toms, DrumsVoice.Dhol) => 65,
        (TaikoHigh, _) => 36,
        (Toms, _) => 45,
        _ => 35,
    };
}

public enum OrchestraStyle { EpicHybrid, TenseBuild, HeroicRise, Elegy, KDramaBallad, KoreanThriller, GugakFusion, SufiEpic }

public static class OrchestraStyleInfo
{
    public static readonly OrchestraStyle[] All = Enum.GetValues<OrchestraStyle>();

    public static string Title(this OrchestraStyle s) => s switch
    {
        OrchestraStyle.EpicHybrid => "Epic hybrid", OrchestraStyle.TenseBuild => "Tense build",
        OrchestraStyle.HeroicRise => "Heroic rise", OrchestraStyle.Elegy => "Elegy",
        OrchestraStyle.KDramaBallad => "K-drama ballad", OrchestraStyle.KoreanThriller => "Korean thriller",
        OrchestraStyle.GugakFusion => "Gugak fusion", _ => "Sufi epic",
    };

    public static string Blurb(this OrchestraStyle s) => s switch
    {
        OrchestraStyle.EpicHybrid => "Driving strings, a brass motif, taiko drums and a synth pulse.",
        OrchestraStyle.TenseBuild => "One low held note, ticking drums and strings that keep rising.",
        OrchestraStyle.HeroicRise => "A major-key lift: brass leads and the drums arrive at the top.",
        OrchestraStyle.Elegy => "A lonely piano motif over long strings, with no drums.",
        OrchestraStyle.KDramaBallad => "A piano melody and lush strings that swell slowly, like a drama's theme.",
        OrchestraStyle.KoreanThriller => "Nervous plucked strings, a creeping piano and sudden hits.",
        OrchestraStyle.GugakFusion => "Gayageum and janggu on a five-note scale, over strings and a drone.",
        _ => "Harmonium, dhol and strings, from a slow prayer to an ecstatic dhamaal.",
    };

    /// How the style sounds, for the Maestro agent. A description of the style, never of anyone's pieces.
    public static string Sound(this OrchestraStyle s) => s switch
    {
        OrchestraStyle.EpicHybrid => "modern hybrid film score: relentless 16th-note string ostinatos, huge low brass, taiko drums, synth pulse bass, slow minor chord changes, builds in big steps",
        OrchestraStyle.TenseBuild => "suspense underscore: a pedal bass note, ticking percussion, strings rising a step at a time, very slow harmony, tension without release until the end",
        OrchestraStyle.HeroicRise => "heroic film score: major key with borrowed chords, brass fanfare motif, strings in 8ths, drums held back until the climax",
        OrchestraStyle.Elegy => "elegy: slow minor, solo piano motif, long string chords, no drums, soft synth bed",
        OrchestraStyle.KDramaBallad => "Korean drama ballad theme: major key, I V vi IV, a singable piano melody, lush legato strings swelling into the chorus, soft drums only at the peak",
        OrchestraStyle.KoreanThriller => "Korean thriller score: minor, nervous pizzicato strings, a creeping high piano figure, low pulses, silence broken by sudden full-band hits",
        OrchestraStyle.GugakFusion => "Korean gugak fusion: five-note scale, gayageum melody with bends, janggu dance rhythms, a drone, strings joining as it builds",
        _ => "Sufi devotional epic: slow free opening, harmonium melody, steady dhol that grows into an ecstatic dhamaal, strings lifting the climax",
    };

    public static int Bpm(this OrchestraStyle s) => s switch
    {
        OrchestraStyle.EpicHybrid => 100, OrchestraStyle.TenseBuild => 72, OrchestraStyle.HeroicRise => 112, OrchestraStyle.Elegy => 64,
        OrchestraStyle.KDramaBallad => 72, OrchestraStyle.KoreanThriller => 96, OrchestraStyle.GugakFusion => 84, _ => 92,
    };

    public static bool Minor(this OrchestraStyle s) => s is not (OrchestraStyle.HeroicRise or OrchestraStyle.KDramaBallad);
}

/// What the person, as the Maestro, decides before the band plays.
public sealed record OrchestraBrief
{
    public OrchestraStyle Style { get; init; } = OrchestraStyle.EpicHybrid;
    public int Bpm { get; init; } = OrchestraStyle.EpicHybrid.Bpm();
    public MusicalKey Key { get; init; } = new(2, true);        // D minor
    /// Rough length; the plan rounds it to whole phrases.
    public int Bars { get; init; } = 64;
    /// A few words on what the music is for ("a storm rolls in, then the hero stands").
    public string Idea { get; init; } = "";
    /// The main motif as scale degrees of the key (1 = tonic), or empty for the style's own.
    public int[] Motif { get; init; } = [];
    public Instrument[] Band { get; init; } = InstrumentInfo.All;

    public double BarSeconds => 240.0 / Math.Max(Bpm, 30);
    public OrchestraPalette Palette => OrchestraPalette.For(Style);
}

/// What an instrument does in a section.
public enum PartRole { Rest, Support, Lead }

/// One section of the Maestro's plan. Chords are one scale degree (1..7) per bar of the key's diatonic triads.
public sealed record PlanSection
{
    public string Name { get; init; } = "";
    public int Bars { get; init; } = 8;
    public int Energy { get; init; } = 5;          // 0..10
    public int[] Chords { get; init; } = [];        // one per bar
    public Dictionary<Instrument, PartRole> Roles { get; init; } = [];

    public PartRole RoleOf(Instrument i) => Roles.TryGetValue(i, out var r) ? r : PartRole.Support;
}

/// The Maestro's plan: the form of the whole piece.
public sealed record ScorePlan
{
    public OrchestraBrief Brief { get; init; } = new();
    public List<PlanSection> Sections { get; init; } = [];
    /// The motif as scale degrees of the key.
    public int[] Motif { get; init; } = [1, 5, 4, 3];
    public int TotalBars => Sections.Sum(s => s.Bars);

    /// The section that holds `bar` (1-based), and the bar's place in it.
    public (PlanSection Section, int Index, int BarInSection) At(int bar)
    {
        var b = Math.Max(1, bar);
        var start = 1;
        for (var i = 0; i < Sections.Count; i++)
        {
            if (b < start + Sections[i].Bars) return (Sections[i], i, b - start);
            start += Sections[i].Bars;
        }
        var last = Sections.Count - 1;
        return (Sections[last], last, Sections[last].Bars - 1);
    }

    public int StartBar(int sectionIndex) => 1 + Sections.Take(sectionIndex).Sum(s => s.Bars);

    /// The chord (scale degree 1..7) under `bar`.
    public int ChordAt(int bar)
    {
        var (s, _, i) = At(bar);
        return s.Chords.Length == 0 ? 1 : s.Chords[Math.Clamp(i, 0, s.Chords.Length - 1)];
    }
}

/// What one agent writes: its next few bars.
/// `Rhythm` has 16 steps a bar ('x' a note, 'X' an accent, '-' holds the note before, '.' rest; '|' between bars is ignored).
/// `Degrees` give each note's pitch as a scale degree counted from the chord's root (1 = root, 3 = third, 5 = fifth,
/// 8 = the root an octave up), so a part always fits the harmony. Percussion reads them as drums (see Drums).
public sealed record Phrase
{
    public int Bars { get; init; } = 4;
    public string Rhythm { get; init; } = "";
    public int[] Degrees { get; init; } = [];
    public int Octave { get; init; }
    public string Articulation { get; init; } = "normal";
    public double Dynamic { get; init; } = 0.7;
    public PhraseSignals Signals { get; init; } = new();
}

/// How an agent speaks to the rest of the band.
public sealed record PhraseSignals
{
    /// Hand the motif to this instrument after this phrase.
    [JsonPropertyName("offer_motif")] public string? OfferMotif { get; init; }
    /// Leave room: the partner named here may answer in the gaps.
    [JsonPropertyName("answer_me")] public string? AnswerMe { get; init; }
    /// -1, 0 or +1: this agent would like the energy to move.
    [JsonPropertyName("push_energy")] public int PushEnergy { get; init; }
}

/// Builds a plan from the brief without any AI: the form every style falls back on.
public static class RulePlanner
{
    public static ScorePlan Plan(OrchestraBrief brief)
    {
        var bars = Math.Clamp((int)Math.Round(brief.Bars / 8.0) * 8, 24, 256);
        var shape = Shape(brief.Style);
        var weights = shape.Sum(s => s.Weight);
        var lens = shape.Select(x => Math.Max(4, (int)Math.Round(bars * x.Weight / weights / 4.0) * 4)).ToArray();
        // Whatever rounding left over goes to (or comes from) the longest sections, so the piece is exactly `bars` long.
        var diff = bars - lens.Sum();
        foreach (var k in Enumerable.Range(0, lens.Length).OrderByDescending(k => shape[k].Weight).Cycle())
        {
            if (diff == 0) break;
            var step = Math.Sign(diff) * 4;
            if (lens[k] + step < 4) { if (lens.All(l => l <= 4)) break; continue; }
            lens[k] += step;
            diff -= step;
        }
        var sections = new List<PlanSection>();
        for (var i = 0; i < shape.Length; i++)
        {
            var (name, _, energy) = shape[i];
            sections.Add(new PlanSection
            {
                Name = name, Bars = lens[i], Energy = energy,
                Chords = Chords(brief.Style, i, lens[i]),
                Roles = Roles(brief.Style, energy, brief.Band),
            });
        }
        return new ScorePlan { Brief = brief, Sections = sections, Motif = brief.Motif.Length > 0 ? brief.Motif : DefaultMotif(brief.Style) };
    }

    static IEnumerable<T> Cycle<T>(this IEnumerable<T> items)
    {
        var list = items.ToList();
        for (var n = 0; n < 64 * Math.Max(1, list.Count); n++) yield return list[n % list.Count];
    }

    static (string Name, double Weight, int Energy)[] Shape(OrchestraStyle s) => s switch
    {
        OrchestraStyle.TenseBuild => [("Intro", 1, 2), ("Build", 2, 4), ("Rise", 2, 6), ("Peak", 1.5, 8), ("Release", 1, 3)],
        OrchestraStyle.HeroicRise => [("Intro", 1, 3), ("Theme", 2, 5), ("Rise", 1.5, 7), ("Triumph", 2, 9), ("Resolve", 1, 4)],
        OrchestraStyle.Elegy => [("Opening", 1, 1), ("Theme", 2, 3), ("Swell", 1.5, 5), ("Fade", 1, 2)],
        OrchestraStyle.KDramaBallad => [("Intro", 1, 1), ("Verse", 2, 3), ("Build", 1.5, 5), ("Chorus", 2, 7), ("Outro", 1, 2)],
        OrchestraStyle.KoreanThriller => [("Opening", 1, 2), ("Unease", 2, 4), ("Chase", 1.5, 8), ("Shock", 1, 10), ("Aftermath", 1, 3)],
        OrchestraStyle.GugakFusion => [("Dawn", 1, 2), ("Song", 2, 4), ("Dance", 2, 7), ("Peak", 1.5, 9), ("Return", 1, 3)],
        OrchestraStyle.SufiEpic => [("Alaap", 1.5, 1), ("Rise", 2, 4), ("Qawl", 2, 6), ("Dhamaal", 2, 9), ("Rest", 1, 3)],
        _ => [("Intro", 1, 2), ("Build", 2, 5), ("Rise", 1.5, 7), ("Climax", 2, 10), ("Resolve", 1, 3)],
    };

    static int[] Chords(OrchestraStyle s, int section, int bars)
    {
        int[] loop = s switch
        {
            // minor: i - VI - III - VII, the classic slow cinematic turn
            OrchestraStyle.EpicHybrid => section % 2 == 0 ? [1, 1, 6, 6, 3, 3, 7, 7] : [1, 6, 3, 7],
            OrchestraStyle.TenseBuild => [1, 1, 1, 1, 6, 6, 1, 1],
            OrchestraStyle.HeroicRise => section % 2 == 0 ? [1, 5, 6, 4] : [1, 1, 4, 4, 6, 6, 5, 5],
            OrchestraStyle.KDramaBallad => section % 2 == 0 ? [1, 1, 5, 5, 6, 6, 4, 4] : [4, 5, 3, 6, 2, 5, 1, 1],
            OrchestraStyle.KoreanThriller => section % 2 == 0 ? [1, 1, 1, 1, 6, 6, 5, 5] : [1, 2, 1, 5],
            OrchestraStyle.GugakFusion => section % 2 == 0 ? [1, 1, 1, 1, 4, 4, 1, 1] : [1, 1, 5, 5],
            OrchestraStyle.SufiEpic => [1, 1, 7, 7, 6, 6, 7, 7],
            _ => [1, 1, 6, 6, 4, 4, 5, 5],
        };
        return Enumerable.Range(0, bars).Select(i => loop[i % loop.Length]).ToArray();
    }

    /// Each player's usual part in a style at an energy: what a player does when the Maestro doesn't say.
    public static Dictionary<Instrument, PartRole> RolesFor(OrchestraStyle s, int energy, Instrument[] band) => Roles(s, energy, band);

    static Dictionary<Instrument, PartRole> Roles(OrchestraStyle s, int energy, Instrument[] band)
    {
        var r = new Dictionary<Instrument, PartRole>();
        foreach (var i in band)
            r[i] = (s, i) switch
            {
                // Ballad: the piano sings throughout, drums only at the top.
                (OrchestraStyle.KDramaBallad, Instrument.Piano) => PartRole.Lead,
                (OrchestraStyle.KDramaBallad, Instrument.Percussion) => energy >= 6 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.KDramaBallad, Instrument.Brass) => energy >= 7 ? PartRole.Support : PartRole.Rest,
                // Gugak and Sufi: the traditional lead carries the melody, strings join as it builds.
                (OrchestraStyle.GugakFusion or OrchestraStyle.SufiEpic, Instrument.Piano) => PartRole.Lead,
                (OrchestraStyle.GugakFusion or OrchestraStyle.SufiEpic, Instrument.Strings) => energy >= 4 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.GugakFusion or OrchestraStyle.SufiEpic, Instrument.Brass) => energy >= 7 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.GugakFusion or OrchestraStyle.SufiEpic, Instrument.Synth) => PartRole.Support,
                (OrchestraStyle.GugakFusion or OrchestraStyle.SufiEpic, Instrument.Woodwinds) => energy >= 2 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.GugakFusion or OrchestraStyle.SufiEpic, Instrument.LowStrings) => energy >= 4 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.GugakFusion or OrchestraStyle.SufiEpic, Instrument.Horns) => energy >= 7 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.GugakFusion or OrchestraStyle.SufiEpic, Instrument.Timpani) => energy >= 8 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.GugakFusion, Instrument.Harp) => energy is >= 3 and <= 6 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.SufiEpic, Instrument.Harp) => PartRole.Rest,
                (OrchestraStyle.SufiEpic, Instrument.Choir) => energy >= 5 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.KDramaBallad, Instrument.Harp) => PartRole.Support,
                (OrchestraStyle.KDramaBallad, Instrument.Horns) => energy >= 5 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.KDramaBallad, Instrument.Timpani) => energy >= 7 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.KDramaBallad, Instrument.Choir) => energy >= 7 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.HeroicRise, Instrument.Horns) => energy is >= 3 and <= 5 ? PartRole.Lead : energy >= 3 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.KoreanThriller, Instrument.Woodwinds) => energy <= 6 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.KoreanThriller, Instrument.Harp) => energy <= 5 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.KoreanThriller, Instrument.Horns) => energy >= 8 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.Elegy, Instrument.Timpani) => PartRole.Rest,
                (OrchestraStyle.Elegy, Instrument.Choir or Instrument.Horns) => energy >= 4 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.TenseBuild, Instrument.Timpani) => energy >= 5 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.TenseBuild, Instrument.Choir) => energy >= 7 ? PartRole.Support : PartRole.Rest,
                (OrchestraStyle.TenseBuild, Instrument.Woodwinds) => energy >= 4 ? PartRole.Support : PartRole.Rest,
                _ => Default(s, i, energy),
            };
        return r;
    }

    static PartRole Default(OrchestraStyle s, Instrument i, int energy) => i switch
            {
                Instrument.Piano => energy <= 4 ? PartRole.Lead : energy >= 8 ? PartRole.Rest : PartRole.Support,
                Instrument.Brass => energy >= 6 ? PartRole.Lead : energy >= 4 ? PartRole.Support : PartRole.Rest,
                Instrument.Percussion => s == OrchestraStyle.Elegy || energy <= 2 ? PartRole.Rest : PartRole.Support,
                Instrument.Synth => energy <= 1 ? PartRole.Rest : PartRole.Support,
                Instrument.LowStrings => PartRole.Support,
                Instrument.Horns => energy >= 4 ? PartRole.Support : PartRole.Rest,
                Instrument.Woodwinds => energy >= 2 ? PartRole.Support : PartRole.Rest,
                Instrument.Timpani => energy >= 6 ? PartRole.Support : PartRole.Rest,
                Instrument.Harp => energy <= 7 ? PartRole.Support : PartRole.Rest,
                Instrument.Choir => energy >= 8 ? PartRole.Support : PartRole.Rest,
                _ => PartRole.Support,
            };

    public static int[] DefaultMotif(OrchestraStyle s) => s switch
    {
        OrchestraStyle.HeroicRise => [1, 5, 6, 5, 8],
        OrchestraStyle.Elegy => [5, 4, 3, 2, 1],
        OrchestraStyle.TenseBuild => [1, 2, 1, 7],
        OrchestraStyle.KDramaBallad => [3, 2, 1, 5, 6, 5],
        OrchestraStyle.KoreanThriller => [1, 2, 3, 2, 1, 7],
        OrchestraStyle.GugakFusion => [1, 3, 4, 5, 3],
        OrchestraStyle.SufiEpic => [1, 2, 3, 5, 4, 3],
        _ => [1, 5, 4, 3],
    };
}
