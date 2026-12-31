using Booth.Core.Audio;
using Booth.Core.Engine;
using Booth.Core.Model;
using Booth.Core.Music;

namespace Booth.Core.Tests;

public sealed class TuneVocalTests : IDisposable
{
    const int Rate = 44100;
    static readonly MusicalKey CMajor = new(0, false);
    static readonly TuneSettings Natural = TuneLook.All[0].On(new() { Key = CMajor }), Pop = TuneLook.All[1].On(new() { Key = CMajor }), Robot = TuneLook.All[2].On(new() { Key = CMajor });
    readonly string dir = Path.Combine(Path.GetTempPath(), "booth-tune-" + Guid.NewGuid());
    public void Dispose() { if (Directory.Exists(dir)) Directory.Delete(dir, true); }

    /// A sung line whose pitch is `midi(seconds)`; NaN is silence.
    static float[] Sing(double seconds, Func<double, double> midi)
    {
        var x = new float[(int)(seconds * Rate)];
        double phase = 0, level = 0;
        for (var i = 0; i < x.Length; i++)
        {
            var m = midi((double)i / Rate);
            level += ((double.IsNaN(m) ? 0 : 1) - level) / (0.004 * Rate);
            if (double.IsNaN(m)) continue;
            var hz = 440 * Math.Pow(2, (m - 69) / 12);
            phase += hz / Rate;
            double v = 0;
            for (var h = 1; h * hz < 5000; h++)
                v += (Math.Exp(-Math.Pow((h * hz - 700) / 130, 2) / 2) + 0.6 * Math.Exp(-Math.Pow((h * hz - 1800) / 200, 2) / 2) + 0.03) * Math.Sin(2 * Math.PI * h * phase);
            x[i] = (float)(0.15 * v * level);
        }
        return x;
    }

    static VocalTake Take(double seconds, Func<double, double> midi) => VocalTake.Listen(new AudioBuffer(Rate, [Sing(seconds, midi)]));
    static double Wave(double t, double depth) => depth * Math.Sin(2 * Math.PI * 5.5 * t);
    /// C, E, G, each sung a little off, 0.8 s long.
    static double Tune(double t) => t < 0.8 ? 60.3 : t < 1.6 ? 63.75 : 67.35;

    static float[] PitchOf(AudioBuffer b, double from, double to) =>
        PitchTrack.Of(b).Midi[(int)(from / PitchTrack.FrameSeconds)..(int)(to / PitchTrack.FrameSeconds)].Where(v => !float.IsNaN(v)).ToArray();

    [Fact]
    public void WideVibratoIsOneNote()
    {
        var notes = Take(2, t => 60 + Wave(t, 0.9)).Notes(Natural);
        Assert.Equal(60, Assert.Single(notes).Target);
    }

    [Fact]
    public void EveryLookLandsOnTheNotesAndRobotIsFlat()
    {
        var take = Take(2.4, t => Tune(t) + Wave(t, 0.3));
        int[] right = [60, 64, 67];
        foreach (var (look, most) in new[] { (Natural, 0.1), (Pop, 0.06), (Robot, 0.03) })
        {
            var y = take.Render(look);
            for (var i = 0; i < 3; i++) Assert.InRange(PitchOf(y, i * 0.8 + 0.2, i * 0.8 + 0.65).Average(), right[i] - most, right[i] + most);
        }
        static double Swing(float[] p) => p.Max() - p.Min();
        Assert.True(Swing(PitchOf(take.Render(Natural), 0.2, 0.65)) > 0.5);
        Assert.True(Swing(PitchOf(take.Render(Robot), 0.2, 0.65)) < 0.12);
        Assert.True(Swing(PitchOf(take.Render(Robot with { Vibrato = 1 }), 0.2, 0.65)) > 0.4);
    }

    [Fact]
    public void ASlideIsStepsForTheRobotAndStaysASlideOtherwise()
    {
        // One second up from C to C an octave higher, with held notes at both ends.
        var take = Take(2, t => 60 + 12 * Math.Clamp(t - 0.5, 0, 1));
        double OffScale(TuneSettings s) => take.TunedPitch(s)[110..290].Average(v => Enumerable.Range(58, 18).Where(n => new TuneContext(CMajor, null, 2, 0).InScale(n)).Min(n => Math.Abs(n - v)));
        Assert.True(OffScale(Robot) < 0.02);
        Assert.True(OffScale(Natural) > 0.2);
    }

