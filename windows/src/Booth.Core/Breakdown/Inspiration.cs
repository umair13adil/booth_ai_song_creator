using System.Text.Json.Serialization;
using Booth.Core.Ideas;
using Booth.Core.Model;
using Booth.Core.Music;

namespace Booth.Core.Breakdown;

/// How far the new instrumental moves from the track that inspired it.
[JsonConverter(typeof(JsonStringEnumConverter))]
public enum InspirationDistance
{
    /// Its tempo, key, shape and groove, in the style it sounds like.
    Close,
    /// Its tempo, key and shape, in a neighbouring style.
    Twist,
    /// Half or double time and the other side of the key: how a DJ flips a record.
    Flip,
}

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum InspirationLength { Full, Short }

public static class InspirationInfo
{
    public static string Title(this InspirationDistance d) => d switch
    {
        InspirationDistance.Close => "Close to its vibe",
        InspirationDistance.Twist => "Same shape, new style",
        _ => "Flip it",
    };

    public static string About(this InspirationDistance d) => d switch
    {
        InspirationDistance.Close => "Same tempo, key, parts and groove, played by Booth's own band.",
        InspirationDistance.Twist => "Same tempo, key and parts, in a style next door.",
        _ => "Half or double time, and the brighter or darker side of the key.",
    };

    public static string Title(this InspirationLength l) => l == InspirationLength.Full ? "As long as the track" : "Shorter: up to the first big part";
}

public sealed record InspirationChoice
{
    public InspirationDistance Distance { get; init; } = InspirationDistance.Close;
    /// Null: Booth picks from what it heard.
    public Genre? Genre { get; init; }
    public InspirationLength Length { get; init; } = InspirationLength.Full;
}

/// A lane of the new band, before it is a song's.
public sealed record PlannedLane(LaneRole Role, string Sound, double LevelDb);

/// A new instrumental, worked out from a track's profile. It takes the track's measurements (tempo, key, the length and
/// energy of each part, the feel of its drums) and nothing it plays: the chords come from Booth's own progressions,
/// every note from Booth's arranger, and no audio of the track goes into it.
public sealed record InspirationPlan
{
    public required Arrangement Arrangement { get; init; }
    public required List<PlannedLane> Lanes { get; init; }
    public required string Title { get; init; }
    /// What came from the track.
    public required List<string> Taken { get; init; }
    /// What is Booth's own.
    public required List<string> Own { get; init; }

