using Booth.Core.Acapella;
using Booth.Core.Audio;
using Booth.Core.Engine;
using Microsoft.ML.OnnxRuntime;

namespace Booth.Core.Tests;

/// Everything around the voice model. The model itself is 464 MB and is tried with tools/Booth.AcapellaProbe.
public sealed class AcapellaTests : IDisposable
{
    const int Rate = SongSpectrum.Rate;
    readonly string dir = Path.Combine(Path.GetTempPath(), "booth-acapella-" + Guid.NewGuid());
    public void Dispose() { if (Directory.Exists(dir)) Directory.Delete(dir, true); }

    /// Says that a fixed share of the song is voice, and can break down on the way.
    sealed class Net(float share = 1, bool gpu = false, int breaksAt = int.MaxValue, Action? each = null) : IVoiceNet
    {
        public int Runs;
        public string? Reason;
        public bool OnGpu => gpu;
        public void GaveUp(string why) => Reason = why;
        public void Run(float[] song, float[] voice, CancellationToken ct)
        {
            each?.Invoke();
            ct.ThrowIfCancellationRequested();
            if (++Runs >= breaksAt) throw new InvalidDataException("the card gave up");
            for (var i = 0; i < song.Length; i++) voice[i] = song[i] * share;
        }
        public void Dispose() { }
    }

    static AudioBuffer Noise(double seconds, int channels = 2, int rate = Rate)
    {
        var r = new Random(1);
        return new(rate, [.. Enumerable.Range(0, channels).Select(_ => Enumerable.Range(0, (int)(seconds * rate)).Select(_ => (float)(r.NextDouble() - 0.5)).ToArray())]);
    }

    static float Off(float[] a, float[] b) => a.Zip(b, (x, y) => Math.Abs(x - y)).Max();
    static Producer New(string dir) => new(new StandaloneEngine(), dir);

    [Fact]
    public void TheSpectrumIsTheOneTheModelWasTrainedOn()
    {
        // 1000 Hz on the left and 2000 Hz, half as loud, on the right. An unscaled 2048 Hann transform gives amplitude × 512.
        float[] Tone(double hz, double a) => [.. Enumerable.Range(0, SongSpectrum.Samples).Select(i => (float)(a * Math.Sin(2 * Math.PI * hz * i / Rate)))];
        var hz = Rate / 2048.0;
        var s = new float[SongSpectrum.Length];
        SongSpectrum.Forward(Tone(46 * hz, 0.8), Tone(92 * hz, 0.4), s);
        double At(int side, int bin) => Math.Sqrt(Math.Pow(s[(2 * side * SongSpectrum.Bins + bin) * SongSpectrum.Frames + 400], 2) + Math.Pow(s[((2 * side + 1) * SongSpectrum.Bins + bin) * SongSpectrum.Frames + 400], 2));
        Assert.Equal(0.8 * 512, At(0, 46), 1);
        Assert.Equal(0.4 * 512, At(1, 92), 1);
        Assert.Equal(0, At(0, 92), 1);
        Assert.Equal(0, At(1, 46), 1);
        // The sign counts too: a sine that starts at a frame's first sample is -90 degrees. Frame 512 starts a whole number of waves in.
        var phase = Math.Atan2(s[(SongSpectrum.Bins + 46) * SongSpectrum.Frames + 512], s[46 * SongSpectrum.Frames + 512]);
        var start = 512 * SongSpectrum.Hop - 1024;
        var want = 2 * Math.PI * 46 * start / 2048.0 - Math.PI / 2;
        Assert.Equal(1, Math.Cos(phase - want), 3);
    }

    [Fact]
    public void SoundComesBackFromTheSpectrumUnchanged()
    {
        var x = Noise(8);
        float[] s = new float[SongSpectrum.Length], l = new float[SongSpectrum.Samples], r = new float[SongSpectrum.Samples];
        SongSpectrum.Forward(x.Channels[0], x.Channels[1], s);
        SongSpectrum.Back(s, l, r);
        Assert.InRange(Off(x.Channels[0], l), 0, 1e-4);
        Assert.InRange(Off(x.Channels[1], r), 0, 1e-4);
    }

    [Theory]
    [InlineData(1.0)]
    [InlineData(7.4)]
    [InlineData(7.6)]
    [InlineData(8.0)]
    [InlineData(23.7)]
    public void StretchesJoinWithoutASeam(double seconds)
    {
        var song = Noise(seconds);
        var voice = VoiceExtractor.Extract(song, new Net());
        Assert.Equal(song.Length, voice.Length);
        for (var c = 0; c < 2; c++) Assert.InRange(Off(song.Channels[c], voice.Channels[c]), 0, 1e-3);
        Assert.InRange(VoiceExtractor.Without(song, voice).Peak(), 0, 1e-3);
    }