    [Fact]
    public void OnlyTheChosenNotesAreUsed()
    {
        var take = Take(2.4, Tune);
        var only = new bool[12];
        only[2] = only[9] = true;   // D and A
        Assert.Equal([62, 62, 69], take.Notes(Pop with { Notes = only }).Select(n => n.Target));
        // A held C# in C major: meant, unless the singer says to always use the key.
        var sharp = Take(1.5, _ => 61.1);
        Assert.Equal(61, sharp.Notes(Natural)[0].Target);
        Assert.Contains(sharp.Notes(Natural with { Strict = true })[0].Target, new[] { 60, 62 });
    }

    [Fact]
    public void NotesChangedByHandWin()
    {
        var take = Take(2.4, Tune);
        var notes = take.Notes(Pop);
        var s = Pop with { Fixes = new Dictionary<int, NoteFix> { [notes[0].From] = new(62), [notes[1].From] = new(AsSung: true) } };
        var y = take.Render(s);
        Assert.InRange(PitchOf(y, 0.2, 0.65).Average(), 61.95, 62.05);
        Assert.InRange(PitchOf(y, 1.0, 1.45).Average(), 63.7, 63.8);
        Assert.InRange(PitchOf(y, 1.8, 2.2).Average(), 66.95, 67.05);
    }

    [Fact]
    public void AnotherReferencePitchMovesEveryNote()
    {
        var y = Take(1.5, _ => 60.2).Render(Robot with { A4 = 432 });
        Assert.InRange(PitchOf(y, 0.3, 1.2).Average(), 59.65, 59.71);   // 432 Hz is 32 cents under 440
    }

    [Fact]
    public void ADryStereoTakeKeepsItsShape()
    {
        var x = Sing(2.4, Tune);
        var take = VocalTake.Listen(new AudioBuffer(Rate, [x, x.Select(v => v * 0.5f).ToArray()]));
        var y = take.Render(Pop);
        Assert.Equal(2, y.Channels.Length);
        Assert.Equal(x.Length, y.Length);
        double Energy(float[] c) => c.Sum(v => (double)v * v);
        Assert.InRange(Energy(y.Channels[0]) / Energy(y.Channels[1]), 3.9, 4.1);
        Assert.InRange(Energy(y.Channels[0]) / Energy(x), 0.8, 1.25);
        // At no strength at all it is the recording.
        var same = take.Render(Pop with { Amount = 0 }).Channels[0];
        for (var i = 0; i < x.Length; i++) Assert.Equal(x[i], same[i], 2e-3);
        Assert.InRange(Loudness.Integrated(take.AsSung(y)) - Loudness.Integrated(y), -0.3, 0.3);
    }

    [Fact]
    public void HarmoniesAndASoundComeOnTop()
    {
        var take = Take(2.4, Tune);
        var plain = take.Render(Pop with { Harmony = HarmonyStyle.High });
        Assert.Equal(2, plain.Channels.Length);
        var full = take.Render(Pop with { Harmony = HarmonyStyle.Both, Finish = VocalSound.QuickPresets[0].Name });
        Assert.InRange(full.Peak(), 0.1, 0.95);
        Assert.True(full.Length > take.Audio.Length);   // the reverb rings out
    }

