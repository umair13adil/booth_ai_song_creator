namespace Booth.Core.Live;

/// Between the microphone and the headphones. They run on two clocks that never quite agree, often at two different rates, and
/// hand sound over in lumps. This keeps just enough waiting to never run dry, and bends the speed by a hair (less than 5 cents) instead of dropping or
/// repeating anything. One thread at a time.
public sealed class LiveQueue
{
    const int Taps = 16, Phases = 256;
    readonly float[] ring = new float[1 << 16];
    readonly float[][] table;
    readonly double ratio, inRate, outRate;
    long wrote;
    double read, bend, margin, lumpAt, sum, jump;
    int lump, looks;
    long sinceLook, calm;
    bool running;

    /// Times the headphones wanted sound that hadn't arrived.
    public int Dry { get; private set; }
    /// Sound waiting, in seconds.
    public double Waiting => Math.Max(0, wrote - read) / inRate;

    public LiveQueue(int inRate, int outRate)
    {
        (this.inRate, this.outRate) = (inRate, outRate);
        ratio = (double)inRate / outRate;
        margin = inRate * 0.001;
        var cut = Math.Min(1, 1 / ratio) * 0.95;
        table = [.. Enumerable.Range(0, Phases + 1).Select(p =>
        {
            var f = Enumerable.Range(0, Taps).Select(k =>
            {
                var d = k - Taps / 2 + 1 - (double)p / Phases;
                var sinc = Math.Abs(d) < 1e-9 ? cut : Math.Sin(Math.PI * d * cut) / (Math.PI * d);
                return sinc * (0.5 + 0.5 * Math.Cos(Math.PI * Math.Clamp(d / (Taps / 2 + 0.5), -1, 1)));
            }).ToArray();
            var sum = f.Sum();
            return f.Select(v => (float)(v / sum)).ToArray();
        })];
    }

    /// `time` is when it arrived, in seconds on any clock that both calls use.
    public void Write(ReadOnlySpan<float> x, double time)
    {
        foreach (var v in x) ring[wrote++ & (ring.Length - 1)] = v;
        lump = Math.Max(lump, x.Length);
        lumpAt = time;
    }

    /// Fills `y` at the headphones' rate. False when there wasn't enough: the rest is silence.
    public bool Read(Span<float> y, double time)
    {
        const int ahead = Taps / 2 + 1;
        // What the microphone has heard by now, counting the lump it hasn't handed over yet: this moves evenly, so it can be steered by.
        var heard = wrote + Math.Clamp((time - lumpAt) * inRate, 0, lump);
        // Worst case, that whole lump is still missing when the headphones ask.
        var behind = lump + y.Length * ratio + ahead + margin;
        if (!running)
        {
            if (lump == 0 || wrote < behind) { y.Clear(); return false; }
            read = heard - behind;
            running = true;
        }
        sum += heard - read - behind;
        looks++;
        var step = ratio * (1 + bend);
        for (var i = 0; i < y.Length; i++)
        {
            if ((long)(read + jump) + ahead > wrote)
            {
                y[i..].Clear();
                Dry++;
                running = false;
                margin = Math.Min(margin + inRate * 0.002, inRate * 0.02);
                (sum, looks, sinceLook, calm, bend, jump) = (0, 0, 0, 0, 0, 0);
                return false;
            }
            y[i] = At(read);
            if (jump > 0) y[i] += (At(read + jump) - y[i]) * (i + 1) / y.Length;
            read += step;
        }
        read += jump;
        jump = 0;
        Look(y.Length);
        return true;
    }

    float At(double p)
    {
        var at = (long)p;
        var f = table[(int)((p - at) * Phases + 0.5)];
        var sum = 0f;
        for (var k = 0; k < Taps; k++) sum += f[k] * ring[(at - Taps / 2 + 1 + k) & (ring.Length - 1)];
        return sum;
    }

    void Look(int frames)
    {
        if ((sinceLook += frames) < outRate * 0.25) return;
        var spare = sum / looks;
        // A pile left from a hiccup would take a minute to bend away: slide over to the newest sound instead.
        if (spare > inRate * 0.008) (jump, spare) = (spare, 0);
        bend = Math.Clamp(spare / (inRate * 1.5), -0.0025, 0.0025);
        // After half a minute without running dry, try again with a little less waiting.
        calm += sinceLook;
        if (calm > outRate * 30 && margin > inRate * 0.0015) { margin = Math.Max(margin - inRate * 0.0005, inRate * 0.001); calm = 0; }
        (sum, looks, sinceLook) = (0, 0, 0);
    }
}
