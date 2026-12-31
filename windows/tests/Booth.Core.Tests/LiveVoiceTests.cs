using Booth.Core.Audio;
using Booth.Core.Live;
using Booth.Core.Model;
using Booth.Core.Music;

namespace Booth.Core.Tests;

public sealed class LiveVoiceTests
{
    const int Rate = 48000, Lump = 128;
    static readonly IReadOnlyList<bool> CMajor = VoiceScale.All[0].From(0);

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

    static (float[] Left, float[] Right) Run(LiveChanger c, float[] x)
    {
        float[] l = new float[x.Length], r = new float[x.Length];
        for (var i = 0; i < x.Length; i += Lump)
        {
            var n = Math.Min(Lump, x.Length - i);
            c.Process(x.AsSpan(i, n), l.AsSpan(i, n), r.AsSpan(i, n));
        }
        return (l, r);
    }

    static float[] Through(LiveSettings s, float[] x) => Run(new LiveChanger(s, Rate), x).Left;
    static double PitchOf(float[] y, double from, double to)
    {
        var m = PitchTrack.Of(new AudioBuffer(Rate, [y])).Midi[(int)(from / PitchTrack.FrameSeconds)..(int)(to / PitchTrack.FrameSeconds)].Where(v => !float.IsNaN(v)).Order().ToArray();
        Assert.True(m.Length > (to - from) / PitchTrack.FrameSeconds * 0.8, "the voice broke up");
        return m[m.Length / 2];
    }

    [Theory]
    [InlineData(43)]
    [InlineData(55)]
    [InlineData(67)]
    [InlineData(79)]
    public void HearsANoteWithinFiftyMilliseconds(int note)
    {
        var p = new LivePitch(Rate);
        var x = Sing(1, _ => note + 0.2);
        int? first = null;
        for (var i = 0; i < x.Length; i++)
        {
            p.Feed(x[i]);
            if (!p.Voiced) continue;
            first ??= i;
            if (i > first + 0.02 * Rate) Assert.InRange(p.Midi, note + 0.1, note + 0.3);
        }
        Assert.InRange(first!.Value, 0, (int)(0.05 * Rate));
    }

    public static TheoryData<string> Names() { var d = new TheoryData<string>(); foreach (var s in LiveSound.All) d.Add(s.Name); return d; }

    /// Nothing may take the singer out of key: a sound is on the note that was sung, or whole octaves from it.
    [Theory, MemberData(nameof(Names))]
    public void EverySoundStaysOnTheNote(string name)
    {
        var s = LiveSound.Find(name);
        // Its copies are other notes on purpose, which a pitch meter for one voice can't read.
        var y = Through(new LiveSettings(s with { Copies = [], Echo = 0, Room = 0 }), Sing(1.2, _ => 60));
        Assert.InRange(PitchOf(y, 0.3, 1.1), 60 + 12 * s.Octaves - 0.12, 60 + 12 * s.Octaves + 0.12);
    }

    [Fact]
    public void FullTuningLandsOnTheKeysNotes()
    {
        var y = Through(new LiveSettings(LiveSound.Voices[0]) { Tune = 1, Notes = CMajor }, Sing(2.4, t => t < 0.8 ? 60.3 : t < 1.6 ? 63.75 : 67.35));
        Assert.InRange(PitchOf(y, 0.2, 0.7), 59.95, 60.05);
        Assert.InRange(PitchOf(y, 1.0, 1.5), 63.95, 64.05);
        Assert.InRange(PitchOf(y, 1.8, 2.3), 66.95, 67.05);
    }

    [Fact]
    public void GentleTuningKeepsVibrato()
    {
        float Swing(double tune)
        {
            var m = PitchTrack.Of(new AudioBuffer(Rate, [Through(new LiveSettings(LiveSound.Voices[0]) { Tune = tune, Notes = CMajor }, Sing(2, t => 60 + 0.4 * Math.Sin(2 * Math.PI * 5.5 * t)))])).Midi[100..380];
            return m.Max() - m.Min();
        }
        Assert.True(Swing(0.3) > 0.6);
        Assert.True(Swing(1) < 0.45);
    }

    /// The sizes of throat really differ: the bright part of the sound moves while the note stays.
    [Fact]
    public void DeeperAndBrighterMoveTheToneNotTheNote()
    {
        static double Bright(float[] y)
        {
            double high = 0, all = 0;
            for (var i = Rate / 2 + 1; i < y.Length; i++) { var d = y[i] - y[i - 1]; high += d * d; all += y[i] * y[i]; }
            return high / all;
        }
        var x = Sing(1.2, _ => 57);
        LiveSettings Only(double size) => new(new LiveSound("", "") { Size = size });
        var (deep, own, bright) = (Bright(Through(Only(0.84), x)), Bright(Through(Only(1), x)), Bright(Through(Only(1.17), x)));
        Assert.True(deep < 0.85 * own && bright > 1.15 * own, $"{deep} {own} {bright}");
    }

