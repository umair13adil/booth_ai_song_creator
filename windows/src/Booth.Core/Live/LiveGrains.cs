namespace Booth.Core.Live;

/// The last moments of the singer's voice, and where in it the vocal cords last struck.
sealed class LiveInput
{
    readonly float[] ring = new float[16384];
    const int Mask = 16383;
    /// How many samples have come in.
    public long Now { get; private set; }

    public void Add(float x) => ring[Now++ & Mask] = x;
    public float this[long i] => i < 0 || i >= Now || i < Now - ring.Length ? 0 : ring[i & Mask];

    /// Between samples (cubic). Needs two samples after `p`.
    public float At(double p)
    {
        var i = (long)Math.Floor(p);
        var f = (float)(p - i);
        float a = this[i - 1], b = this[i], c = this[i + 1], d = this[i + 2];
        return b + 0.5f * f * (c - a + f * (2 * a - 5 * b + 4 * c - d + f * (3 * (b - c) + d - a)));
    }

    /// The latest burst (the bright start of a vibration), from the last two vibrations.
    public double Burst(double period)
    {
        const int parts = 24;
        double re = 0, im = 0;
        var step = period / parts;
        for (var k = 1; k <= 2 * parts; k++)
        {
            var i = (long)(Now - 1 - k * step);
            double d = this[i] - this[i - 1];
            var angle = -2 * Math.PI * (k % parts) / parts;
            re += d * d * Math.Cos(angle);
            im += d * d * Math.Sin(angle);
        }
        return Now - 1 + Math.Atan2(im, re) / (2 * Math.PI) * period;
    }
}

/// Sings the incoming voice on another note or with another size of throat, as it comes in: the voice is cut into one grain per
/// vibration, and the grains are laid out again closer together, further apart, squeezed or stretched. A grain is started before all
/// of it has been sung, so the voice is held up by at most about one vibration: 3 to 5 ms for high voices, up to 10 for low ones.
sealed class LiveGrains(LiveInput input, int rate)
{
    struct Grain { public double To, From, Before, After, Step; public float Gain; public bool On; }
    readonly Grain[] grains = new Grain[8];
    int newest;
    double next = -1, from, late;
    uint dice = 0x9E3779B9;
    bool odd;

    /// How long the voice is held up, in samples, evened out.
    public double Late => late;

    double Dice() { dice ^= dice << 13; dice ^= dice >> 17; dice ^= dice << 5; return dice / (double)uint.MaxValue; }

    /// The next sample. `period` is 0 where there's no note: breath and consonants, which keep their pitch.
    public float Next(double period, double ratio, double size, double rasp)
    {
        double now = input.Now - 1;
        if (next < 0) { next = now; from = now; }
        if (now >= next) Start(period, ratio, size, rasp);
        var y = 0f;
        for (var k = 0; k < grains.Length; k++)
        {
            ref var g = ref grains[k];
            if (!g.On) continue;
            var d = now - g.To;
            if (d >= g.After) { g.On = false; continue; }
            if (d <= -g.Before) continue;
            var w = 0.5f + 0.5f * MathF.Cos((float)(Math.PI * d / (d < 0 ? g.Before : g.After)));
            y += w * g.Gain * input.At(g.From + d * g.Step);
        }
        return y;
    }

    /// The middle of the newest grain is now: this is the last moment to say when the next one comes.
    void Start(double period, double ratio, double size, double rasp)
    {
        var sung = period > 0;
        // Breath and consonants pass as they are: s and t from another mouth sound like a lisp, and the first moment of a note,
        // before it's recognised, would turn to gravel.
        if (!sung) size = 1;
        var source = sung ? period : rate * 0.004;
        var gap = source / (sung ? ratio : 1);
        if (sung && rasp > 0) gap *= 1 + 0.05 * rasp * (Dice() - 0.5);
        var half = Math.Min(gap, source / size);
        ref var last = ref grains[newest];
        if (last.On) last.After = half;

        var to = next + gap;
        // The least it must be behind for every sample of the grain to have been sung by the time it's needed.
        var least = 3 + (size > 1 ? half * (size - 1) : half * (1 - size));
        var mark = from + source;
        if (sung)
        {
            // Drift towards the bursts, very slowly: neighbouring grains must fit each other exactly, or the voice turns rough.
            var off = input.Burst(source) - mark;
            off -= Math.Round(off / source) * source;
            mark += 0.01 * off;
        }
        // Whole vibrations are repeated or left out to stay just behind the singer.
        if (to - mark < least) mark -= Math.Ceiling((least - (to - mark)) / source) * source;
        else if (to - mark >= least + source) mark += Math.Floor((to - mark - least) / source) * source;
        from = mark;
        late += 0.02 * (to - mark - late);

        odd = !odd;
        var gain = Math.Sqrt(Math.Clamp(gap / half, 1, 4));
        if (sung && rasp > 0) gain *= 1 - rasp * (odd ? 0.55 : 0) - 0.3 * rasp * Dice();
        newest = (newest + 1) % grains.Length;
        grains[newest] = new Grain { To = to, From = mark, Before = half, After = half, Step = size, Gain = (float)gain, On = true };
        next = to;
    }
}
