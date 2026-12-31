using Booth.Core.Audio;

namespace Booth.Core.Live;

/// The same room as Booth's Reverb, one sample at a time.
sealed class LiveReverb(int rate, double size, double damp)
{
    readonly (Reverb.Comb[] Combs, Reverb.Allpass[] Allpasses) left = Reverb.Side(0, rate, size, damp), right = Reverb.Side(1, rate, size, damp);

    public (float Left, float Right) Next(float x) => (One(left, x * 0.04f), One(right, x * 0.04f));

    static float One((Reverb.Comb[] Combs, Reverb.Allpass[] Allpasses) side, float x)
    {
        var s = 0f;
        foreach (var c in side.Combs) s += c.Process(x);
        foreach (var a in side.Allpasses) s = a.Process(s);
        return s;
    }
}
