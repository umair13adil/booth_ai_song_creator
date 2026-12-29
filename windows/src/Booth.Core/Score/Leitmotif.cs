using Booth.Core.Music;

namespace Booth.Core.Score;

/// A short tune that stands for the story or one of its characters, the way film composers tie a theme to a hero.
/// It is written as scale steps from the home note, so it can be played in any key and still be the same tune.
/// Two bars long; `Beats` are from 0 (the first beat of bar one) and `Lengths` in beats.
public sealed record Motif(string Name, int[] Steps, double[] Beats, double[] Lengths)
{
    public int Count => Steps.Length;

    public bool Equals(Motif? o) => o is not null && Name == o.Name && Steps.SequenceEqual(o.Steps) && Beats.SequenceEqual(o.Beats) && Lengths.SequenceEqual(o.Lengths);
    public override int GetHashCode() => HashCode.Combine(Name, Steps.Length);
}

/// What the theme part of a cue plays: the motif of the story or of the character the scene is about, and, for a
/// second motif, the one the chorus-like parts answer with.
public sealed record CueTheme
{
    public required Motif Lead { get; init; }
    /// Played in the lifted parts (the "chorus" of a cue) when set: the main theme comes back over a character's scene.
    public Motif? Answer { get; init; }
    /// The theme stays out of the first section, so a cue can open on the band alone.
    public bool WaitForIntro { get; init; } = true;
    /// Only the first phrase of every section: an underscore that hints at the theme rather than singing it.
    public bool Sparse { get; init; }
}

/// Writes motifs and plays them through a cue. Pure functions, tested.
public static class Leitmotif
{
    // Rhythms for two bars of 4/4: (start beat from 0, length).
    static readonly (double, double)[][] Rhythms =
    [
        [(0, 1.5), (1.5, .5), (2, 1), (3, 1), (4, 3)],                       // long, short, two steps, a held note
        [(0, 1), (1, 1), (2, 2), (4, 1.5), (5.5, .5), (6, 2)],                // a march
        [(0, .5), (.5, .5), (1, 2), (3, 1), (4, 1), (5, 3)],                  // a pickup into a long note
        [(0, 2), (2, 1), (3, 1), (4, 4)],                                     // a slow call
        [(0, 1), (1, .5), (1.5, .5), (2, 1), (3, 1), (4, 1), (5, 1), (6, 2)], // a dance
        [(0, 3), (3, 1), (4, 2), (6, 2)],                                     // a hymn
    ];

    // Contours as scale steps from where the motif starts. Each goes somewhere and comes to rest.
    static readonly int[][] Shapes =
    [
        [0, 1, 2, 4, 2], [0, 4, 3, 2, 1, 0], [0, -1, 0, 4, 3, 2], [0, 2, 1, 3, 2, 4, 3, 2], [4, 2, 3, 1, 0], [0, 3, 2, 1],
        [0, 1, 4, 3], [2, 1, 0, -3, 0], [0, 5, 4, 2, 3], [0, 2, 4, 5, 4],
    ];

    static int Hash(string s)
    {
        unchecked
        {
            var h = (int)2166136261;
            foreach (var ch in s.ToLowerInvariant()) h = (h ^ ch) * 16777619;
            return h & int.MaxValue;
        }
    }

    /// The motif for a name: always the same for the same name, different for different names. `slow` picks the
    /// rhythms with long notes, for a sad or calm story.
    public static Motif For(string name, int variant = 0, bool slow = false)
    {
        var h = Hash(name) + variant * 7919;
        var rhythms = slow ? new[] { Rhythms[0], Rhythms[3], Rhythms[5] } : Rhythms;
        var rhythm = rhythms[h % rhythms.Length];
        var shape = Shapes[(h / 7) % Shapes.Length];
        var start = new[] { 0, 2, 4 }[(h / 61) % 3];   // starts on the home note, the third or the fifth
        var steps = new int[rhythm.Length];
        for (var i = 0; i < rhythm.Length; i++)
        {
            // A longer rhythm than shape repeats the shape's end; the last note always comes home to a chord note.
            var s = shape[Math.Min(i, shape.Length - 1)] + start;
            if (i == rhythm.Length - 1) s = Nearest(s, [0, 2, 4, 7, -3]);
            steps[i] = s;
        }
        return new Motif(name, steps, rhythm.Select(r => r.Item1).ToArray(), rhythm.Select(r => r.Item2).ToArray());
    }

