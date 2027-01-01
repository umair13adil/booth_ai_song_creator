namespace Booth.Core.Orchestra;

/// Booth's own cinematic sounds: string ensemble, low brass, taiko drums, a hybrid pulse synth and a piano, made
/// with a few oscillators and filters so the orchestra plays with nothing downloaded. The sound pack (samples) can
/// replace these later; the agents and the board don't change.
public sealed class OrchestraVoice
{
    readonly double rate, freq, vel, lengthSeconds;
    readonly bool accent, longNote;
    readonly int midi;
    double t, lp, lp2, releaseAt = -1;
    readonly double[] phase = new double[4];
    uint noise;

    public Instrument Instrument { get; }
    public bool Done { get; private set; }
    public double Pan { get; }

    public OrchestraVoice(Instrument instrument, int midi, int velocity, double lengthSeconds, bool accent, int sampleRate, uint seed = 1)
    {
        Instrument = instrument;
        this.midi = midi;
        rate = sampleRate;
        vel = Math.Clamp(velocity / 127.0, 0, 1);
        this.lengthSeconds = Math.Max(0.03, lengthSeconds);
        this.accent = accent;
        longNote = lengthSeconds > 0.45;
        freq = 440 * Math.Pow(2, (midi - 69) / 12.0);
        noise = seed * 2654435761u + 12345;
        for (var i = 0; i < phase.Length; i++) phase[i] = (seed * (i + 1) * 0.618) % 1;
        Pan = instrument switch
        {
            Instrument.Strings => -0.3, Instrument.Brass => 0.25, Instrument.Piano => 0.35, _ => 0,
        };
    }

    /// How much of the voice goes to the hall.
    public double Send => Instrument switch
    {
        Instrument.Strings => 0.35, Instrument.Brass => 0.3, Instrument.Piano => 0.4, Instrument.Percussion => 0.22, _ => 0.12,
    };

    public void Release() { if (releaseAt < 0) releaseAt = t; }

    double Noise()
    {
        noise ^= noise << 13; noise ^= noise >> 17; noise ^= noise << 5;
        return noise / (double)uint.MaxValue * 2 - 1;
    }

    double Saw(int i, double f)
    {
        phase[i] += f / rate;
        if (phase[i] >= 1) phase[i] -= 1;
        return 2 * phase[i] - 1;
    }

    double Sine(int i, double f)
    {
        phase[i] += f / rate;
        if (phase[i] >= 1) phase[i] -= 1;
        return Math.Sin(2 * Math.PI * phase[i]);
    }

    /// Attack, then hold, then a release that ends the voice.
    double Envelope(double attack, double release)
    {
        var a = attack <= 0 ? 1 : Math.Min(1, t / attack);
        if (t >= lengthSeconds) Release();
        if (releaseAt < 0) return a;
        var g = 1 - (t - releaseAt) / release;
        if (g <= 0) { Done = true; return 0; }
        return a * g * g;
    }

    static double OnePole(ref double state, double x, double cutoff, double rate)
    {
        var k = 1 - Math.Exp(-2 * Math.PI * Math.Min(cutoff, rate * 0.45) / rate);
        state += k * (x - state);
        return state;
    }

