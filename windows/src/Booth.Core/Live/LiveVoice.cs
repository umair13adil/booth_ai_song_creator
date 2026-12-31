using Booth.Core.Audio;

namespace Booth.Core.Live;

/// One live sound at work: a microphone in, the changed voice out on both sides, sample by sample. Makes nothing new in memory
/// while it runs, because a pause to tidy up memory would be heard.
public sealed class LiveVoice
{
    readonly LiveSettings s;
    readonly int rate;
    readonly Biquad rumble, body, presence, air, breath, lowCut;
    readonly LivePitch pitch;
    readonly LiveInput input = new();
    readonly LiveGrains lead;
    readonly (LiveCopy Copy, LiveGrains Grains, Delay Later, float Left, float Right)[] copies;
    readonly double size, rasp, breathing, ring, speed;
    readonly double[] copyRatios;
    readonly int octaves;
    readonly bool plain;
    readonly bool[] notes;
    readonly int[] scale;
    readonly bool manyNotes;
    readonly Delay echoLeft, echoRight, comb;
    readonly Biquad echoDark;
    readonly LiveReverb? room;
    readonly float echo, repeat, wet;
    double gate, level, loud, limit = 1, move, combLag;
    double ratio = 1, squeezeGain = 1;
    float breathLevel;
    int? target;
    uint dice = 2463534242;

    /// The note being sung and the one the voice is taken to, as MIDI numbers. NaN without a note.
    public double Sung { get; private set; } = double.NaN;
    public double Heard { get; private set; } = double.NaN;
    /// How long this sound holds the voice up, in seconds.
    public double Delay => plain ? 0 : lead.Late / rate;

    public LiveVoice(LiveSettings settings, int rate)
    {
        s = settings;
        this.rate = rate;
        var a = Math.Clamp(s.Amount, 0, 1);
        var v = s.Sound;
        size = Math.Pow(v.Size, a);
        rasp = v.Rasp * a;
        breathing = v.Air * a;
        ring = v.Ring * a;
        speed = s.SpeedMs < 1 ? 1 : 1 - Math.Exp(-Hop / (s.SpeedMs / 1000));
        notes = s.Notes.Count == 12 && s.Notes.Any(n => n) ? [.. s.Notes] : [.. Enumerable.Repeat(true, 12)];
        scale = [.. Enumerable.Range(0, 128).Where(n => notes[n % 12])];
        manyNotes = notes.Count(n => n) > 8;
        rumble = Biquad.HighPass(rate, 75);
        body = Biquad.LowShelf(rate, 220, v.BodyDb * a);
        presence = Biquad.Peak(rate, 3200, v.PresenceDb * a, 1.1);
        air = Biquad.HighShelf(rate, 9000, v.AirDb * a);
        breath = Biquad.HighPass(rate, 2800);
        lowCut = Biquad.HighPass(rate, 160);
        pitch = new LivePitch(rate);
        lead = new LiveGrains(input, rate);
        copies = [.. v.Copies.Select(c =>
        {
            var angle = (c.Pan + 1) * Math.PI / 4;
            var g = c.Gain * a * 1.414;
            return (c, new LiveGrains(input, rate), new Delay((int)(rate * c.DelayMs / 1000) + 2), (float)(g * Math.Cos(angle)), (float)(g * Math.Sin(angle)));
        })];
        copyRatios = [.. copies.Select(_ => 1.0)];
        octaves = a >= 0.5 ? 12 * v.Octaves : 0;
        // With nothing to change, the voice goes straight through.
        plain = s.Tune <= 0.01 && octaves == 0 && Math.Abs(size - 1) < 0.002 && rasp <= 0 && ring <= 0;
        var space = Math.Clamp(s.Space, 0, 2);
        echo = (float)(v.Echo * space);
        repeat = (float)Math.Min(0.55, 0.15 + v.Echo * space);
        echoLeft = new Delay((int)(rate * v.EchoMs / 1000));
        echoRight = new Delay((int)(rate * v.EchoMs / 1000));
        echoDark = Biquad.LowPass(rate, 4500);
        wet = (float)(v.Room * space);
        room = wet > 0 ? new LiveReverb(rate, 0.7 + 0.28 * v.RoomSize, 0.35) : null;
        comb = new Delay(rate / 60);
    }

    /// How often LivePitch looks.
    const double Hop = 0.0025;

