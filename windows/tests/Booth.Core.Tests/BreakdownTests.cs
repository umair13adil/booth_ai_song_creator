using Booth.Core;
using Booth.Core.Audio;
using Booth.Core.Breakdown;
using Booth.Core.Model;
using Booth.Core.Music;

namespace Booth.Core.Tests;

/// A made-up house track, synthesised here, so every part of it is known: 120 BPM in A minor, a quiet 8-bar intro,
/// a 16-bar verse, an 8-bar build-up with no kick, a 16-bar drop, an 8-bar breakdown with no drums, a second drop and an
/// 8-bar outro.
static class TestTrack
{
    public const int Rate = 44100;
    public const double Bpm = 120;
    public static readonly (string Part, int Bars)[] Form =
        [("intro", 8), ("verse", 16), ("build", 8), ("drop", 16), ("breakdown", 8), ("drop", 16), ("outro", 8)];

    // A minor: Am Dm Am E.
    static readonly int[][] Chords = [[57, 60, 64], [62, 65, 69], [57, 60, 64], [56, 59, 64]];
    static readonly int[] Roots = [33, 38, 33, 28];

    static readonly Lazy<(AudioBuffer Mix, AudioBuffer Drums, AudioBuffer Music)> Made = new(() => Make());
    public static AudioBuffer Mix => Made.Value.Mix;
    public static AudioBuffer DrumsOnly => Made.Value.Drums;
    public static AudioBuffer MusicOnly => Made.Value.Music;
    static readonly Lazy<TrackProfile> Heard = new(() => TrackAnalyzer.Analyze(Mix, "Night Shift (club mix)"));
    public static TrackProfile Profile => Heard.Value;

    internal static double Hz(int midi) => 440 * Math.Pow(2, (midi - 69) / 12.0);

    static (AudioBuffer, AudioBuffer, AudioBuffer) Make()
    {
        var beat = 60 / Bpm;
        var bars = Form.Sum(f => f.Bars);
        var len = (int)((bars * 4 * beat + 1) * Rate);
        var drums = new float[len];
        var music = new float[len];
        var rng = new Random(7);
        var bar = 0;
        foreach (var (part, count) in Form)
        {
            for (var b = 0; b < count; b++, bar++)
            {
                var start = bar * 4 * beat;
                var chord = bar % 4;
                var rise = part == "build" ? 0.4 + 0.6 * b / (count - 1.0) : 1;
                var loud = part switch { "intro" or "outro" => 0.35, "breakdown" => 0.4, "verse" => 0.6, "build" => 0.55 * rise, _ => 1.0 };
                // Chords, held through the bar, brighter and louder in the drops.
                foreach (var n in Chords[chord])
                    Tone(music, start, 4 * beat, Hz(n), 0.07 * loud, part == "drop" ? 3 : 2);
                if (part == "drop")
                    foreach (var n in Chords[chord]) Tone(music, start, 4 * beat, Hz(n + 12), 0.035, 3);
                // Bass, one held root a bar, except in the intro, build-up and breakdown.
                if (part is "verse" or "drop" or "outro") Tone(music, start, 4 * beat, Hz(Roots[chord]), 0.22 * Math.Min(1, loud + 0.3), 1);
                if (part is "intro" or "breakdown") continue;
                for (var q = 0; q < 4; q++)
                {
                    var t = start + q * beat;
                    if (part != "build") Kick(drums, t, 0.8 * loud);
                    if (q is 1 or 3) Snare(drums, t, 0.3 * Math.Min(1, loud + 0.2), rng);
                    var hats = part is "drop" or "build" ? 4 : 2;
                    for (var h = 0; h < hats; h++) Hat(drums, t + h * beat / hats, 0.12 * rise * (part == "outro" ? 0.6 : 1), rng);
                }
            }
        }
        var mix = new float[len];
        for (var i = 0; i < len; i++) mix[i] = drums[i] + music[i];
        AudioBuffer Stereo(float[] x) => new(Rate, [x, (float[])x.Clone()]);
        return (Stereo(mix), Stereo(drums), Stereo(music));
    }

    internal static void Tone(float[] x, double at, double seconds, double hz, double amp, int harmonics)
    {
        int a = (int)(at * Rate), n = (int)(seconds * Rate);
        for (var i = 0; i < n && a + i < x.Length; i++)
        {
            var t = (double)i / Rate;
            var env = Math.Min(1, t / 0.01) * Math.Min(1, (seconds - t) / 0.02);
            double v = 0;
            for (var h = 1; h <= harmonics; h++) v += Math.Sin(2 * Math.PI * hz * h * t) / h;
            x[a + i] += (float)(amp * env * v);
        }
    }