    static int Nearest(int s, int[] options) => options.OrderBy(o => Math.Abs(o - s)).First();

    public static int[] Scale(MusicalKey key) => key.Minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11];

    /// The pitch (MIDI) of a scale step above `tonic` (a MIDI note on the home note).
    public static int Pitch(int tonic, int[] scale, int step)
    {
        var octave = (int)Math.Floor(step / 7.0);
        var degree = ((step % 7) + 7) % 7;
        return tonic + octave * 12 + scale[degree];
    }

    /// The motif's notes in a key with its home note at `tonic`, starting at `startBeats` from the top of the song.
    public static IEnumerable<NoteEvent> Notes(Motif m, MusicalKey key, int tonic, double startBeats, int velocity, int transposeSteps = 0)
    {
        var scale = Scale(key);
        for (var i = 0; i < m.Count; i++)
        {
            var at = startBeats + m.Beats[i];
            var bar = (int)Math.Floor(at / 4) + 1;
            var beat = at - (bar - 1) * 4 + 1;
            var accent = i == 0 || m.Lengths[i] >= 2 ? 10 : 0;
            yield return new NoteEvent(bar, beat, Pitch(tonic, scale, m.Steps[i] + transposeSteps), velocity + accent, m.Lengths[i] * 0.95);
        }
    }

    /// The home note to play a motif from, so that all of it sits in `low`..`high` (MIDI), as near the middle as it goes.
    public static int Tonic(Motif m, MusicalKey key, int low, int high)
    {
        var scale = Scale(key);
        var best = 60 + key.Root;
        var bestCost = double.MaxValue;
        for (var t = 24 + key.Root; t <= 96; t += 12)
        {
            var pitches = m.Steps.Select(s => Pitch(t, scale, s)).ToArray();
            var outside = pitches.Sum(p => p < low ? low - p : p > high ? p - high : 0);
            var centre = Math.Abs(pitches.Average() - (low + high) / 2.0);
            var cost = outside * 10 + centre;
            if (cost < bestCost) { bestCost = cost; best = t; }
        }
        return best;
    }

    /// The theme part of a cue: the motif at the start of every four-bar phrase of each section, with an answer (the
    /// same motif a step higher, or the answering motif in a lifted part) in the third bar. Intros, outros and very short
    /// sections stay quiet unless the cue is only that. The motif is placed in the key of the cue.
    public static List<NoteEvent> Write(Arrangement a, CueTheme theme, int low, int high)
    {
        var output = new List<NoteEvent>();
        var playable = a.Sections.Where(s => s.Kind is not (SectionKind.Intro or SectionKind.Outro) || a.Sections.Count <= 2).ToList();
        if (playable.Count == 0) playable = a.Sections.ToList();
        // A sting is too short for phrases: the motif plays once from its first bar and rings into the next.
        if (a.TotalBars <= 4)
        {
            var m = theme.Lead;
            var t = Tonic(m, a.Key, low, high);
            return Notes(m, a.Key, t, 0, 96).Where(n => n.StartBeats < a.TotalBars * 4.0).ToList();
        }
        var first = true;
        foreach (var sec in playable)
        {
            if (first && theme.WaitForIntro && sec.StartBar == 1 && playable.Count > 1 && sec.Kind != SectionKind.Chorus) { first = false; continue; }
            first = false;
            var motif = sec.IsBig && theme.Answer is { } ans ? ans : theme.Lead;
            var tonic = Tonic(motif, a.Key, low, high);
            var velocity = sec.IsBig ? 92 : 78;
            for (var start = 0; start + 2 <= sec.Bars; start += 4)
            {
                var beats = (sec.StartBar - 1 + start) * 4.0;
                output.AddRange(Notes(motif, a.Key, tonic, beats, velocity));
                if (theme.Sparse) break;
                if (start + 4 <= sec.Bars)
                {
                    // The answer: up a step in the first half of a section, home in the second, so it sounds like a phrase.
                    var lift = sec.IsBig ? 2 : start / 4 % 2 == 0 ? 1 : -1;
                    output.AddRange(Notes(motif, a.Key, tonic, beats + 8, velocity - 6, lift));
                }
            }
        }
        // Never above or below what the part may play.
        return output.Select(n => n.Note < low - 12 || n.Note > high + 12
            ? new NoteEvent(n.Bar, n.Beat, Math.Clamp(n.Note, low - 12, high + 12), n.Velocity, n.Length) : n).ToList();
    }
}