    public void Process(ReadOnlySpan<float> mic, Span<float> left, Span<float> right)
    {
        for (var i = 0; i < mic.Length; i++)
        {
            var x = rumble.Process(float.IsFinite(mic[i]) ? mic[i] : 0);
            // Between lines the room is turned down, or the evening-out below would bring it up.
            level = Math.Max(Math.Abs(x), level * (1 - 1.0 / (0.06 * rate)));
            var open = level > 0.004 ? 1 : Math.Max(0.15, level / 0.004);
            gate += (open - gate) * (open > gate ? 1.0 / (0.001 * rate) : 1.0 / (0.08 * rate));
            x *= (float)gate;

            input.Add(x);
            if (pitch.Feed(x)) Follow();
            var y = plain ? x : lead.Next(pitch.Period, ratio, size, rasp);

            if (ring > 0) y = Ring(y);
            if (breathing > 0)
            {
                // Breath follows the voice: louder where it is, and gone with it.
                dice ^= dice << 13; dice ^= dice >> 17; dice ^= dice << 5;
                breathLevel += (Math.Abs(x) - breathLevel) * (float)(1 / (0.006 * rate));
                y = y * (float)(1 - 0.35 * breathing) + breath.Process((dice / (float)uint.MaxValue - 0.5f) * 3.2f * breathLevel * (float)breathing);
            }
            if (rasp > 0) y += (float)(0.5 * rasp) * (MathF.Tanh(5 * y) / 3 - y);

            y = Even(air.Process(presence.Process(body.Process(y))));
            float l = y, r = y;
            for (var k = 0; k < copies.Length; k++)
            {
                var (c, grains, later, gl, gr) = copies[k];
                var z = later.Pass(grains.Next(pitch.Period, copyRatios[k], size * c.Size, 0));
                l += z * gl * (float)squeezeGain;
                r += z * gr * (float)squeezeGain;
            }
            if (echo > 0)
            {
                float el = echoLeft.Read(), er = echoRight.Read();
                echoLeft.Pass(echoDark.Process(lowCut.Process(y) + er * repeat));
                echoRight.Pass(el * repeat + 0.3f * y);
                l += el * echo;
                r += er * echo;
            }
            if (room is not null)
            {
                var (wl, wr) = room.Next((l + r) * 0.5f);
                l += wl * wet;
                r += wr * wet;
            }
            // Never over -1 dB: this goes straight to someone's ears.
            var peak = Math.Max(Math.Abs(l), Math.Abs(r));
            limit = Math.Min(1, limit + (1 - limit) / (0.1 * rate));
            if (peak * limit > 0.89) limit = 0.89 / peak;
            left[i] = l * (float)limit;
            right[i] = r * (float)limit;
        }
    }

    /// Loud and soft words brought closer together.
    float Even(float y)
    {
        var a = Math.Abs(y);
        loud += (a - loud) * (a > loud ? 1.0 / (0.004 * rate) : 1.0 / (0.09 * rate));
        var over = 20 * Math.Log10(loud + 1e-9) + 14 + 14 * s.Sound.Smooth;
        var squeeze = over > 0 ? -over * (1 - 1 / (1.4 + 3.6 * s.Sound.Smooth)) : 0;
        squeezeGain = Math.Pow(10, (squeeze + 7 * s.Sound.Smooth) / 20);
        return y * (float)squeezeGain;
    }

    /// A tube that rings on the note being sung.
    float Ring(float y)
    {
        var lag = Math.Min(comb.Length - 3, pitch.Voiced ? pitch.Period / ratio : rate / 110.0);
        combLag = combLag == 0 ? lag : combLag + (lag - combLag) * (1.0 / (0.004 * rate));
        var back = comb.Back(combLag);
        comb.Pass(y + 0.78f * back);
        return y * (float)(1 - 0.5 * ring) + back * (float)(0.5 * ring);
    }

    /// The note was looked at again: decide where the voice should be.
    void Follow()
    {
        var midi = Sung = pitch.Midi;
        if (double.IsNaN(midi)) { Heard = double.NaN; target = null; return; }
        if (s.Tune > 0.01)
        {
            var best = scale[0];
            foreach (var n in scale) if (Math.Abs(n - midi) < Math.Abs(best - midi)) best = n;
            // Stay on a note until the voice has clearly left it, or vibrato would make it flicker.
            var starting = target is null;
            if (target is not { } t || Math.Abs(t - midi) > Math.Abs(best - midi) + 0.25) target = best;
            // Weaker settings also go only part of the way.
            var to = Math.Clamp((target.Value - midi) * Math.Min(1, s.Tune * 1.6), -3, 3);
            if (starting) move *= 0.5;
            move += (to - move) * speed;
        }
        else move = 0;
        var up = move + octaves;
        Heard = midi + up;
        ratio = Math.Pow(2, up / 12);
        for (var k = 0; k < copies.Length; k++)
        {
            var c = copies[k].Copy;
            copyRatios[k] = Math.Pow(2, (up + 12 * c.Octaves + c.Cents / 100 + (c.ScaleSteps == 0 ? 0 : Step(c.ScaleSteps))) / 12);
        }
    }

    /// Semitones to the note so many steps up the scale. Without a scale of the song's own there's no safe harmony, so it's a plain double.
    int Step(int steps)
    {
        if (target is not { } t || manyNotes) return 0;
        var i = Array.IndexOf(scale, t);
        return i < 0 || i + steps < 0 || i + steps >= scale.Length ? 0 : scale[i + steps] - t;
    }
}

/// Sound kept for later.
sealed class Delay(int samples)
{
    readonly float[] buf = new float[Math.Max(1, samples)];
    int at;
    public int Length => buf.Length;
    public float Read() => buf[at];
    /// Puts one in and gives the one from `samples` ago.
    public float Pass(float x)
    {
        var y = buf[at];
        buf[at] = x;
        if (++at == buf.Length) at = 0;
        return y;
    }
    /// The sound `lag` samples ago.
    public float Back(double lag)
    {
        var p = at - lag;
        if (p < 0) p += buf.Length;
        var i = (int)p;
        var f = (float)(p - i);
        return buf[i % buf.Length] * (1 - f) + buf[(i + 1) % buf.Length] * f;
    }
}