    [Fact]
    public void FindsTheKeyAndTellsASongFromAVoice()
    {
        double[] scale = [60, 62, 64, 65, 67, 69, 71, 72, 71, 69, 67, 65, 64, 62, 60];
        double Line(double t) => t % 0.4 > 0.36 ? double.NaN : scale[Math.Min(14, (int)(t / 0.4))];
        var voice = Sing(6, Line);
        var take = VocalTake.Listen(new AudioBuffer(Rate, [voice]));
        Assert.Equal(CMajor, take.Key);
        Assert.InRange(take.Clear, VocalTake.ClearEnough, 1);
        // Four chords, bass and drums as loud as the singer: the mix the limit was set with, on real voices.
        // One held, perfectly clean chord under a voice still passes for a clear voice.
        var r = new Random(2);
        var band = new double[voice.Length];
        for (var i = 0; i < band.Length; i++)
        {
            var t = (double)i / Rate;
            var root = new[] { 50, 57, 52, 55 }[(int)(t / 2) % 4];
            foreach (var n in new[] { root, root + 4, root + 7, root - 12 })
                for (var h = 1; h <= 3; h++) band[i] += Math.Sin(2 * Math.PI * h * 440 * Math.Pow(2, (n - 69) / 12.0) * t) / h / 6;
            band[i] += (r.NextDouble() * 2 - 1) * 1.7 * Math.Exp(-(t % 0.5) * 49);
        }
        var level = Math.Sqrt(voice.Sum(v => (double)v * v) / band.Sum(v => v * v));
        var song = voice.Zip(band, (v, b) => (float)((v + b * level) * 0.5)).ToArray();
        Assert.InRange(VocalTake.Listen(new AudioBuffer(Rate, [song])).Clear, 0, VocalTake.ClearEnough);
    }

    [Fact]
    public void RecordingsThatCantBeTunedSaySo()
    {
        string Why(float[] x) => Assert.Throws<InvalidOperationException>(() => VocalTake.Listen(new AudioBuffer(Rate, [x]))).Message;
        var r = new Random(3);
        Assert.Contains("too short", Why(Sing(0.5, _ => 60)));
        Assert.Contains("silent", Why(new float[2 * Rate]));
        Assert.Contains("any singing", Why(Enumerable.Range(0, 2 * Rate).Select(_ => (float)(r.NextDouble() - 0.5) * 0.3f).ToArray()));
        Assert.Contains("15 minutes", Why(new float[(15 * 60 + 1) * Rate]));
    }

    [Fact]
    public void SavingKeepsEarlierFilesAndTheSettings()
    {
        var p = new Producer(new StandaloneEngine(), dir);
        var take = Take(2.4, Tune);
        Assert.Null(p.KeptTuning("raw vocal", take));
        var s = Robot with { Notes = VoiceScale.All[10].From(2), A4 = 442, Harmony = HarmonyStyle.Low, Fixes = new Dictionary<int, NoteFix> { [3] = new(62), [40] = new(AsSung: true) } };
        string a = p.SaveTuned("raw vocal", take, s), b = p.SaveTuned("raw vocal", take, s);
        Assert.Equal(["raw vocal tuned.wav", "raw vocal tuned 2.wav"], new[] { a, b }.Select(Path.GetFileName));
        Assert.Equal(s.SoundKey, p.KeptTuning("raw vocal", take)!.SoundKey);
        Assert.Null(p.KeptTuning("raw vocal", Take(2, Tune)));   // another recording with the same name
        // A format that can't be made leaves nothing half-written behind.
        Assert.Throws<InvalidOperationException>(() => p.SaveTuned("raw vocal", take, s, ".mp3", (_, to) => { File.WriteAllText(to, "x"); throw new InvalidOperationException(); }));
        Assert.Empty(Directory.GetFiles(p.TuneFolder("raw vocal"), "*.mp3"));
        File.WriteAllText(Path.Combine(p.TuneFolder("raw vocal"), "tuning.json"), "{ not json");
        Assert.Null(p.KeptTuning("raw vocal", take));
    }

    [Fact]
    public void ListeningMakesBothVersionsAndTidiesOldOnes()
    {
        var p = new Producer(new StandaloneEngine(), dir);
        var take = Take(2.4, Tune);
        var first = p.TunePreview("v", take, Pop);
        Assert.Equal(first, p.TunePreview("v", take, Pop));
        var second = p.TunePreview("v", take, Robot);
        Assert.NotEqual(first.Tuned, second.Tuned);
        Assert.Equal(2, Directory.GetFiles(Path.GetDirectoryName(second.Tuned)!).Length);
    }

    [Fact]
    public void ScalesAreTwelveSwitchesFromTheHomeNote()
    {
        foreach (var key in MusicalKey.All)
        {
            var ctx = new TuneContext(key, null, 2, 0);
            Assert.Equal(Enumerable.Range(0, 12).Select(ctx.InScale), VoiceScale.Of(key).From(key.Root));
        }
        Assert.All(VoiceScale.All, s => Assert.Equal(s, VoiceScale.Find(7, s.From(7))));
    }
}