    internal static void Kick(float[] x, double at, double amp)
    {
        int a = (int)(at * Rate);
        double phase = 0;
        for (var i = 0; i < Rate * 0.3 && a + i < x.Length; i++)
        {
            var t = (double)i / Rate;
            phase += 2 * Math.PI * (50 + 90 * Math.Exp(-t * 30)) / Rate;
            x[a + i] += (float)(amp * Math.Exp(-t * 12) * Math.Sin(phase));
        }
    }

    internal static void Snare(float[] x, double at, double amp, Random rng)
    {
        int a = (int)(at * Rate);
        var bp = Biquad.HighPass(Rate, 400);
        for (var i = 0; i < Rate * 0.18 && a + i < x.Length; i++)
        {
            var t = (double)i / Rate;
            x[a + i] += (float)(amp * Math.Exp(-t * 25) * (bp.Process((float)(rng.NextDouble() * 2 - 1)) + 0.5 * Math.Sin(2 * Math.PI * 190 * t)));
        }
    }

    internal static void Hat(float[] x, double at, double amp, Random rng)
    {
        int a = (int)(at * Rate);
        var hp = Biquad.HighPass(Rate, 7000);
        for (var i = 0; i < Rate * 0.04 && a + i < x.Length; i++)
        {
            var t = (double)i / Rate;
            x[a + i] += (float)(amp * Math.Exp(-t * 90) * hp.Process((float)(rng.NextDouble() * 2 - 1)));
        }
    }
}

/// A second made-up track, nothing like the first: 88 BPM lo-fi in D major, swung hats, the backbeat on beat 3 only,
/// verses and choruses, and short ends.
static class LofiTrack
{
    const int Rate = TestTrack.Rate;
    public const double Bpm = 88;
    static readonly (string Part, int Bars)[] Form = [("intro", 4), ("verse", 16), ("chorus", 16), ("verse", 16), ("chorus", 16), ("outro", 4)];
    // D major: D Bm G A.
    static readonly int[][] Chords = [[62, 66, 69], [59, 62, 66], [55, 59, 62], [57, 61, 64]];
    static readonly int[] Roots = [38, 35, 31, 33];
    static readonly Lazy<TrackProfile> Heard = new(() => TrackAnalyzer.Analyze(Make(), "Rainy Window"));
    public static TrackProfile Profile => Heard.Value;

    static AudioBuffer Make()
    {
        var beat = 60 / Bpm;
        var len = (int)((Form.Sum(f => f.Bars) * 4 * beat + 1) * Rate);
        var x = new float[len];
        var rng = new Random(3);
        var bar = 0;
        foreach (var (part, count) in Form)
            for (var b = 0; b < count; b++, bar++)
            {
                var start = bar * 4 * beat;
                var chord = (bar / 2) % 4;
                var loud = part switch { "chorus" => 1.0, "verse" => 0.55, _ => 0.3 };
                foreach (var n in Chords[chord]) TestTrack.Tone(x, start, 4 * beat, TestTrack.Hz(n), 0.06 * loud, part == "chorus" ? 3 : 2);
                if (part == "chorus") foreach (var n in Chords[chord]) TestTrack.Tone(x, start, 4 * beat, TestTrack.Hz(n + 12), 0.03, 2);
                if (part is "intro" or "outro") continue;
                TestTrack.Tone(x, start, 4 * beat, TestTrack.Hz(Roots[chord]), 0.2 * loud, 1);
                TestTrack.Kick(x, start, 0.7 * loud);
                TestTrack.Kick(x, start + 1.5 * beat, 0.5 * loud);
                TestTrack.Snare(x, start + 2 * beat, 0.35 * loud, rng);
                // Swung eighths: the offbeat a third of the way to the next beat late.
                for (var q = 0; q < 4; q++)
                {
                    TestTrack.Hat(x, start + q * beat, 0.1, rng);
                    TestTrack.Hat(x, start + (q + 2.0 / 3) * beat, 0.07, rng);
                }
            }
        return new AudioBuffer(Rate, [x, (float[])x.Clone()]);
    }
}

public class BreakdownTests
{
    static TrackProfile P => TestTrack.Profile;

    [Fact]
    public void HearsTheTempoBarsAndKey()
    {
        Assert.InRange(P.Bpm, 119, 121);
        Assert.InRange(P.Bars, 79, 81);
        Assert.InRange(P.FirstBar, -0.05, 0.1);
        Assert.Equal(new MusicalKey(9, true), P.Key);
        Assert.Equal("8A", P.Camelot);
    }

