using Booth.Core.Music;

namespace Booth.Core.Composer;

/// Writes the guide tune: a simple, singable melody over the chords, in the singer's range, so someone who has never
/// written a tune has one to hum, change and put their own words to. It is a starting point, not the song's melody.
///
/// The rules a topline writer uses, kept small: chord notes on the strong beats and scale steps between them, verses low
/// and talky with a breath every two bars, the chorus higher with longer notes and the same hook every time it comes
/// round, a pre-chorus that climbs, and every phrase coming home on a note of its chord. The same composition always
/// gets the same tune; `variant` gives another one.
public static class GuideMelody
{
    enum Role { Verse, Pre, Chorus, Bridge }

    // (beat, length) in one bar of 4/4. "End" bars finish a phrase with a held note and room to breathe.
    static readonly (double Beat, double Length)[][] VerseBars =
    [
        [(1, .5), (1.5, .5), (2, .5), (2.5, .5), (3, 1)],
        [(1.5, .5), (2, .5), (2.5, .5), (3, .5), (3.5, 1)],
        [(1, .75), (1.75, .25), (2, .5), (2.5, .5), (3, .5), (3.5, .5), (4, .5)],
        [(1, .5), (1.5, .5), (2, .5), (2.5, 1), (3.5, .5), (4, .5)],
    ];
    static readonly (double, double)[][] VerseEnds = [[(1, .5), (1.5, .5), (2, 2)], [(1, 1), (2, .5), (2.5, 1.5)]];
    static readonly (double, double)[][] PreBars = [[(1, .5), (1.5, .5), (2, .5), (2.5, .5), (3, .5), (3.5, .5), (4, .5)], [(1, 1), (2, 1), (3, 1), (4, .5)]];
    static readonly (double, double)[][] PreEnds = [[(1, 1), (2, 1.5)], [(1, .5), (1.5, .5), (2, 1.5)]];
    static readonly (double, double)[][] ChorusBars =
    [
        [(1, 1), (2, .5), (2.5, 1.5)],
        [(1, .5), (1.5, .5), (2, 1), (3, .5), (3.5, .5), (4, .5)],
        [(1.5, .5), (2, .5), (2.5, .5), (3, 1.5)],
        [(1, 1.5), (2.5, .5), (3, 1), (4, .5)],
    ];
    static readonly (double, double)[][] ChorusEnds = [[(1, 1.5), (2.5, .5), (3, 1.75)], [(1, .5), (1.5, .5), (2, 2.75)]];
    static readonly (double, double)[][] BridgeBars = [[(1, 1.5), (2.5, .5), (3, 1)], [(2, .5), (2.5, .5), (3, .5), (3.5, 1)]];
    static readonly (double, double)[][] BridgeEnds = [[(1, 3)], [(1, 1), (2, 2)]];

    public static List<NoteEvent> Write(Arrangement a, int low, int high, int variant = 0)
    {
        if (high - low < 7) high = low + 7;
        var chords = a.ChordPerBar;
        var scale = Scale(a.Key);
        var output = new List<NoteEvent>();
        var tonic = a.Key.Root;
        foreach (var sec in a.Sections)
        {
            if (sec.Kind is SectionKind.Intro or SectionKind.Outro) continue;
            var role = sec.Kind switch
            {
                SectionKind.Chorus => Role.Chorus,
                SectionKind.Bridge => Role.Bridge,
                _ => ComposerForms.IsPreChorus(sec) ? Role.Pre : Role.Verse,
            };
            var prev = (int)Math.Round(low + (high - low) * Contour(role, 0));
            for (var start = 0; start < sec.Bars; start += 4)
            {
                var length = Math.Min(4, sec.Bars - start);
                var phrase = start / 4;
                // Phrases alternate A and B, so a long section repeats its first phrase, and every chorus has the same hook.
                var seed = (int)role * 1000 + (phrase % 2) * 97 + variant * 7919;
                var lastPhrase = start + length >= sec.Bars;
                for (var b = 0; b < length; b++)
                {
                    var bar = sec.StartBar + start + b;
                    if (bar - 1 >= chords.Length) break;
                    var chord = chords[bar - 1];
                    var tones = chord.Quality.Intervals().Select(i => (chord.RootIn(a.Key) + i) % 12).ToHashSet();
                    var ending = role == Role.Verse ? b % 2 == 1 || b == length - 1 : b == length - 1;
                    var rhythm = Rhythm(role, ending, seed + b * 13);
                    for (var k = 0; k < rhythm.Length; k++)
                    {
                        var (beat, len) = rhythm[k];
                        var x = (b + (beat - 1) / 4) / Math.Max(1, length);
                        var target = low + (high - low) * Contour(role, x) + Arranger.Jitter(seed + b * 31 + k * 7, 1.5);
                        var strong = beat == Math.Floor(beat) && (beat is 1 or 3 || len >= 1);
                        var last = ending && k == rhythm.Length - 1;
                        var note = Pick(target, prev, low, high, last && lastPhrase && role == Role.Chorus ? [tonic] : strong || last ? tones : scale, seed + b * 5 + k);
                        var vel = (role == Role.Chorus ? 100 : role == Role.Verse ? 86 : 92) + (strong ? 6 : 0);
                        var sounding = Math.Min(len * 0.92, 4.98 - beat);
                        output.Add(new NoteEvent(bar, beat, note, vel, Math.Max(0.12, sounding)));
                        prev = note;
                    }
                }
            }
        }
        return output;
    }

    static (double Beat, double Length)[] Rhythm(Role role, bool ending, int seed)
    {
        var (bars, ends) = role switch
        {
            Role.Chorus => (ChorusBars, ChorusEnds),
            Role.Pre => (PreBars, PreEnds),
            Role.Bridge => (BridgeBars, BridgeEnds),
            _ => (VerseBars, VerseEnds),
        };
        var from = ending ? ends : bars;
        var i = (int)Math.Floor((Arranger.Jitter(seed, 1) + 1) / 2 * from.Length);
        return from[Math.Clamp(i, 0, from.Length - 1)];
    }

    /// Where in the singer's range the tune sits (0 = lowest, 1 = highest) at a point of the phrase (0..1).
    static double Contour(Role role, double x) => role switch
    {
        Role.Verse => 0.28 + 0.14 * Math.Sin(Math.PI * x),
        Role.Pre => 0.38 + 0.3 * x,
        Role.Chorus => 0.58 + 0.3 * Math.Sin(Math.PI * Math.Min(1, x * 1.3)),
        _ => 0.5 + 0.18 * Math.Sin(2 * Math.PI * x),
    };

    /// The note nearest the target among the allowed pitch classes, without big leaps from the last one or the same note
    /// over and over.
    static int Pick(double target, int prev, int low, int high, IReadOnlyCollection<int> classes, int seed)
    {
        var best = -1;
        var bestScore = double.MaxValue;
        for (var n = low; n <= high; n++)
        {
            if (!classes.Contains(((n % 12) + 12) % 12)) continue;
            var leap = Math.Abs(n - prev);
            var score = Math.Abs(n - target) + 0.55 * leap + (leap > 7 ? 6 : 0) + (n == prev ? 1.2 : 0) + Arranger.Jitter(seed * 3 + n, 0.4);
            if (score < bestScore) { bestScore = score; best = n; }
        }
        return best < 0 ? Math.Clamp((int)Math.Round(target), low, high) : best;
    }

    /// The seven notes of the key (major, or natural minor), as pitch classes.
    public static HashSet<int> Scale(MusicalKey key)
    {
        int[] steps = key.Minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11];
        return steps.Select(s => (key.Root + s) % 12).ToHashSet();
    }
}
