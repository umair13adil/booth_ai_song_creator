using Booth.Core.Audio;

namespace Booth.Core.Acapella;

/// Turns 8 seconds of stereo sound into the picture the voice model reads, and back. The sizes are the model's own.
public static class SongSpectrum
{
    public const int Rate = 44100, Size = 2048, Hop = 441, Bins = Size / 2 + 1, Frames = 801, Samples = Hop * (Frames - 1);
    public const int Length = 4 * Bins * Frames;
    static readonly double[] Window = [.. Enumerable.Range(0, Size).Select(i => 0.5 - 0.5 * Math.Cos(2 * Math.PI * i / Size))];

    /// Left and right go through one transform, as its real and imaginary half.
    public static void Forward(float[] left, float[] right, float[] spectrum) => Parallel.For(0, Frames, () => (Re: new double[Size], Im: new double[Size]), (f, _, w) =>
    {
        for (var i = 0; i < Size; i++)
        {
            var at = f * Hop + i - Size / 2;
            // Past the ends the sound is mirrored.
            if (at < 0) at = -at;
            if (at >= Samples) at = 2 * (Samples - 1) - at;
            (w.Re[i], w.Im[i]) = (left[at] * Window[i], right[at] * Window[i]);
        }
        Fourier.Transform(w.Re, w.Im);
        for (var b = 0; b < Bins; b++)
        {
            var m = (Size - b) % Size;
            spectrum[b * Frames + f] = (float)((w.Re[b] + w.Re[m]) / 2);
            spectrum[(Bins + b) * Frames + f] = (float)((w.Im[b] - w.Im[m]) / 2);
            spectrum[(2 * Bins + b) * Frames + f] = (float)((w.Im[b] + w.Im[m]) / 2);
            spectrum[(3 * Bins + b) * Frames + f] = (float)((w.Re[m] - w.Re[b]) / 2);
        }
        return w;
    }, _ => { });

    public static void Back(float[] spectrum, float[] left, float[] right)
    {
        var parts = new float[Frames][];
        Parallel.For(0, Frames, f =>
        {
            double[] re = new double[Size], im = new double[Size];
            for (var b = 0; b < Bins; b++)
            {
                double lr = spectrum[b * Frames + f], li = spectrum[(Bins + b) * Frames + f], rr = spectrum[(2 * Bins + b) * Frames + f], ri = spectrum[(3 * Bins + b) * Frames + f];
                if (b is 0 or Size / 2) li = ri = 0;
                // left + i·right, turned round so the forward transform can be used to go back.
                (re[b], im[b]) = (lr - ri, -(li + rr));
                if (b is > 0 and < Size / 2) (re[Size - b], im[Size - b]) = (lr + ri, -(rr - li));
            }
            Fourier.Transform(re, im);
            var p = parts[f] = new float[2 * Size];
            for (var i = 0; i < Size; i++) (p[i], p[Size + i]) = ((float)(re[i] / Size * Window[i]), (float)(-im[i] / Size * Window[i]));
        });
        var norm = new double[Samples];
        Array.Clear(left);
        Array.Clear(right);
        for (var f = 0; f < Frames; f++)
            for (var i = 0; i < Size; i++)
            {
                var at = f * Hop + i - Size / 2;
                if (at < 0 || at >= Samples) continue;
                left[at] += parts[f][i];
                right[at] += parts[f][Size + i];
                norm[at] += Window[i] * Window[i];
            }
        for (var i = 0; i < Samples; i++) { left[i] = (float)(left[i] / norm[i]); right[i] = (float)(right[i] / norm[i]); }
    }
}
