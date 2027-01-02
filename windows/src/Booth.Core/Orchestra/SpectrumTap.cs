using Booth.Core.Audio;

namespace Booth.Core.Orchestra;

/// One row of the spectrogram: how loud each frequency band is (0..1), and which instrument is loudest there.
public sealed record SpectrumRow(double[] Level, int[] Owner);

/// Keeps the last moments of the mix and of each instrument, so the stage can draw a spectrogram tinted by who owns
/// each frequency. The audio thread only writes into ring buffers; the UI thread does the FFTs (a few per frame).
public sealed class SpectrumTap
{
    public const int Size = 4096;
    /// Envelope history: one peak per block for each instrument, and the mix's lowest and highest sample per block.
    public const int History = 512;
    readonly int block;
    readonly float[][] env;
    readonly float[] mixLow = new float[History], mixHigh = new float[History];
    readonly float[] envNow;
    float lowNow, highNow;
    int blockFill, envWrite;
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
        block = Math.Max(64, sampleRate / 120);
        env = InstrumentInfo.All.Select(_ => new float[History]).ToArray();
        envNow = new float[parts.Length];
    }

    /// Seconds of history the envelope holds.
    public double HistorySeconds => (double)History * block / rate;

    public int SampleRate => rate;

    // ---------- audio thread ----------

    public void Add(Instrument i, float y) => now[(int)i] += y;
    public void AddMix(float y) => mixNow = y;

    public void Advance()
    {
        var w = write;
        mix[w] = mixNow;
        for (var i = 0; i < parts.Length; i++)
        {
            parts[i][w] = (float)now[i];
            envNow[i] = Math.Max(envNow[i], Math.Abs((float)now[i]));
            now[i] = 0;
        }
        lowNow = Math.Min(lowNow, mixNow);
        highNow = Math.Max(highNow, mixNow);
        Volatile.Write(ref write, (w + 1) % Size);
        if (++blockFill < block) return;
        blockFill = 0;
        var e = envWrite;
        for (var i = 0; i < parts.Length; i++) { env[i][e] = envNow[i]; envNow[i] = 0; }
        mixLow[e] = lowNow; mixHigh[e] = highNow;
        lowNow = highNow = 0;
        Volatile.Write(ref envWrite, (e + 1) % History);
    }

    /// The last `count` blocks, oldest first: each instrument's peak, and the mix's low and high. For the live waveform.
    public (float[][] Parts, float[] Low, float[] High) Envelope(int count = History)
    {
        count = Math.Clamp(count, 1, History);
        var end = Volatile.Read(ref envWrite);
        var p = env.Select(_ => new float[count]).ToArray();
        var lo = new float[count];
        var hi = new float[count];
        for (var k = 0; k < count; k++)
        {
            var j = ((end - count + k) % History + History) % History;
            for (var i = 0; i < p.Length; i++) p[i][k] = env[i][j];
            lo[k] = mixLow[j]; hi[k] = mixHigh[j];
        }
        return (p, lo, hi);
    }

    /// The last `count` samples of the mix, oldest first: the real waveform, for a close-up.
    public float[] Recent(int count = 1024)
    {
        count = Math.Clamp(count, 1, Size);
        var end = Volatile.Read(ref write);
        var output = new float[count];
        for (var k = 0; k < count; k++) output[k] = mix[((end - count + k) % Size + Size) % Size];
        return output;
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