    [Fact]
    public void AnyFileBecomesWhatTheModelWants()
    {
        var mono = VoiceExtractor.Prepare(Noise(2, 1, 48000));
        Assert.Equal((Rate, 2, 2 * Rate), (mono.SampleRate, mono.Channels.Length, mono.Length));
        Assert.Equal(mono.Channels[0], mono.Channels[1]);
        Assert.Equal(2, VoiceExtractor.Prepare(Noise(2, 6)).Channels.Length);
    }

    [Fact]
    public void SilenceIsSkippedAndHopelessFilesSayWhy()
    {
        var net = new Net();
        VoiceExtractor.Extract(AudioBuffer.Silence(Rate, 2, 20 * Rate), net);
        Assert.Equal(0, net.Runs);
        Assert.Contains("silent", Assert.Throws<InvalidOperationException>(() => VoiceExtractor.Check(AudioBuffer.Silence(Rate, 2, 20 * Rate))).Message);
        Assert.Contains("short", Assert.Throws<InvalidOperationException>(() => VoiceExtractor.Check(Noise(0.5))).Message);
        Assert.Contains("15 minutes", Assert.Throws<InvalidOperationException>(() => VoiceExtractor.Check(AudioBuffer.Silence(8000, 1, 8000 * 901))).Message);
    }

    [Fact]
    public void ProgressGoesUpToTheEndAndCancelStopsIt()
    {
        var seen = new List<double>();
        VoiceExtractor.Extract(Noise(20), new Net(), new Now(p => seen.Add(p.Fraction)));
        Assert.Equal(seen.Order(), seen);
        Assert.Equal(1, seen[^1]);
        using var stop = new CancellationTokenSource();
        var net = new Net(each: stop.Cancel);
        Assert.ThrowsAny<OperationCanceledException>(() => New(dir).TakeApart("Song", Noise(20), (_, _) => net, null, stop.Token));
        Assert.Equal(0, net.Runs);
        Assert.False(Directory.Exists(Path.Combine(dir, "Acapellas")));
    }
    sealed class Now(Action<ExtractProgress> on) : IProgress<ExtractProgress> { public void Report(ExtractProgress p) => on(p); }

    [Fact]
    public void TheSameSongIsThereAtOnceTheSecondTime()
    {
        var p = New(dir);
        var song = Noise(3);
        var first = p.TakeApart("My: song", song, (_, _) => new Net(0.25f));
        Assert.True(first.HasVoice);
        var second = p.TakeApart("My: song", song, (_, _) => throw new Exception("must not be needed"));
        Assert.Equal(first.Voice.Channels[0], second.Voice.Channels[0]);
        Assert.All(new[] { second.SongFile, second.VoiceFile, second.MusicFile }, f => Assert.Equal(3, WavFile.DurationSeconds(f), 2));
        // Another song with the same name isn't mistaken for it.
        Assert.False(p.TakeApart("My: song", Noise(4), (_, _) => new Net(0)).HasVoice);
    }

    [Fact]
    public void WhenTheGraphicsCardGivesUpTheProcessorTakesOver()
    {
        var card = new Net(gpu: true, breaksAt: 2);
        var opened = 0;
        var made = New(dir).TakeApart("Song", Noise(20), (_, _) => ++opened == 1 ? card : new Net(0.5f));
        Assert.Equal(2, opened);
        Assert.InRange(Off(made.Voice.Channels[0], made.Music.Channels[0]), 0, 1e-3);
        Assert.Equal("the card gave up", card.Reason);
    }

    [Fact]
    public void AWrongAnswerFromTheCardIsNoticed()
    {
        var a = Noise(1, 1).Channels[0];
        Assert.True(VoiceNet.Same([.. a.Select(v => v * 1.01f)], a));
        Assert.False(VoiceNet.Same([.. a.Select(v => v * 1.1f)], a));
        Assert.False(VoiceNet.Same([.. a.Select(_ => float.NaN)], a));
    }

    [Fact]
    public void SavingNeverReplacesAndNeverClips()
    {
        var p = New(dir);
        var loud = new AudioBuffer(Rate, [[1.6f, -0.4f], [0.2f, 0.1f]]);
        var one = p.SavePart("Song", loud, "acapella");
        var two = p.SavePart("Song", loud, "acapella");
        Assert.Equal(["Song acapella 2.wav", "Song acapella.wav"], new[] { two, one }.Select(Path.GetFileName));
        var back = WavFile.Read(one);
        Assert.InRange(back.Peak(), 0.97f, 0.999f);
        Assert.Equal(-4.0, (double)(back.Channels[0][0] / back.Channels[0][1]), 2);
        Assert.Equal(1.6f, loud.Channels[0][0]);
        var mp3 = p.SavePart("Song", loud, "acapella", ".mp3", (wav, to) => File.Copy(wav, to));
        Assert.Equal("Song acapella.mp3", Path.GetFileName(mp3));
    }

    [Fact]
    public void TheRuntimeThatPlaysTheModelIsThere() => Assert.StartsWith("1.24", OrtEnv.Instance().GetVersionString());
}