    [Theory]
    [InlineData(45)]
    [InlineData(64)]
    public void HoldsTheVoiceUpByLittleMoreThanOneVibration(int note)
    {
        var period = 1 / (440 * Math.Pow(2, (note - 69) / 12.0));
        var x = Sing(1, _ => note);
        foreach (var s in LiveSound.All)
        {
            var c = new LiveChanger(new(s), Rate);
            Run(c, x);
            Assert.InRange(c.Delay, 0, 1.35 * period);
        }
    }

    [Fact]
    public void MyOwnVoiceIsNotHeldUpAtAll()
    {
        var x = new float[4800];
        x[2400] = 0.5f;
        var y = Through(new LiveSettings(LiveSound.Voices[0]), x);
        Assert.Equal(2400, Array.IndexOf(y, y.Max()));
    }

    /// It goes straight to someone's ears, and a pause to tidy up memory would be a gap in the sound.
    [Theory, MemberData(nameof(Names))]
    public void NeverTooLoudNeverBrokenAndMakesNoGarbage(string name)
    {
        var x = Sing(1, t => t % 0.4 < 0.3 ? 58 + 4 * t : double.NaN);
        var dice = new Random(1);
        for (var i = 0; i < x.Length; i++) x[i] = 6 * x[i] + (float)(dice.NextDouble() - 0.5) * (i > Rate / 2 ? 1.5f : 0);
        x[1000] = float.NaN;
        x[2000] = float.PositiveInfinity;
        var c = new LiveChanger(new(LiveSound.Find(name)) { Space = 2, Notes = CMajor }, Rate);
        Run(c, x[..4800]);
        float[] l = new float[x.Length], r = new float[x.Length];
        var before = GC.GetAllocatedBytesForCurrentThread();
        for (var i = 0; i + Lump <= x.Length; i += Lump) c.Process(x.AsSpan(i, Lump), l.AsSpan(i, Lump), r.AsSpan(i, Lump));
        Assert.Equal(before, GC.GetAllocatedBytesForCurrentThread());
        Assert.All(l.Concat(r), v => Assert.InRange(v, -0.8901f, 0.8901f));
    }

    [Fact]
    public void SilenceStaysSilent() =>
        Assert.All(LiveSound.All, s => Assert.All(Through(new(s) { Space = 2 }, new float[Rate / 2]), v => Assert.InRange(v, -1e-5f, 1e-5f)));

    [Fact]
    public void AnotherSoundSlidesInWithoutAClick()
    {
        var x = Sing(1.5, _ => 60);
        var c = new LiveChanger(new(LiveSound.Find("Deeper")), Rate);
        float[] y = new float[x.Length], r = new float[x.Length];
        for (var i = 0; i + Lump <= x.Length; i += Lump)
        {
            // Dragging a slider asks for many in a row.
            if (i / Lump is >= 200 and < 260) c.Settings = new LiveSettings(LiveSound.Find("High voice")) { Amount = 0.7 + i / Lump * 0.0001 };
            c.Process(x.AsSpan(i, Lump), y.AsSpan(i, Lump), r.AsSpan(i, Lump));
        }
        static float Jump(float[] y, double from, double to) => Enumerable.Range((int)(from * Rate), (int)((to - from) * Rate)).Max(i => Math.Abs(y[i] - y[i - 1]));
        Assert.True(Jump(y, 0.5, 0.95) < 1.6 * Math.Max(Jump(y, 0.2, 0.5), Jump(y, 1, 1.4)));
        Assert.InRange(PitchOf(y, 1, 1.4), 71.9, 72.1);
    }

    [Fact]
    public void AHarmonyKeepsToTheScale()
    {
        // Two steps above C in C major is E; without a scale of its own it's a double.
        var third = new LiveSound("", "") { Copies = [new(0, 0, 1, -1, ScaleSteps: 2)] };
        double Beside(IReadOnlyList<bool> notes)
        {
            var c = new LiveChanger(new(third) { Tune = 1, Notes = notes }, Rate);
            var (l, r) = Run(c, Sing(1.2, _ => 60.1));
            // The copy is only on the left.
            return PitchOf(l.Zip(r, (a, b) => a - b).ToArray(), 0.4, 1.1);
        }
        Assert.InRange(Beside(CMajor), 63.9, 64.1);
        Assert.InRange(Beside(VoiceScale.All[^1].From(0)), 59.9, 60.1);
    }

