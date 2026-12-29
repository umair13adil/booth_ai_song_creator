using Booth.Core.Music;

namespace Booth.Core.Breakdown;

/// What a DJ would tell a singer about a track after one listen: where the big moments are, how to mix it, what makes the
/// groove. Plain lines, from the profile alone.
public static class TrackNotes
{
    public static string Time(double s)
    {
        var t = Math.Max(0, (int)Math.Round(s));
        return $"{t / 60}:{t % 60:00}";
    }

    public static List<string> For(TrackProfile t)
    {
        var notes = new List<string>();
        var big = t.Sections.Where(s => s.Part is TrackPart.Chorus or TrackPart.Drop).ToList();
        if (big.Count > 0)
        {
            var first = big[0];
            var before = t.Sections.LastOrDefault(s => s.EndBar == first.StartBar);
            notes.Add($"The first {first.Part.Title().ToLowerInvariant()} lands at {Time(first.StartSeconds)}, bar {first.StartBar}"
                      + (before is { Part: TrackPart.Build } ? $", after a {before.Bars}-bar build-up." : "."));
            if (big.Count > 1) notes.Add($"It comes back {big.Count - 1} more time{(big.Count > 2 ? "s" : "")}, the last at {Time(big[^1].StartSeconds)}.");
        }
        foreach (var b in t.Sections.Where(s => s.Part == TrackPart.Breakdown))
            notes.Add($"At {Time(b.StartSeconds)} the track strips back for {b.Bars} bars{(b.Drums ? "" : " with no drums")}.");
        if (t.Sections.FirstOrDefault() is { Part: TrackPart.Intro } intro)
            notes.Add($"Mix in over the {intro.Bars}-bar intro{(intro.Drums ? ", which already has drums" : ", before the drums come in")}.");
        if (t.Sections.LastOrDefault() is { Part: TrackPart.Outro } outro)
            notes.Add($"Mix out over the {outro.Bars}-bar outro from {Time(outro.StartSeconds)}.");
        if (t.Key is { } k)
            notes.Add($"In {k.LongName} ({t.Camelot}). It mixes smoothly with " + string.Join(", ", TrackProfile.MixesWith(k).Select(m => $"{m.LongName} ({TrackProfile.CamelotCode(m)})")) + ".");
        notes.Add($"Groove: {t.Groove.Summary}.");
        var loudest = t.Layers.Drums >= t.Layers.Bass && t.Layers.Drums >= t.Layers.Music ? "the drums" : t.Layers.Bass >= t.Layers.Music ? "the bass" : "the chords and melody";
        notes.Add($"Most of the weight is in {loudest}: drums {Pct(t.Layers.Drums)}, bass {Pct(t.Layers.Bass)}, everything else {Pct(t.Layers.Music)}.");
        notes.Add(t.BarsPerChord >= 4 ? "The harmony barely moves: one chord holds for several bars, so the groove does the work."
            : t.BarsPerChord >= 2 ? $"The chords change about every {t.BarsPerChord:0.#} bars." : "The chords move every bar or faster.");
        if (t.TempoConfidence < 0.6) notes.Add($"The beat isn't fully steady, so {Math.Round(t.Bpm)} BPM is Booth's best guess. Half or double may feel right too.");
        return notes;
    }

    /// The parts in order, as a DJ would write them on the sleeve: "Intro 16 · Verse 16 · Build-up 8 · Drop 16".
    public static string Shape(TrackProfile t) => string.Join(" · ", t.Sections.Select(s => $"{s.Name} {s.Bars}"));

    static string Pct(double v) => $"{Math.Round(v * 100)}%";
}
