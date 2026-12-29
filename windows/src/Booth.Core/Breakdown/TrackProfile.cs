using System.Text.Json.Serialization;
using Booth.Core.Music;

namespace Booth.Core.Breakdown;

/// What a part of a finished track is, in the words a DJ uses. `Kind` is what Booth's band plays there.
[JsonConverter(typeof(JsonStringEnumConverter))]
public enum TrackPart { Intro, Verse, Build, Chorus, Drop, Breakdown, Bridge, Outro }

public static class TrackPartInfo
{
    public static string Title(this TrackPart p) => p switch
    {
        TrackPart.Build => "Build-up",
        _ => p.ToString(),
    };

    /// What it does in the track, in one line.
    public static string About(this TrackPart p) => p switch
    {
        TrackPart.Intro => "Eases in. A good place to mix in.",
        TrackPart.Verse => "The steady groove between the big moments.",
        TrackPart.Build => "Energy climbs to set up what comes next.",
        TrackPart.Chorus => "The biggest, fullest part. It comes back.",
        TrackPart.Drop => "The full beat and low end hit at once.",
        TrackPart.Breakdown => "The drums step back and the track breathes.",
        TrackPart.Bridge => "Something new before the last big part.",
        _ => "Winds down. A good place to mix out.",
    };

    public static SectionKind Kind(this TrackPart p) => p switch
    {
        TrackPart.Intro => SectionKind.Intro,
        TrackPart.Outro => SectionKind.Outro,
        TrackPart.Chorus or TrackPart.Drop => SectionKind.Chorus,
        TrackPart.Bridge => SectionKind.Bridge,
        _ => SectionKind.Verse,
    };
}

/// One part of the track, on its bar grid. Bars count from 1, like a song's.
public sealed record TrackSection
{
    public required TrackPart Part { get; init; }
    /// "Chorus 2".
    public required string Name { get; init; }
    public required int StartBar { get; init; }
    public required int Bars { get; init; }
    public required double StartSeconds { get; init; }
    public required double Seconds { get; init; }
    /// How loud and full it is against the rest of the track, 0..1.
    public required double Energy { get; init; }
    /// Parts that sound alike share a letter: A B A B C B.
    public required char Letter { get; init; }
    /// What plays in it.
    public bool Drums { get; init; }
    public bool Bass { get; init; }
    /// Energy climbs through it.
    public bool Rising { get; init; }
    [JsonIgnore] public int EndBar => StartBar + Bars;
}

/// How much of the track each layer carries, as shares that add up to 1.
public sealed record TrackLayers(double Drums, double Bass, double Music)
{
    public static readonly TrackLayers None = new(0, 0, 1);
}

/// What the drums do.
public sealed record TrackGroove
{
    /// A kick on every beat.
    public bool FourOnTheFloor { get; init; }
    /// The backbeat falls on beat 3, not on 2 and 4.
    public bool HalfTime { get; init; }
    /// Hi-hat notes per beat: 2 for eighths, 4 for sixteenths, more for rolls.
    public double HatsPerBeat { get; init; }
    /// How late the offbeats sit: 0 straight, 1 fully swung (triplet feel).
    public double Swing { get; init; }
    /// Hits per beat across the whole kit.
    public double Busyness { get; init; }

    [JsonIgnore]
    public string Summary
    {
        get
        {
            var parts = new List<string>();
            if (FourOnTheFloor) parts.Add("kick on every beat");
            else if (HalfTime) parts.Add("half-time backbeat");
            parts.Add(HatsPerBeat switch { >= 5 => "hi-hat rolls", >= 3 => "sixteenth hats", >= 1.5 => "eighth hats", > 0.5 => "quarter hats", _ => "few hats" });
            if (Swing >= 0.35) parts.Add("swung");
            return string.Join(", ", parts);
        }
    }
}

/// A style the track sounds like, and why Booth thinks so.
public sealed record StyleGuess(Genre Genre, double Score, string Why);

/// Everything Booth heard in a finished track. It describes the track and holds none of its audio or notes.
public sealed record TrackProfile
{
    public required string Name { get; init; }
    public required double Seconds { get; init; }
    public required double Bpm { get; init; }
    /// How sure Booth is of the tempo, 0..1.
    public required double TempoConfidence { get; init; }
    /// Where bar 1 starts, seconds.
    public required double FirstBar { get; init; }
    public required int Bars { get; init; }
    public MusicalKey? Key { get; init; }
    public required List<TrackSection> Sections { get; init; }
    public required TrackLayers Layers { get; init; }
    public required TrackGroove Groove { get; init; }
    /// 0 dark ... 1 bright.
    public required double Brightness { get; init; }
    /// How often the chords seem to change: about once per this many bars.
    public required double BarsPerChord { get; init; }
    /// Loudness of each bar, 0..1, for the energy curve.
    public required List<double> BarEnergy { get; init; }
    /// Best first.
    public required List<StyleGuess> Styles { get; init; }

    [JsonIgnore] public double BarSeconds => 240.0 / Bpm;
    [JsonIgnore] public StyleGuess? BestStyle => Styles.Count > 0 ? Styles[0] : null;
    /// The key in the Camelot wheel DJs mix by ("8A" is A minor).
    [JsonIgnore] public string? Camelot => Key is { } k ? CamelotCode(k) : null;

    public static string CamelotCode(MusicalKey k)
    {
        var major = k.Minor ? (k.Root + 3) % 12 : k.Root;
        return $"{(major * 7 % 12 + 7) % 12 + 1}{(k.Minor ? 'A' : 'B')}";
    }

    /// The keys a DJ would mix it with: the same number, one step either way on the wheel.
    public static IEnumerable<MusicalKey> MixesWith(MusicalKey k)
    {
        yield return k.Minor ? new MusicalKey((k.Root + 3) % 12, false) : new MusicalKey((k.Root + 9) % 12, true);
        yield return k with { Root = (k.Root + 7) % 12 };
        yield return k with { Root = (k.Root + 5) % 12 };
    }
}