    public static InspirationPlan From(TrackProfile t, InspirationChoice choice)
    {
        var key = t.Key ?? new MusicalKey(9, true);
        var bpm = t.Bpm;
        var scale = 1.0;
        if (choice.Distance == InspirationDistance.Flip)
        {
            scale = bpm >= 110 ? 0.5 : 2;
            if (bpm * scale < 55 || bpm * scale > 180) scale = 1;
            key = key.Minor ? new MusicalKey((key.Root + 3) % 12, false) : new MusicalKey((key.Root + 9) % 12, true);
        }
        bpm *= scale;
        var genre = choice.Genre ?? PickGenre(t, choice.Distance, bpm);
        bpm = FitTempo(bpm, genre);
        var recipe = genre.Recipe();

        var drums = DrumsFor(t.Groove, genre, choice.Distance);
        var (swing, feel) = IdeaRules.Timing(drums);
        if (choice.Distance == InspirationDistance.Close && t.Groove.Swing > 0.15) swing = Math.Clamp(t.Groove.Swing, 0, 1);

        var sections = SectionsFor(t, scale);
        if (choice.Length == InspirationLength.Short) sections = Shorter(sections, 240.0 / bpm);
        var choruses = t.Sections.Where(s => s.Part is TrackPart.Chorus or TrackPart.Drop).ToList();
        var verses = t.Sections.Where(s => s.Part == TrackPart.Verse).ToList();
        var chorusEnergy = choruses.Count > 0 ? choruses.Average(s => s.Energy) : 1;
        var verseEnergy = verses.Count > 0 ? verses.Average(s => s.Energy) : chorusEnergy;
        var seed = t.Name.Aggregate(17, (h, c) => unchecked(h * 31 + c)) & 0x7fffffff;

        var a = Arrangement.For(genre, key, (int)Math.Round(bpm)) with
        {
            Tempo = Math.Round(bpm * 100) / 100,
            Sections = sections,
            DrumStyle = drums,
            Kit = choice.Distance == InspirationDistance.Flip ? recipe.OtherKit : recipe.Kit,
            Swing = swing,
            Feel = feel,
            Fills = t.Groove.Busyness >= 2.5 ? 0.55 : 0.3,
            ProgressionVariant = (seed + (int)choice.Distance) % Progressions.VariantCount,
            ChorusLift = chorusEnergy - verseEnergy >= 0.3,
            Stripped = verses.Count > 0 && verseEnergy < 0.55 * chorusEnergy && verses.All(v => !v.Drums),
            Strings = t.Layers.Music >= 0.55 && t.Groove.Busyness < 3,
            PadThroughout = t.Layers.Drums < 0.15,
            HeldKeys = t.Layers.Drums < 0.12 && t.BarsPerChord >= 2,
        };

        var lanes = new List<PlannedLane>
        {
            new(LaneRole.Keys, recipe.KeysSound, -6),
            new(LaneRole.Bass, "Warm sub", t.Layers.Bass >= 0.3 ? -5 : -7),
            new(LaneRole.Drums, a.Kit.Name(), t.Layers.Drums >= 0.35 ? -4 : -6),
        };
        if (a.Strings) lanes.Add(new(LaneRole.Pad, "Soft strings", -12));

        var shape = string.Join(" · ", sections.Select(s => $"{s.Name} {s.Bars}"));
        var taken = new List<string>
        {
            scale == 1 ? $"Tempo: {Math.Round(t.Bpm)} BPM" : $"Tempo: {Math.Round(t.Bpm)} BPM, felt at {Math.Round(bpm)}",
            choice.Distance == InspirationDistance.Flip && t.Key is { } from ? $"Key: {key.LongName}, the other side of {from.LongName}" : $"Key: {key.LongName}" + (t.Key is null ? " (Booth couldn't hear one, so it chose)" : ""),
            $"Shape in bars: {shape}",
            "Energy: the same quiet and loud parts, in the same places",
        };
        if (choice.Distance == InspirationDistance.Close) taken.Add($"Groove: {t.Groove.Summary}");
        var own = new List<string>
        {
            $"Style: {genre.Title()}" + (choice.Genre is null ? (t.Styles.FirstOrDefault(s => s.Genre == genre) is { } g ? $" ({char.ToLowerInvariant(g.Why[0]) + g.Why[1..]})" : "") : ""),
            $"Chords: Booth's own {(genre == Genre.Rnb ? "R&B" : genre.Title().ToLowerInvariant())} progressions in {key.Name}, not the track's",
            "Melody and sounds: none from the track. Booth's band writes every note.",
        };
        return new InspirationPlan
        {
            Arrangement = a,
            Lanes = lanes,
            Title = $"Inspired by {Shorten(t.Name)}",
            Taken = taken,
            Own = own,
        };
    }

    static string Shorten(string name) => name.Length <= 40 ? name : name[..38].TrimEnd() + "…";

    static Genre PickGenre(TrackProfile t, InspirationDistance d, double bpm)
    {
        var best = t.BestStyle?.Genre ?? Genre.Pop;
        if (d == InspirationDistance.Close) return best;
        var others = t.Styles.Skip(1).Select(s => s.Genre).Concat(best.Recipe().Neighbours).Where(g => g != best).Distinct().ToList();
        if (d == InspirationDistance.Twist) return others.FirstOrDefault(g => best.Recipe().Neighbours.Contains(g), others.FirstOrDefault(best));
        // A flip moves the tempo, so it goes to a style that lives there.
        return others.Concat(GenreInfo.All).FirstOrDefault(g => g != best && InRange(bpm, g), others.FirstOrDefault(best));
    }

