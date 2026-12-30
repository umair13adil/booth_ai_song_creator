using System.Diagnostics;
using Booth.Core.Audio;

namespace Booth.Core.Acapella;

/// How far an extraction is. Left is null until there is something to go by.
public readonly record struct ExtractProgress(double Fraction, TimeSpan? Left);

/// Takes the singing out of a finished song.
public static class VoiceExtractor
{
    public const double Shortest = 1, Longest = 15 * 60;
    /// The model hears 8 seconds at a time. The stretches overlap by one second, and there one fades into the next.
    const int Step = 7 * SongSpectrum.Rate, Fade = SongSpectrum.Rate * 8 / 10, Lead = SongSpectrum.Rate / 2;

    /// Throws with words for the singer when there's nothing to do with this file.
    public static void Check(AudioBuffer song)
    {
        if (song.Seconds < Shortest) throw new InvalidOperationException("That file is too short to take a vocal out of.");
        if (song.Seconds > Longest) throw new InvalidOperationException("That file is longer than 15 minutes. Cut it into parts first.");
        if (song.Peak() < 0.001f) throw new InvalidOperationException("That file is silent. Pick another one.");
    }

    /// The song as the model wants it: 44.1 kHz stereo.
    public static AudioBuffer Prepare(AudioBuffer song)
    {
        var s = Resampler.To(song, SongSpectrum.Rate);
        return s.Channels.Length == 2 ? s : new AudioBuffer(s.SampleRate, s.Channels.Length == 1 ? [s.Channels[0], s.Channels[0]] : [s.Channels[0], s.Channels[1]]);
    }

    /// The loudest stretch, to try the graphics card on.
    public static float[] Trial(AudioBuffer song)
    {
        var (best, most) = (0, -1.0);
        for (var at = 0; at == 0 || at + SongSpectrum.Samples <= song.Length; at += SongSpectrum.Samples)
        {
            double sum = 0;
            for (var i = at; i < Math.Min(song.Length, at + SongSpectrum.Samples); i += 7) sum += song.Channels[0][i] * song.Channels[0][i];
            if (sum > most) (best, most) = (at, sum);
        }
        var x = new float[SongSpectrum.Length];
        SongSpectrum.Forward(Piece(song.Channels[0], best), Piece(song.Channels[1], best), x);
        return x;
    }

    /// `song` comes from Prepare. The voice comes back just as long, and at the level it has in the song.
    public static AudioBuffer Extract(AudioBuffer song, IVoiceNet net, IProgress<ExtractProgress>? progress = null, CancellationToken ct = default)
    {
        const int n = SongSpectrum.Samples;
        var voice = AudioBuffer.Silence(song.SampleRate, 2, song.Length);
        var weight = new float[song.Length];
        float[] spectrum = new float[SongSpectrum.Length], sung = new float[SongSpectrum.Length], left = new float[n], right = new float[n];
        // It starts a little early, so the song's first second isn't at the edge of what the model hears.
        var starts = new List<int>();
        for (var at = -Lead; at == -Lead || at + n - Step < song.Length; at += Step) starts.Add(at);
        progress?.Report(new(0, null));
        var clock = Stopwatch.StartNew();
        for (var k = 0; k < starts.Count; k++)
        {
            ct.ThrowIfCancellationRequested();
            var at = starts[k];
            float[] l = Piece(song.Channels[0], at), r = Piece(song.Channels[1], at);
            // Nothing there: silence has no voice in it.
            if (l.Any(v => v != 0) || r.Any(v => v != 0))
            {
                SongSpectrum.Forward(l, r, spectrum);
                net.Run(spectrum, sung, ct);
                SongSpectrum.Back(sung, left, right);
            }
            else { Array.Clear(left); Array.Clear(right); }
            for (var i = Math.Max(0, -at); i < n && at + i < song.Length; i++)
            {
                var w = Math.Min(1f, (Math.Min(i, n - 1 - i) + 1f) / Fade);
                voice.Channels[0][at + i] += left[i] * w;
                voice.Channels[1][at + i] += right[i] * w;
                weight[at + i] += w;
            }
            var done = (k + 1.0) / starts.Count;
            progress?.Report(new(done, clock.Elapsed * ((1 - done) / done)));
        }
        foreach (var c in voice.Channels)
            for (var i = 0; i < c.Length; i++) c[i] = float.IsFinite(c[i]) ? c[i] / weight[i] : throw new InvalidDataException("The voice model gave no usable answer.");
        return voice;
    }

    /// One stretch of the song. Before its start and after its end it is mirrored, so nothing begins with a jump.
    static float[] Piece(float[] x, int at)
    {
        var y = new float[SongSpectrum.Samples];
        for (var i = 0; i < y.Length; i++)
        {
            var j = at + i;
            if (j < 0) j = -j;
            if (j >= x.Length) j = 2 * (x.Length - 1) - j;
            if (j >= 0 && j < x.Length) y[i] = x[j];
        }
        return y;
    }

    /// The rest of the song: the band without the singer.
    public static AudioBuffer Without(AudioBuffer song, AudioBuffer voice) =>
        new(song.SampleRate, [.. song.Channels.Select((c, k) => { var y = new float[c.Length]; for (var i = 0; i < y.Length; i++) y[i] = c[i] - voice.Channels[k][i]; return y; })]);
}