    public double Next()
    {
        var dt = 1 / rate;
        double y;
        switch (Instrument)
        {
            case Instrument.Strings:
            {
                // Three detuned saws through two low-pass stages: a section, not a single player.
                var raw = (Saw(0, freq * 0.997) + Saw(1, freq) + Saw(2, freq * 1.004)) / 3;
                var cutoff = 600 + 3200 * vel + (longNote ? 800 * Math.Min(1, t / 0.6) : 0);
                y = OnePole(ref lp2, OnePole(ref lp, raw, cutoff, rate), cutoff * 1.5, rate);
                y *= Envelope(longNote ? 0.09 : 0.006, longNote ? 0.35 : 0.09) * vel * 0.55;
                break;
            }
            case Instrument.Brass:
            {
                // Two saws and a sine sub; the filter swells open like a horn section leaning in.
                var raw = 0.45 * (Saw(0, freq) + Saw(1, freq * 1.003)) + 0.35 * Sine(2, freq / 2);
                var open = Math.Min(1, t / (accent ? 0.12 : 0.35));
                y = OnePole(ref lp2, OnePole(ref lp, raw, 250 + (1400 + 1600 * vel) * open, rate), 2500, rate);
                y = Math.Tanh(y * (accent ? 2.2 : 1.4)) * Envelope(accent ? 0.02 : 0.07, 0.3) * vel * 0.5;
                break;
            }
            case Instrument.Synth:
            {
                if (accent && midi < 40)
                {
                    // The low "braam": stacked saws an octave apart, filter slowly opening, driven hard.
                    var raw = Saw(0, freq) + Saw(1, freq * 2.005) + 0.6 * Saw(2, freq * 0.5);
                    y = Math.Tanh(OnePole(ref lp, raw, 120 + 900 * Math.Min(1, t / 0.8), rate) * 2.5) * Envelope(0.01, 0.6) * vel * 0.45;
                }
                else
                {
                    var raw = 0.6 * Saw(0, freq) + 0.4 * (Sine(1, freq) > 0 ? 1 : -1);
                    var cutoff = 180 + 1400 * vel * Math.Exp(-t * 9);
                    y = OnePole(ref lp2, OnePole(ref lp, raw, cutoff, rate), cutoff * 2, rate) * Envelope(0.003, 0.06) * vel * 0.6;
                }
                break;
            }
            case Instrument.Piano:
            {
                // A few partials that decay at their own speeds, and a small hammer.
                var d = Math.Exp(-t * (1.2 + freq / 900));
                y = (Sine(0, freq) * 0.6 + Sine(1, freq * 2.001) * 0.25 * Math.Exp(-t * 2) + Sine(2, freq * 3.003) * 0.12 * Math.Exp(-t * 4)) * d;
                if (t < 0.008) y += Noise() * 0.15 * (1 - t / 0.008);
                if (d < 0.002) Done = true;
                y *= Envelope(0.002, 0.35) * vel * 0.5;
                break;
            }
            default:
                y = Drum() * vel;
                break;
        }
        t += dt;
        return y;
    }

    double Drum()
    {
        switch (midi)
        {
            case 49:
            {
                // Cymbal swell: bright noise rising to the end of the note, then gone.
                var rise = Math.Min(1, t / lengthSeconds);
                var n = Noise();
                var hp = n - OnePole(ref lp, n, 3000, rate);
                if (t > lengthSeconds + 0.08) Done = true;
                return hp * rise * rise * (t > lengthSeconds ? Math.Max(0, 1 - (t - lengthSeconds) / 0.08) : 1) * 0.35;
            }
            case 39:
            {
                // Ensemble hit: a low body and a burst of filtered noise.
                var env = Math.Exp(-t * 9);
                if (env < 0.001) Done = true;
                return (Sine(0, 70 * (1 + Math.Exp(-t * 40))) * 0.7 + OnePole(ref lp, Noise(), 2200, rate) * 0.8) * env * (accent ? 1.2 : 0.9);
            }
            default:
            {
                // Taiko and toms: a pitch drop on a sine, a skin slap, a long boom for the low drum.
                var (hi, lo, decay) = midi switch { 35 => (110.0, 48.0, 1.6), 36 => (180.0, 85.0, 3.2), _ => (150.0, 80.0, 3.0) };
                var f = lo + (hi - lo) * Math.Exp(-t * 28);
                var env = Math.Exp(-t * decay);
                if (env < 0.001) Done = true;
                var slap = t < 0.02 ? OnePole(ref lp, Noise(), 1800, rate) * (1 - t / 0.02) : 0;
                return Math.Tanh((Sine(0, f) * 0.9 + slap * 0.6) * env * (accent ? 1.6 : 1.2)) * 0.8;
            }
        }
    }
}