    [Fact]
    public void FindsTheParts()
    {
        var s = P.Sections;
        Assert.Equal(TrackPart.Intro, s[0].Part);
        Assert.Equal(TrackPart.Outro, s[^1].Part);
        // Each change in the track is found within a bar.
        int[] changes = [9, 25, 33, 49, 57, 73];
        foreach (var c in changes) Assert.Contains(s, x => Math.Abs(x.StartBar - c) <= 1);
        var drops = s.Where(x => x.Part == TrackPart.Drop).ToList();
        Assert.Equal(2, drops.Count);
        Assert.Equal(drops[0].Letter, drops[1].Letter);
        Assert.All(drops, d => Assert.True(d.Energy > 0.9));
        Assert.Contains(s, x => x.Part == TrackPart.Breakdown && !x.Drums);
        Assert.Contains(s, x => x.Part == TrackPart.Build && Math.Abs(x.StartBar - 25) <= 1);
        Assert.Equal("Drop 2", drops[1].Name);
    }

    [Fact]
    public void HearsTheGrooveAndStyle()
    {
        Assert.True(P.Groove.FourOnTheFloor);
        Assert.InRange(P.Groove.HatsPerBeat, 1.5, 5);
        Assert.Equal(Genre.House, P.BestStyle!.Genre);
        Assert.Contains("kick on every beat", P.BestStyle.Why);
        Assert.InRange(P.Layers.Drums + P.Layers.Bass + P.Layers.Music, 0.99, 1.01);
        Assert.True(P.Layers.Drums > 0.05);
        Assert.True(P.Layers.Bass > 0.05);
    }

    [Fact]
    public void WritesNotesADjWouldMake()
    {
        var notes = TrackNotes.For(P);
        Assert.Contains(notes, n => n.StartsWith("The first drop lands at 1:04, bar 33"));
        Assert.Contains(notes, n => n.Contains("8A") && n.Contains("C major (8B)"));
        Assert.Contains(notes, n => n.StartsWith("Mix in over the 8-bar intro"));
        Assert.StartsWith("Intro 8 · Verse 16 · Build-up 8 · Drop 16", TrackNotes.Shape(P));
    }

    [Fact]
    public void HearsADifferentKindOfTrack()
    {
        var p = LofiTrack.Profile;
        Assert.InRange(p.Bpm, 86.5, 89.5);
        Assert.Equal(new MusicalKey(2, false), p.Key);
        Assert.False(p.Groove.FourOnTheFloor);
        Assert.True(p.Groove.HalfTime);
        Assert.True(p.Groove.Swing > 0.3, $"swing {p.Groove.Swing}");
        Assert.Equal(TrackPart.Intro, p.Sections[0].Part);
        Assert.Equal(TrackPart.Outro, p.Sections[^1].Part);
        foreach (var c in new[] { 5, 21, 37, 53, 69 }) Assert.Contains(p.Sections, x => Math.Abs(x.StartBar - c) <= 1);
        Assert.Equal(2, p.Sections.Count(x => x.Part == TrackPart.Chorus));
        Assert.Contains(p.Styles.Take(3), g => g.Genre is Genre.Lofi or Genre.HipHop or Genre.Rnb);
        Assert.InRange(p.BarsPerChord, 1.5, 2.5);
        var plan = InspirationPlan.From(p, new InspirationChoice()).Arrangement;
        Assert.Equal(88, plan.Bpm);
        Assert.True(plan.Swing > 0.3);
    }

    [Fact]
    public void CamelotWheel()
    {
        Assert.Equal("8B", TrackProfile.CamelotCode(new MusicalKey(0, false)));
        Assert.Equal("9B", TrackProfile.CamelotCode(new MusicalKey(7, false)));
        Assert.Equal("5A", TrackProfile.CamelotCode(new MusicalKey(0, true)));
        Assert.Equal("1A", TrackProfile.CamelotCode(new MusicalKey(8, true)));
        Assert.Equal(["8B", "9A", "7A"], TrackProfile.MixesWith(new MusicalKey(9, true)).Select(TrackProfile.CamelotCode));
    }

    [Fact]
    public void LayersAddUpToTheTrackAndPullTheDrumsApart()
    {
        var stems = StemSplitter.Split(TestTrack.Mix);
        var mix = TestTrack.Mix.Channels[0];
        for (var i = 0; i < mix.Length; i += 97)
            Assert.True(Math.Abs(stems.Drums.Channels[0][i] + stems.Bass.Channels[0][i] + stems.Music.Channels[0][i] - mix[i]) < 1e-4);
        double Corr(float[] a, float[] b)
        {
            double ab = 0, aa = 0, bb = 0;
            for (var i = 0; i < a.Length; i++) { ab += a[i] * b[i]; aa += a[i] * a[i]; bb += b[i] * b[i]; }
            return ab / Math.Sqrt(aa * bb);
        }
        var drums = TestTrack.DrumsOnly.Channels[0];
        var music = TestTrack.MusicOnly.Channels[0];
        Assert.True(Corr(stems.Drums.Channels[0], drums) > 0.6);
        Assert.True(Corr(stems.Drums.Channels[0], drums) > 2 * Math.Abs(Corr(stems.Drums.Channels[0], music)));
        Assert.True(Corr(stems.Bass.Channels[0], music) > Math.Abs(Corr(stems.Bass.Channels[0], drums)));
    }

