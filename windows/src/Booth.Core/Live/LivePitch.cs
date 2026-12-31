using Booth.Core.Audio;

namespace Booth.Core.Live;

/// Hears the note while it's being sung. It only looks back, about 30 ms, so it holds up nothing: the voice itself is passed on
/// at once and only a change of note is noticed a moment late.
public sealed class LivePitch
{
    const double LowHz = 65, HighHz = 1100;
    /// YIN's measure of how unlike the wave is to itself one vibration earlier: under this it's a note.
    const double Starts = 0.15, Holds = 0.3;
    readonly int rate, every, window, longest, shortest, hop;
    readonly Biquad low1, low2;
    readonly float[] past;
    readonly double[] unlike;
    int at, skip, wait;
    double power;

    /// One vibration, in samples of the incoming sound. 0 while there's no note.
    public double Period { get; private set; }
    public bool Voiced => Period > 0;
    public double Midi => Voiced ? 69 + 12 * Math.Log2(rate / Period / 440) : double.NaN;

    public LivePitch(int rate)
    {
        this.rate = rate;
        every = Math.Max(1, (int)Math.Round(rate / 12000.0));
        var r = (double)rate / every;
        shortest = (int)(r / HighHz);
        longest = (int)Math.Ceiling(r / LowHz);
        window = (int)(r * 0.016);
        hop = Math.Max(1, (int)(r * 0.0025));
        low1 = Biquad.LowPass(rate, 2500, 0.54);
        low2 = Biquad.LowPass(rate, 2500, 1.31);
        past = new float[2 * (window + longest + 2)];
        unlike = new double[longest + 2];
    }

    /// Feeds one sample. True when the note was looked at again.
    public bool Feed(float x)
    {
        var y = low2.Process(low1.Process(x));
        if (++skip < every) return false;
        skip = 0;
        // Written twice, half the buffer apart, so the newest stretch is always in one piece.
        var half = past.Length / 2;
        past[at] = past[at + half] = y;
        if (++at == half) at = 0;
        if (++wait < hop) return false;
        wait = 0;
        Look(past.AsSpan(at, half));
        return true;
    }

    void Look(ReadOnlySpan<float> x)
    {
        var end = x.Length;
        var now = x[(end - window)..];
        power = 0;
        foreach (var v in now) power += v * v;
        // About -60 dB: quieter than anyone sings.
        if (power / window < 1e-6) { Period = 0; return; }
        double sum = 0;
        for (var lag = 1; lag <= longest + 1; lag++)
        {
            var d = Difference(now, x.Slice(end - window - lag, window));
            sum += d;
            unlike[lag] = d * lag / Math.Max(sum, 1e-12);
        }
        var limit = Voiced ? Holds : Starts;
        var best = 0;
        // Stay with the note being sung if it still fits; otherwise the shortest vibration that fits.
        if (Voiced)
        {
            var c = Period / every;
            int from = Math.Max(shortest, (int)(c * 0.89)), to = Math.Min(longest, (int)Math.Ceiling(c * 1.12));
            for (var lag = from; lag <= to; lag++) if (best == 0 || unlike[lag] < unlike[best]) best = lag;
            if (best > 0 && unlike[best] > Starts) best = 0;
        }
        for (var lag = shortest; best == 0 && lag <= longest; lag++)
        {
            if (unlike[lag] >= limit) continue;
            while (lag < longest && unlike[lag + 1] < unlike[lag]) lag++;
            best = lag;
        }
        if (best == 0) { Period = 0; return; }
        double a = unlike[best - 1], b = unlike[best], e = unlike[best + 1], curve = a - 2 * b + e;
        var found = (best + (curve > 1e-9 ? Math.Clamp((a - e) / (2 * curve), -0.5, 0.5) : 0)) * every;
        // The last bit of steadiness: a small step is followed most of the way, a new note at once.
        Period = Voiced && Math.Abs(found / Period - 1) < 0.02 ? Period + 0.6 * (found - Period) : found;
    }

    static double Difference(ReadOnlySpan<float> a, ReadOnlySpan<float> b)
    {
        var sum = System.Numerics.Vector<float>.Zero;
        var n = System.Numerics.Vector<float>.Count;
        var i = 0;
        for (; i <= a.Length - n; i += n)
        {
            var d = new System.Numerics.Vector<float>(a[i..]) - new System.Numerics.Vector<float>(b[i..]);
            sum += d * d;
        }
        double s = System.Numerics.Vector.Sum(sum);
        for (; i < a.Length; i++) s += (a[i] - b[i]) * (a[i] - b[i]);
        return s;
    }
}