    /// Microphone and headphones, each with its own clock, rate and size of lumps, one of them hiccuping now and then.
    [Theory]
    [InlineData(48000, 48000, 480, 480, 1.0003, 13)]
    [InlineData(48000, 48000, 480, 480, 0.9997, 13)]
    [InlineData(48000, 48000, 480, 480, 1.0, 13)]
    [InlineData(48000, 48000, 128, 128, 1.0002, 4.5)]
    [InlineData(44100, 48000, 441, 480, 0.9998, 13)]
    [InlineData(48000, 44100, 480, 441, 1.0003, 13)]
    [InlineData(16000, 48000, 160, 480, 1.0001, 13)]
    public void TheQueueNeverRunsDryAndStaysShort(int inRate, int outRate, int inLump, int outLump, double drift, double most)
    {
        var q = new LiveQueue(inRate, outRate);
        double micTime = 0, phoneTime = 0.0031, phase = 0;
        var x = new float[inLump];
        var y = new float[outLump];
        var dice = new Random(3);
        var last = 0f;
        var worst = 0.0;
        int dryAfterStart = 0, reads = 0, lumps = 0;
        var hz = 200.0;
        while (phoneTime < 60)
        {
            if (micTime <= phoneTime)
            {
                for (var i = 0; i < x.Length; i++) { x[i] = (float)Math.Sin(phase); phase += 2 * Math.PI * hz / inRate; }
                q.Write(x, micTime);
                micTime = ++lumps * inLump / (inRate * drift) + dice.NextDouble() * 0.0006;   // Windows wakes a program up to about this much late
                continue;
            }
            var ok = q.Read(y, phoneTime);
            phoneTime += outLump / (double)outRate;
            if (++reads * outLump < outRate * 5) { last = y[^1]; continue; }
            if (!ok) { dryAfterStart++; continue; }
            worst = Math.Max(worst, q.Waiting);
            foreach (var v in y) { Assert.True(Math.Abs(v - last) < 1.3 * 2 * Math.PI * hz / outRate, "a click"); last = v; }
        }
        Assert.Equal(0, dryAfterStart);
        Assert.InRange(worst * 1000, 0, most);   // left waiting after a read
    }

    [Fact]
    public void APileLeftFromAHiccupIsCaughtUpWithoutAClick()
    {
        var q = new LiveQueue(Rate, Rate);
        var x = new float[480];
        var y = new float[480];
        double phase = 0, t = 0;
        var last = 0f;
        for (var n = 0; n < 600; n++, t += 0.01)
        {
            for (var k = n == 200 ? 4 : 1; k > 0; k--)   // 30 ms too much at once
            {
                for (var i = 0; i < x.Length; i++) { x[i] = (float)Math.Sin(phase); phase += 2 * Math.PI * 100 / Rate; }
                q.Write(x, t);
            }
            var ok = q.Read(y, t + 0.004);
            if (n < 50) { last = y[^1]; continue; }
            Assert.True(ok);
            foreach (var v in y) { Assert.True(Math.Abs(v - last) < 0.03, $"a click at {n}"); last = v; }
        }
        Assert.InRange(q.Waiting, 0, 0.012);
    }

    [Fact]
    public void FindsTheMicUnderItsLongerName()
    {
        string[] now = ["Headset (USB Audio)", "Microphone (Yeti Stereo Microphone)"];
        Assert.Equal(1, Mics.Endpoint(now, "Microphone (Yeti Stereo Microph"));   // cut off at 31 letters
        Assert.Equal(0, Mics.Endpoint(now, now[0]));
        Assert.Equal(-1, Mics.Endpoint(now, "Line In"));
        Assert.Equal(-1, Mics.Endpoint(now, ""));
    }

    [Fact]
    public void TakesNeverWriteOverEachOther()
    {
        var dir = Path.Combine(Path.GetTempPath(), "booth-live-" + Guid.NewGuid());
        try
        {
            var p = new Producer(new Booth.Core.Engine.StandaloneEngine(), dir);
            var one = p.NextLiveTake("Raspy");
            File.WriteAllText(one.Changed, "");
            File.WriteAllText(one.Plain, "");
            Assert.EndsWith("Take 2 Robot.wav", p.NextLiveTake("Robot").Changed);
        }
        finally { Directory.Delete(dir, true); }
    }
}
