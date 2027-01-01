using Booth.Core.Audio;

namespace Booth.Core.Orchestra;

/// One row of the spectrogram: how loud each frequency band is (0..1), and which instrument is loudest there.
public sealed record SpectrumRow(double[] Level, int[] Owner);

/// Keeps the last moments of the mix and of each instrument, so the stage can draw a spectrogram tinted by who owns
/// each frequency. The audio thread only writes into ring buffers; the UI thread does the FFTs (a few per frame).
public sealed class SpectrumTap
{
    public const int Size = 4096;
    readonly int rate;
    readonly float[] mix = new float[Size];
    readonly float[][] parts;
    readonly double[] now;
    float mixNow;
    int write;

    public SpectrumTap(int sampleRate)
    {
        rate = sampleRate;
        parts = InstrumentInfo.All.Select(_ => new float[Size]).ToArray();
        now = new double[parts.Length];
    }

    public int SampleRate => rate;

    // ---------- audio thread ----------

    public void Add(Instrument i, float y) => now[(int)i] += y;
    public void AddMix(float y) => mixNow = y;

    public void Advance()
    {
        var w = write;
        mix[w] = mixNow;
        for (var i = 0; i < parts.Length; i++) { parts[i][w] = (float)now[i]; now[i] = 0; }
        Volatile.Write(ref write, (w + 1) % Size);
    }

    // ---------- UI thread ----------

    /// The latest row, in `bands` log-spaced bands from 30 Hz to 16 kHz, using an FFT of `fft` samples.
    public SpectrumRow Compute(int bands = 96, int fft = 2048)
    {
        var end = Volatile.Read(ref write);
        var level = Analyse(mix, end, fft, bands);
        var owner = new int[bands];
        Array.Fill(owner, -1);
        var best = new double[bands];
        for (var i = 0; i < parts.Length; i++)
        {
            var l = Analyse(parts[i], end, fft, bands);
            for (var b = 0; b < bands; b++)
                if (l[b] > best[b] && l[b] > 0.08) { best[b] = l[b]; owner[b] = i; }
        }
        return new SpectrumRow(level, owner);
    }

    double[] Analyse(float[] ring, int end, int n, int bands)
    {
        var re = new double[n];
        var im = new double[n];
        for (var i = 0; i < n; i++)
        {
            var s = ring[((end - n + i) % Size + Size) % Size];
            re[i] = s * (0.5 - 0.5 * Math.Cos(2 * Math.PI * i / (n - 1)));
        }
        Fourier.Transform(re, im);
        var output = new double[bands];
        double lo = Math.Log(30), hi = Math.Log(Math.Min(16000, rate / 2.0));
        for (var b = 0; b < bands; b++)
        {
            var f0 = Math.Exp(lo + (hi - lo) * b / bands);
            var f1 = Math.Exp(lo + (hi - lo) * (b + 1) / bands);
            int k0 = Math.Max(1, (int)(f0 * n / rate)), k1 = Math.Max(k0 + 1, (int)Math.Ceiling(f1 * n / rate));
            double m = 0;
            for (var k = k0; k < k1 && k < n / 2; k++) m = Math.Max(m, Math.Sqrt(re[k] * re[k] + im[k] * im[k]));
            var db = 20 * Math.Log10(m / (n / 4.0) + 1e-9);
            output[b] = Math.Clamp((db + 80) / 80, 0, 1);
        }
        return output;
    }
}
