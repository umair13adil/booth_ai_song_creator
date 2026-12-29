using Booth.Core.Audio;

namespace Booth.Core.Breakdown;

/// The track in three layers a DJ can loop or solo: drums (every hit), bass (held notes below about 150 Hz) and music
/// (everything else, the voice included). Added together they give back the track. These are rough splits made on the
/// singer's own computer, to listen to and learn from, not studio stems.
public static class StemSplitter
{
    public sealed record Stems(AudioBuffer Drums, AudioBuffer Bass, AudioBuffer Music);

    public static readonly string[] Names = ["Drums", "Bass", "Music"];

    public static Stems Split(AudioBuffer track, CancellationToken ct = default)
    {
        var rate = track.SampleRate;
        var n = rate >= 32000 ? 4096 : 2048;
        var hop = n / 4;
        var len = track.Length;
        var frames = (len + n) / hop + 1;
        var window = new double[n];
        for (var i = 0; i < n; i++) window[i] = 0.5 - 0.5 * Math.Cos(2 * Math.PI * i / n);
        var bins = n / 2 + 1;
        // Frame f covers samples f·hop - (n - hop) ... so that every sample is covered by four frames.
        int Start(int f) => f * hop - (n - hop);

        // Pass 1: the masks, from the two channels together.
        var mono = track.Mono();
        var mag = new float[frames][];
        Parallel.For(0, frames, new ParallelOptions { CancellationToken = ct }, () => (Re: new double[n], Im: new double[n]), (f, _, b) =>
        {
            Load(mono, Start(f), window, b.Re, b.Im);
            Fourier.Transform(b.Re, b.Im);
            var m = new float[bins];
            for (var k = 0; k < bins; k++) m[k] = (float)Math.Sqrt(b.Re[k] * b.Re[k] + b.Im[k] * b.Im[k]);
            mag[f] = m;
            return b;
        }, _ => { });
        // About 0.4 s across time and 170 Hz across frequency, at 44.1 kHz.
        var drumMask = Hpss.PercussiveMask(mag, 17, 17, ct);
        mag = [];
        var low = new float[bins];
        for (var k = 0; k < bins; k++)
        {
            var hz = (double)k * rate / n;
            low[k] = hz <= 120 ? 1 : hz >= 200 ? 0 : (float)(0.5 + 0.5 * Math.Cos(Math.PI * (hz - 120) / 80));
        }

        // Pass 2: each channel through the masks, frames four apart at a time so they never overlap while written.
        var channels = track.Channels.Length;
        var drums = new float[channels][];
        var bass = new float[channels][];
        var music = new float[channels][];
        // Hann in and out at a quarter-window hop adds up to 1.5.
        const double norm = 1 / 1.5;
        for (var c = 0; c < channels; c++)
        {
            var x = track.Channels[c];
            var d = drums[c] = new float[len];
            var b = bass[c] = new float[len];
            for (var group = 0; group < 4; group++)
            {
                var ids = Enumerable.Range(0, (frames - group + 3) / 4).Select(i => group + i * 4).Where(f => f < frames).ToArray();
                Parallel.ForEach(ids, new ParallelOptions { CancellationToken = ct },
                    () => (Re: new double[n], Im: new double[n], DRe: new double[n], DIm: new double[n]), (f, _, s) =>
                {
                    var start = Start(f);
                    Load(x, start, window, s.Re, s.Im);
                    Fourier.Transform(s.Re, s.Im);
                    var mask = drumMask[f];
                    for (var k = 0; k < n; k++)
                    {
                        var kk = k < bins ? k : n - k;
                        double pm = mask[kk], bm = (1 - pm) * low[kk];
                        // Drums into D, bass into the main buffers (conjugated now, for the inverse).
                        s.DRe[k] = s.Re[k] * pm;
                        s.DIm[k] = -s.Im[k] * pm;
                        s.Re[k] *= bm;
                        s.Im[k] = -s.Im[k] * bm;
                    }
                    Fourier.Transform(s.DRe, s.DIm);
                    Fourier.Transform(s.Re, s.Im);
                    for (var i = 0; i < n; i++)
                    {
                        var at = start + i;
                        if (at < 0 || at >= len) continue;
                        var w = window[i] * norm / n;
                        d[at] += (float)(s.DRe[i] * w);
                        b[at] += (float)(s.Re[i] * w);
                    }
                    return s;
                }, _ => { });
            }
            // What isn't drums or bass is music, so the three always add up to the track.
            var m = music[c] = new float[len];
            for (var i = 0; i < len; i++) m[i] = x[i] - d[i] - b[i];
            ct.ThrowIfCancellationRequested();
        }
        return new Stems(new AudioBuffer(rate, drums), new AudioBuffer(rate, bass), new AudioBuffer(rate, music));
    }

    static void Load(float[] x, int start, double[] window, double[] re, double[] im)
    {
        for (var i = 0; i < window.Length; i++)
        {
            var at = start + i;
            re[i] = at >= 0 && at < x.Length ? x[at] * window[i] : 0;
            im[i] = 0;
        }
    }

    /// Writes the three layers beside each other as 24-bit WAVs and returns their paths, in `Names` order.
    public static List<string> Save(Stems stems, string folder, string trackName)
    {
        Directory.CreateDirectory(folder);
        var paths = new List<string>();
        foreach (var (buf, name) in new[] { (stems.Drums, Names[0]), (stems.Bass, Names[1]), (stems.Music, Names[2]) })
        {
            var path = Path.Combine(folder, $"{Model.Library.FileName(trackName)} - {name}.wav");
            WavFile.Write(path, buf, 24);
            paths.Add(path);
        }
        return paths;
    }
}
