namespace Booth.Core.Breakdown;

/// Splits a spectrogram into what holds still in time (notes: harmonic) and what holds still across frequency (hits:
/// percussive), the way a DJ's stem tools start: a median across time and one across frequency (Fitzgerald, 2010).
static class Hpss
{
    /// For every frame and bin, the share of the sound that is percussive, 0..1. `mag` is frames × bins.
    /// `timeK` and `freqK` are the median lengths (odd).
    public static float[][] PercussiveMask(float[][] mag, int timeK, int freqK, CancellationToken ct = default)
    {
        var frames = mag.Length;
        var bins = frames == 0 ? 0 : mag[0].Length;
        var harmonic = new float[frames][];
        for (var f = 0; f < frames; f++) harmonic[f] = new float[bins];

        // Along time, one bin at a time.
        Parallel.For(0, bins, new ParallelOptions { CancellationToken = ct }, () => (Column: new float[frames], Window: new float[timeK]), (k, _, s) =>
        {
            for (var f = 0; f < frames; f++) s.Column[f] = mag[f][k];
            for (var f = 0; f < frames; f++) harmonic[f][k] = Median(s.Column, f, timeK, s.Window);
            return s;
        }, _ => { });

        // Along frequency, one frame at a time; the mask replaces the harmonic median in place.
        Parallel.For(0, frames, new ParallelOptions { CancellationToken = ct }, () => new float[freqK], (f, _, window) =>
        {
            var row = mag[f];
            var h = harmonic[f];
            for (var k = 0; k < bins; k++)
            {
                var p = Median(row, k, freqK, window);
                double hh = h[k] * (double)h[k], pp = p * (double)p;
                h[k] = (float)(pp + hh <= 1e-18 ? 0.5 : pp / (pp + hh));
            }
            return window;
        }, _ => { });
        return harmonic;
    }

    /// The median of `k` values of `x` around `at`, the edges repeated.
    static float Median(float[] x, int at, int k, float[] w)
    {
        var half = k / 2;
        var n = x.Length;
        for (var i = 0; i < k; i++) w[i] = x[Math.Clamp(at - half + i, 0, n - 1)];
        // Insertion sort: k is small.
        for (var i = 1; i < k; i++)
        {
            var v = w[i];
            var j = i - 1;
            while (j >= 0 && w[j] > v) { w[j + 1] = w[j]; j--; }
            w[j + 1] = v;
        }
        return w[half];
    }
}