    [Fact]
    public void CloseKeepsTheShapeAndWritesItsOwnNotes()
    {
        var plan = InspirationPlan.From(P, new InspirationChoice());
        var a = plan.Arrangement;
        Assert.Equal(Genre.House, a.Genre);
        Assert.Equal(120, a.Bpm);
        Assert.Equal(P.Key, a.Key);
        Assert.Equal(P.Bars, a.TotalBars);
        Assert.Equal(P.Sections.Select(s => (s.Name, s.Bars)), a.Sections.Select(s => (s.Name, s.Bars)));
        Assert.Equal(DrumStyle.FourFloor, a.DrumStyle);
        Assert.Null(a.CustomChords);
        // The breakdown has no drums, as in the track.
        var bd = a.Sections.First(s => s.Name == "Breakdown");
        Assert.True(bd.Cues?.DrumsFromBar > bd.Bars);
        Assert.Empty(Arranger.Drums(a).Where(n => n.Bar >= bd.StartBar && n.Bar < bd.EndBar));
        Assert.NotEmpty(Arranger.Drums(a).Where(n => n.Bar >= a.Sections[3].StartBar && n.Bar < a.Sections[3].EndBar));
        Assert.Contains(plan.Lanes, l => l.Role == LaneRole.Drums);
        Assert.Contains(plan.Own, o => o.StartsWith("Chords: Booth's own"));
        Assert.Equal("Inspired by Night Shift (club mix)", plan.Title);
    }

    [Fact]
    public void FlipAndShortMoveAway()
    {
        var flip = InspirationPlan.From(P, new InspirationChoice { Distance = InspirationDistance.Flip }).Arrangement;
        Assert.Equal(new MusicalKey(0, false), flip.Key);
        Assert.NotEqual(Genre.House, flip.Genre);
        // Half time, with half the bars: about as long as the track.
        Assert.True(Math.Abs(flip.Bars() * flip.BarSeconds - P.Bars * P.BarSeconds) < 20 || flip.Genre.Recipe().TwoSpeeds);
        var twist = InspirationPlan.From(P, new InspirationChoice { Distance = InspirationDistance.Twist }).Arrangement;
        Assert.NotEqual(Genre.House, twist.Genre);
        Assert.Equal(P.Bars, twist.TotalBars);
        var shortPlan = InspirationPlan.From(P, new InspirationChoice { Length = InspirationLength.Short }).Arrangement;
        Assert.InRange(shortPlan.TotalBars * shortPlan.BarSeconds, 60, 150);
        Assert.Equal(SectionKind.Outro, shortPlan.Sections[^1].Kind);
        Assert.Equal(1, shortPlan.Sections[0].StartBar);
        Assert.Equal(shortPlan.TotalBars + 1, shortPlan.Sections[^1].EndBar);
        var picked = InspirationPlan.From(P, new InspirationChoice { Genre = Genre.Lofi }).Arrangement;
        Assert.Equal(Genre.Lofi, picked.Genre);
    }

    [Fact]
    public async Task MakesAStudioSongWithoutTheTrack()
    {
        var root = Path.Combine(Path.GetTempPath(), "booth-breakdown-" + Guid.NewGuid().ToString("N"));
        try
        {
            var engine = new FakeEngine();
            var p = new Producer(engine, root) { RenderPreviews = false };
            var song = await p.StartFromTrackAsync(P, new InspirationChoice());
            Assert.Equal(Producer.BreakdownStart, song.StartedAs);
            Assert.Null(song.BackingFile);
            Assert.True(song.BandReady);
            Assert.Single(song.Versions);
            Assert.Null(engine.LastMix!.BackingFile);
            Assert.Contains(engine.LastMix.Lanes, l => l.Role == LaneRole.Drums && l.Notes.Count > 0);
            Assert.True(File.Exists(Path.Combine(song.Folder, "Booth", "inspiration.json")));
            Assert.Equal("Inspired by Night Shift (club mix)", song.Title);
            await Assert.ThrowsAsync<InvalidOperationException>(() =>
                new Producer(new Booth.Core.Engine.StandaloneEngine(), root).StartFromTrackAsync(P, new InspirationChoice()));
        }
        finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
    }

    [Fact]
    public void RefusesTooShortAndSilent()
    {
        Assert.Throws<InvalidOperationException>(() => TrackAnalyzer.Analyze(AudioBuffer.Silence(44100, 2, 44100 * 20), "quiet"));
        Assert.Throws<InvalidOperationException>(() => TrackAnalyzer.Analyze(AudioBuffer.Silence(44100, 2, 44100 * 3), "short"));
    }
}

static class ArrangementTestExtensions
{
    public static int Bars(this Arrangement a) => a.TotalBars;
}
