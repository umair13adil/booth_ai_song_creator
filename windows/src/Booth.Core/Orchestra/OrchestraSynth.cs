namespace Booth.Core.Orchestra;

/// Booth's own cinematic sounds: strings, cellos and basses, horns, low brass, woodwinds, timpani, taiko drums, harp,
/// choir, a hybrid pulse synth and a piano, made
/// with a few oscillators and filters so the orchestra plays with nothing downloaded. The sound pack (samples) can
/// replace these later; the agents and the board don't change.
public sealed class OrchestraVoice
{
    readonly double rate, freq, vel, lengthSeconds;
    readonly bool accent, longNote;
    readonly int midi;
    readonly OrchestraPalette palette;
    double t, lp, lp2, releaseAt = -1, f1l, f1b, f2l, f2b;
    readonly double[] phase = new double[4];
    uint noise;

    public Instrument Instrument { get; }
    public bool Done { get; private set; }
    public double Pan { get; }

    public OrchestraVoice(Instrument instrument, int midi, int velocity, double lengthSeconds, bool accent, int sampleRate, uint seed = 1,
        OrchestraPalette? palette = null)
    {
        Instrument = instrument;
        this.palette = palette ?? OrchestraPalette.Hybrid;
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
            Instrument.Strings => -0.35, Instrument.Brass => 0.3, Instrument.Piano => 0.35, Instrument.LowStrings => 0.35,
            Instrument.Horns => -0.2, Instrument.Woodwinds => 0.05, Instrument.Harp => -0.5, _ => 0,
        };
    }

    /// How much of the voice goes to the hall.
    public double Send => Instrument switch
    {
        Instrument.Strings => 0.35, Instrument.Brass => 0.3, Instrument.Piano => 0.4, Instrument.Percussion => 0.22,
        Instrument.LowStrings => 0.28, Instrument.Horns => 0.38, Instrument.Woodwinds => 0.36, Instrument.Timpani => 0.3,
        Instrument.Harp => 0.42, Instrument.Choir => 0.5, _ => 0.12,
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

    /// A state-variable band-pass: the formants of the choir, the body of a flute's breath.
    static double Band(ref double low, ref double band, double x, double f, double damping, double rate)
    {
        var k = 2 * Math.Sin(Math.PI * Math.Min(f, rate / 6) / rate);
        var high = x - low - damping * band;
        band += k * high;
        low += k * band;
        return band;
    }

    public double Next()
    {
        var dt = 1 / rate;
        double y;
        switch (Instrument)
        {
            case Instrument.Strings when palette.Strings == StringsVoice.Pizzicato:
            {
                // Plucked strings: a bright pluck that darkens fast.
                var raw = (Saw(0, freq) + Saw(1, freq * 1.003)) / 2;
                y = OnePole(ref lp, raw, 300 + 4000 * vel * Math.Exp(-t * 12), rate) * Math.Exp(-t * 7);
                if (t > 0.9) Done = true;
                y *= Envelope(0.002, 0.05) * vel * 0.7;
                break;
            }
            case Instrument.Piano when palette.Lead == LeadVoice.Gayageum:
            {
                // Gayageum: a silk-string pluck, with the player's bend (nonghyeon) growing on longer notes.
                var bend = t > 0.22 ? 0.014 * Math.Sin(2 * Math.PI * 5.2 * t) * Math.Min(1, (t - 0.22) / 0.3) : 0;
                var f = freq * (1 + bend);
                var d = Math.Exp(-t * 2.4);
                y = (Sine(0, f) * 0.55 + Sine(1, f * 2) * 0.3 * Math.Exp(-t * 5) + Sine(2, f * 3.01) * 0.18 * Math.Exp(-t * 9)) * d;
                if (t < 0.006) y += Noise() * 0.25 * (1 - t / 0.006);
                if (d < 0.002) Done = true;
                y *= Envelope(0.001, 0.25) * vel * 0.6;
                break;
            }
            case Instrument.Piano when palette.Lead == LeadVoice.Harmonium:
            {
                // Harmonium: reeds that breathe with the bellows.
                var raw = 0.5 * Saw(0, freq) + 0.35 * Saw(1, freq * 1.004) + 0.25 * (Sine(2, freq * 2) > 0 ? 1 : -1);
                var bellows = 1 + 0.06 * Math.Sin(2 * Math.PI * 4.2 * t);
                y = OnePole(ref lp2, OnePole(ref lp, raw, 1900, rate), 2600, rate) * bellows * Envelope(0.05, 0.16) * vel * 0.42;
                break;
            }
            case Instrument.Synth when palette.Bed == BedVoice.Drone:
            {
                // Drone: slow, warm, always there.
                var raw = Saw(0, freq) + Saw(1, freq * 1.002) + 0.5 * Saw(2, freq * 2.001);
                y = OnePole(ref lp2, OnePole(ref lp, raw, 380 + 250 * vel, rate), 700, rate) * Envelope(0.6, 1.2) * vel * 0.32;
                break;
            }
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
            case Instrument.LowStrings:
            {
                // Cellos and basses: darker saws, a slower bow, the bass an octave below on low notes.
                var raw = (Saw(0, freq * 0.998) + Saw(1, freq * 1.003)) / 2 + (midi < 45 ? 0.35 * Saw(2, freq * 0.5) : 0);
                var cutoff = 260 + 1500 * vel + (longNote ? 400 * Math.Min(1, t / 0.5) : 0);
                y = OnePole(ref lp2, OnePole(ref lp, raw, cutoff, rate), cutoff * 1.4, rate);
                y *= Envelope(longNote ? 0.12 : 0.01, longNote ? 0.4 : 0.1) * vel * 0.5;
                break;
            }
            case Instrument.Horns:
            {
                // French horns: rounder than the low brass, a soft bloom, a little edge only when pushed.
                var raw = 0.45 * Saw(0, freq) + 0.25 * Saw(1, freq * 1.002) + 0.45 * Sine(2, freq);
                var open = Math.Min(1, t / (accent ? 0.1 : 0.28));
                y = OnePole(ref lp2, OnePole(ref lp, raw, 280 + (700 + 900 * vel) * open, rate), 1800, rate);
                y = Math.Tanh(y * (accent ? 1.8 : 1.2)) * Envelope(accent ? 0.03 : 0.08, 0.35) * vel * 0.48;
                break;
            }
            case Instrument.Woodwinds:
            {
                // Flute, daegeum or bansuri: a near-sine tone, breath noise around it, vibrato that grows on long notes.
                var winds = palette.Winds;
                var breath = winds == WindsVoice.Daegeum ? 0.55 : winds == WindsVoice.Bansuri ? 0.35 : 0.18;
                var scoop = winds == WindsVoice.Orchestral ? 1 : 1 - 0.03 * Math.Exp(-t * 9);      // bamboo flutes slide up into the note
                var vib = t > 0.18 ? 0.006 * Math.Sin(2 * Math.PI * 5.3 * t) * Math.Min(1, (t - 0.18) / 0.3) : 0;
                var f = freq * scoop * (1 + vib);
                var tone = Sine(0, f) + 0.18 * Sine(1, f * 2) + 0.06 * Sine(2, f * 3);
                var air = Band(ref f1l, ref f1b, Noise(), f * 1.02, 0.5, rate);
                var chiff = t < 0.04 ? Noise() * 0.3 * (1 - t / 0.04) : 0;
                y = (tone * 0.7 + air * breath * 2.2 + chiff) * Envelope(0.035, 0.12) * vel * 0.32;
                break;
            }
            case Instrument.Timpani:
            {
                // Timpani: a tuned kettle, the pitch settling after the stroke, a long ring, felt mallet on the skin.
                var f = freq * (1 + 0.025 * Math.Exp(-t * 25));
                var env = Math.Exp(-t * (lengthSeconds < 0.2 ? 2.6 : 1.6));
                if (env < 0.001) Done = true;
                var strike = t < 0.03 ? OnePole(ref lp, Noise(), 700, rate) * (1 - t / 0.03) : 0;
                y = (Sine(0, f) * 0.8 + Sine(1, f * 1.5) * 0.3 * Math.Exp(-t * 3) + Sine(2, f * 2) * 0.15 * Math.Exp(-t * 5) + strike * 0.9) * env;
                y = Math.Tanh(y * (accent ? 1.7 : 1.2)) * vel * 0.62;
                break;
            }
            case Instrument.Harp:
            {
                // Harp: a soft pluck, the low strings ringing longer than the high ones.
                var d = Math.Exp(-t * (1.1 + freq / 1400));
                y = (Sine(0, freq) * 0.6 + Sine(1, freq * 2.002) * 0.22 * Math.Exp(-t * 3) + Sine(2, freq * 3.004) * 0.1 * Math.Exp(-t * 7)) * d;
                if (t < 0.004) y += Noise() * 0.12 * (1 - t / 0.004);
                if (d < 0.002) Done = true;
                y *= Envelope(0.002, 0.6) * vel * 0.46;
                break;
            }
            case Instrument.Choir:
            {
                // Choir: a few detuned voices through the two formants of an open "ah", breathing in slowly.
                var vib = 1 + 0.004 * Math.Sin(2 * Math.PI * 5.4 * t + phase[3] * 6);
                var raw = (Saw(0, freq * vib) + Saw(1, freq * 1.006 / vib) + Saw(2, freq * 0.995)) / 3;
                var ah = Band(ref f1l, ref f1b, raw, 760, 0.35, rate) * 1.2 + Band(ref f2l, ref f2b, raw, 1150, 0.4, rate) * 0.8;
                y = OnePole(ref lp, ah + raw * 0.08, 3200, rate) * Envelope(0.28, 0.6) * vel * 0.3;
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
            case 60 or 64:
            {
                // Janggu kung / dhol dagga: the deep side, a loose skin that drops in pitch.
                var dhol = midi == 64;
                var f = (dhol ? 45.0 : 62.0) + (dhol ? 40.0 : 38.0) * Math.Exp(-t * 30);
                var env = Math.Exp(-t * (dhol ? 3.5 : 5));
                if (env < 0.001) Done = true;
                var skin = t < 0.015 ? OnePole(ref lp, Noise(), 900, rate) * (1 - t / 0.015) : 0;
                return Math.Tanh((Sine(0, f) + skin * 0.5) * env * (accent ? 1.7 : 1.3)) * 0.8;
            }
            case 61 or 65:
            {
                // Janggu deok / dhol tilli: the bright side, struck with a thin stick.
                var dhol = midi == 65;
                var env = Math.Exp(-t * (dhol ? 18 : 24));
                if (env < 0.001) Done = true;
                var n = Noise();
                var click = n - OnePole(ref lp, n, 1500, rate);
                return (Sine(0, dhol ? 520 : 880) * 0.5 + click * 0.6) * env * (accent ? 1.2 : 0.9) * 0.6;
            }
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