    static bool InRange(double bpm, Genre g)
    {
        var r = g.Recipe();
        bool In(double b) => b >= r.Tempo.Low && b <= r.Tempo.High;
        return In(bpm) || (r.TwoSpeeds && (In(bpm * 2) || In(bpm / 2)));
    }

    /// A style with two speeds keeps the count it is written at (trap at 140, not 70).
    static double FitTempo(double bpm, Genre g)
    {
        var r = g.Recipe();
        if (r.TwoSpeeds && bpm < r.Tempo.Low && bpm * 2 <= r.Tempo.High + 10) bpm *= 2;
        return Math.Clamp(bpm, 50, 200);
    }

    static DrumStyle DrumsFor(TrackGroove g, Genre genre, InspirationDistance d)
    {
        var fits = genre.Recipe().Grooves;
        DrumStyle? heard = g.FourOnTheFloor ? DrumStyle.FourFloor : g.HalfTime ? DrumStyle.Halftime
            : g.Swing >= 0.5 ? DrumStyle.Swing : g.HatsPerBeat >= 3 ? DrumStyle.Busy : null;
        if (d != InspirationDistance.Flip && heard is { } h && fits.Contains(h)) return h;
        if (d == InspirationDistance.Flip) return fits.FirstOrDefault(s => s != genre.DefaultDrums() && s != heard, genre.DefaultDrums());
        return genre.DefaultDrums();
    }

    /// The track's parts as the band's song form. `scale` is the tempo change: at half time each part has half the bars,
    /// so it lasts as long as before.
    static List<Section> SectionsFor(TrackProfile t, double scale)
    {
        var output = new List<Section>();
        var bar = 1;
        foreach (var s in t.Sections)
        {
            var bars = scale == 1 ? s.Bars : Math.Max(2, (int)Math.Round(s.Bars * scale / 2) * 2);
            var cues = s.Part switch
            {
                TrackPart.Intro => new SectionCues { DrumsFromBar = s.Drums ? 1 : null, BassFromBar = s.Bass ? 1 : null },
                TrackPart.Build => new SectionCues { SparseDrumBars = bars / 2, DrumsFromBar = s.Drums ? null : bars / 2 + 1 },
                TrackPart.Breakdown => new SectionCues { DrumsFromBar = s.Drums ? null : bars + 1, BassFromBar = s.Bass ? null : bars + 1 },
                _ when !s.Drums || !s.Bass => new SectionCues { DrumsFromBar = s.Drums ? null : bars + 1, BassFromBar = s.Bass ? null : bars + 1 },
                _ => null,
            };
            if (cues is { DrumsFromBar: null, BassFromBar: null, SparseDrumBars: 0 }) cues = null;
            output.Add(new Section(s.Name, bar, bars, s.Part.Kind(), cues));
            bar += bars;
        }
        return output.Count > 0 ? output : SongForm.Standard();
    }

    /// The intro, everything up to the first big part (and the next one too while it is still short), and a short outro.
    static List<Section> Shorter(List<Section> sections, double barSeconds)
    {
        var keep = new List<Section>();
        var seconds = 0.0;
        foreach (var s in sections)
        {
            if (s.Kind == SectionKind.Outro) break;
            var bars = s.Kind == SectionKind.Intro ? Math.Min(s.Bars, 4) : s.Bars;
            keep.Add(s with { Bars = bars });
            seconds += bars * barSeconds;
            if (s.Kind == SectionKind.Chorus && seconds >= 75) break;
        }
        var outro = sections.LastOrDefault(s => s.Kind == SectionKind.Outro);
        keep.Add(outro is null ? new Section("Outro", 1, 4, SectionKind.Outro) : outro with { Bars = Math.Min(outro.Bars, 4) });
        var bar = 1;
        return keep.Select(s => { var placed = s with { StartBar = bar }; bar += s.Bars; return placed; }).ToList();
    }
}
