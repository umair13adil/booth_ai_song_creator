using Booth.Core.Audio;
using Booth.Core.Music;

namespace Booth.Core.Composer;

/// The kind of keyboard a style's keys sound is played with in Booth's own synth.
public enum KeysTone { Piano, ElectricPiano, Pluck, Organ, Synth, Harmonium, Tumbi }

/// What the composer plays: every part of a composition, or a few bars of it, as audio.
/// Stems are stereo, as loud as they are in the mix, and start at the same moment, so adding them up gives the mix.
public sealed record SketchRender(AudioBuffer Mix, IReadOnlyDictionary<ComposerPart, AudioBuffer> Stems, double StartSeconds);

/// Booth's own band for the composer: a small offline synth (piano, electric piano, pluck, organ, synth, bass, 808,
/// strings, a hummed guide voice, six drum kits, and the hand drums, harmonium and tumbi of `BoothSounds`) so the singer can hear every choice at once, with no music program.
/// It is a sketch: FL Studio or Ardour play the same notes with real instruments once the song goes to the studio.
public static class SketchSynth
{
    public const int Rate = 44100;
    const double Tail = 2.5;

    public static KeysTone ToneFor(string keysSound) => keysSound.ToLowerInvariant() switch
    {
        "harmonium" => KeysTone.Harmonium,
        "tumbi" => KeysTone.Tumbi,
        var s when s.Contains("pluck") => KeysTone.Pluck,
        var s when s.Contains("electric") || s.Contains("funk") || s.Contains("bright keys") => KeysTone.ElectricPiano,
        var s when s.Contains("rock") => KeysTone.Organ,
        var s when s.Contains("synth") || s.Contains("stab") => KeysTone.Synth,
        _ => KeysTone.Piano,
    };

    /// How much of each part goes to the room (reverb).
    static double Send(ComposerPart p) => p switch
    {
        ComposerPart.Keys => 0.22, ComposerPart.Strings => 0.35, ComposerPart.Melody => 0.28, ComposerPart.Drums => 0.07, _ => 0,
    };

    static double RoomFor(Genre g) => g switch
    {
        Genre.Ballad or Genre.Lofi or Genre.Jazz or Genre.Rnb => 1.0,
        Genre.Trap or Genre.HipHop or Genre.Funk => 0.55,
        _ => 0.75,
    };

    /// Renders bars `fromBar` (1-based) up to, not including, `toBar` of the composition, or the whole song.
    /// `stemRooms` gives every stem its own share of the room, so stems add up to the mix exactly (slower: for export).
    public static SketchRender Render(Composition c, int fromBar = 1, int? toBar = null, bool master = false, bool withTune = true,
        bool stemRooms = false, CancellationToken ct = default)
    {
        var a = c.ToArrangement();
        var notes = c.Notes();
        var last = Math.Clamp(toBar ?? a.TotalBars + 1, fromBar + 1, a.TotalBars + 1);
        fromBar = Math.Clamp(fromBar, 1, a.TotalBars);
        var beatSeconds = 60.0 / a.ExactBpm;
        var startBeats = (fromBar - 1) * 4.0;
        var endBeats = (last - 1) * 4.0;
        var length = (int)((endBeats - startBeats) * beatSeconds * Rate + Tail * Rate);
        var parts = ComposerPartInfo.All.Where(p => c.Plays(p) && (withTune || p != ComposerPart.Melody)).ToArray();
        var keys = ToneFor(a.Genre.KeysSound());
        var stems = new System.Collections.Concurrent.ConcurrentDictionary<ComposerPart, AudioBuffer>();
        Parallel.ForEach(parts, new ParallelOptions { CancellationToken = ct }, part =>
        {
            var inRange = notes[part].Where(n => n.StartBeats >= startBeats - 1e-6 && n.StartBeats < endBeats - 1e-6).ToList();
            var buffer = AudioBuffer.Silence(Rate, 2, length);
            var voice = new Voices(a, keys, beatSeconds, buffer, ct);
            foreach (var n in inRange) voice.Play(part, n, n.StartBeats - startBeats);
            if (part == ComposerPart.Strings) Widen(buffer);
            buffer.Gain((float)Math.Pow(10, c.Level(part) / 20));
            stems[part] = buffer;
        });
        ct.ThrowIfCancellationRequested();

        var mix = AudioBuffer.Silence(Rate, 2, length);
        var room = RoomFor(a.Genre);
        var send = new float[length];
        foreach (var part in parts)
        {
            var s = stems[part];
            for (var ch = 0; ch < 2; ch++)
                for (var i = 0; i < length; i++) mix.Channels[ch][i] += s.Channels[ch][i];
            var amount = (float)(Send(part) * room);
            if (amount <= 0) continue;
            if (stemRooms)
            {
                var wet = Reverb.Process(s.Mono(), Rate, 0.84, 0.4, amount * 1.6);
                for (var ch = 0; ch < 2; ch++)
                    for (var i = 0; i < length; i++) { s.Channels[ch][i] += wet[ch][i]; mix.Channels[ch][i] += wet[ch][i]; }
            }
            else
            {
                var m = s.Mono();
                for (var i = 0; i < length; i++) send[i] += m[i] * amount;
            }
            ct.ThrowIfCancellationRequested();
        }
        if (!stemRooms)
        {
            var wet = Reverb.Process(send, Rate, 0.84, 0.4, 1.6);
            for (var ch = 0; ch < 2; ch++)
                for (var i = 0; i < length; i++) mix.Channels[ch][i] += wet[ch][i];
        }
        var output = master ? Mastering.Process(mix, c.Master) : Safe(mix);
        return new SketchRender(output, stems, startBeats * beatSeconds);
    }

    /// A mix that never clips, at the level it has (only turned down when it would).
    static AudioBuffer Safe(AudioBuffer mix)
    {
        var p = mix.Peak();
        if (p > 0.89f) mix.Gain(0.89f / p);
        return mix;
    }

    /// Spreads the strings: the right side hears them 11 ms later and a little darker.
    static void Widen(AudioBuffer b)
    {
        var d = (int)(0.011 * b.SampleRate);
        var r = b.Channels[1];
        var copy = (float[])r.Clone();
        float lp = 0;
        for (var i = 0; i < r.Length; i++)
        {
            var x = i >= d ? copy[i - d] : 0;
            lp += (x - lp) * 0.35f;
            r[i] = lp;
        }
    }

    // ---------- the instruments ----------

    sealed class Voices(Arrangement a, KeysTone keys, double beatSeconds, AudioBuffer output, CancellationToken ct)
    {
        const int TableSize = 8192;
        static readonly float[] SineTable = Enumerable.Range(0, TableSize + 1).Select(i => (float)Math.Sin(2 * Math.PI * i / TableSize)).ToArray();
        readonly DrumKit kit = a.Kit;
        readonly bool eight = a.Kit == DrumKit.EightOhEight;
        int played;

        static float Sin(double phase)
        {
            var x = (phase - Math.Floor(phase)) * TableSize;
            var i = (int)x;
            var f = (float)(x - i);
            return SineTable[i] + (SineTable[i + 1] - SineTable[i]) * f;
        }

        static double Hz(int note) => 440 * Math.Pow(2, (note - 69) / 12.0);

        /// Pan -1 (left) .. 1 (right), equal power.
        void Add(int at, float[] mono, int count, double pan)
        {
            var angle = (pan + 1) * Math.PI / 4;
            float l = (float)Math.Cos(angle) * 1.414f, r = (float)Math.Sin(angle) * 1.414f;
            var L = output.Channels[0];
            var R = output.Channels[1];
            var n = Math.Min(count, L.Length - at);
            for (var i = 0; i < n; i++) { L[at + i] += mono[i] * l; R[at + i] += mono[i] * r; }
        }

        public void Play(ComposerPart part, NoteEvent n, double beats)
        {
            if (++played % 64 == 0) ct.ThrowIfCancellationRequested();
            var at = (int)(beats * beatSeconds * Rate);
            if (at >= output.Length) return;
            var seconds = n.Length * beatSeconds;
            var vel = n.Velocity / 127.0;
            switch (part)
            {
                case ComposerPart.Drums: Drum(at, n.Note, vel); break;
                case ComposerPart.Bass: if (eight && a.Genre is Genre.Trap or Genre.HipHop or Genre.Rnb or Genre.Reggaeton) Eight08(at, n.Note, vel, seconds); else Bass(at, n.Note, vel, seconds); break;
                case ComposerPart.Strings: Strings(at, n.Note, vel, seconds); break;
                case ComposerPart.Melody: Hum(at, n.Note, vel, seconds); break;
                default: Keys(at, n.Note, vel, seconds); break;
            }
        }

        float[] Buffer(double seconds, out int count)
        {
            count = Math.Max(1, (int)(seconds * Rate));
            return new float[count];
        }

        void Keys(int at, int note, double vel, double seconds)
        {
            var f = Hz(note);
            switch (keys)
            {
                case KeysTone.Harmonium: Sample(at, BoothSounds.Get(BoothSounds.Harmonium), note - 60, vel * 0.5, -0.1, seconds); break;
                case KeysTone.Tumbi: Sample(at, BoothSounds.Get(BoothSounds.Tumbi), note - 60, vel * 0.6, -0.15); break;
                case KeysTone.ElectricPiano:
                {
                    var y = Buffer(seconds + 0.25, out var count);
                    var off = (int)(seconds * Rate);
                    double body = 1, bell = 1, tine = 1, rel = 1;
                    double kb = Math.Exp(-1.0 / (1.6 * Rate)), kl = Math.Exp(-1.0 / (0.4 * Rate)), kt = Math.Exp(-1.0 / (0.12 * Rate)), kr = Math.Exp(-1.0 / (0.07 * Rate));
                    for (var i = 0; i < count; i++)
                    {
                        var t = (double)i / Rate;
                        var s = Sin(f * t) * body + Sin(2 * f * t) * 0.25 * bell + Sin(4.01 * f * t) * 0.08 * tine;
                        y[i] = (float)(s * Math.Min(1, t / 0.004) * vel * 0.42 * rel);
                        body *= kb; bell *= kl; tine *= kt;
                        if (i > off) rel *= kr;
                    }
                    Add(at, y, count, -0.15);
                    break;
                }
                case KeysTone.Pluck:
                {
                    var y = Buffer(Math.Min(seconds, 2.5) + 0.3, out var count);
                    var period = Math.Max(2, (int)Math.Round(Rate / f));
                    var line = new float[period];
                    var rnd = new Rng(at * 31 + note);
                    for (var i = 0; i < period; i++) line[i] = (float)rnd.Next();
                    float lastSample = 0;
                    var off = (int)(Math.Min(seconds, 2.5) * Rate);
                    var damp = 0.996f;
                    for (var i = 0; i < count; i++)
                    {
                        var j = i % period;
                        var cur = line[j];
                        var nx = 0.5f * (cur + lastSample) * (i > off ? 0.97f : damp);
                        lastSample = cur;
                        line[j] = nx;
                        y[i] = (float)(cur * vel * 0.5);
                    }
                    Add(at, y, count, -0.2);
                    break;
                }
                case KeysTone.Organ:
                {
                    var y = Buffer(seconds + 0.08, out var count);
                    var off = (int)(seconds * Rate);
                    double rel = 1, kr = Math.Exp(-1.0 / (0.03 * Rate));
                    for (var i = 0; i < count; i++)
                    {
                        var t = (double)i / Rate;
                        var trem = 1 + 0.05 * Sin(6.2 * t);
                        var s = Sin(f * t) + 0.6 * Sin(2 * f * t) + 0.4 * Sin(3 * f * t) + 0.2 * Sin(4 * f * t) + 0.12 * Sin(0.5 * f * t);
                        y[i] = (float)(Math.Tanh(s * 0.8) * Math.Min(1, t / 0.01) * trem * vel * 0.26 * rel);
                        if (i > off) rel *= kr;
                    }
                    Add(at, y, count, -0.1);
                    break;
                }
                case KeysTone.Synth:
                {
                    var y = Buffer(seconds + 0.18, out var count);
                    var off = (int)(seconds * Rate);
                    double p1 = 0, p2 = 0, lp = 0, rel = 1, kr = Math.Exp(-1.0 / (0.06 * Rate));
                    for (var i = 0; i < count; i++)
                    {
                        var t = (double)i / Rate;
                        p1 += f * 1.003 / Rate; p2 += f * 0.997 / Rate;
                        var saw = (2 * (p1 - Math.Floor(p1)) - 1) + (2 * (p2 - Math.Floor(p2)) - 1);
                        var cutoff = 600 + 2600 * Math.Exp(-t / 0.25) * vel;
                        lp += (saw - lp) * Math.Min(1, 2 * Math.PI * cutoff / Rate);
                        var env = Math.Min(1, t / 0.005) * (0.6 + 0.4 * Math.Exp(-t / 0.3));
                        y[i] = (float)(lp * env * vel * 0.22 * rel);
                        if (i > off) rel *= kr;
                    }
                    Add(at, y, count, -0.15);
                    break;
                }
                default:
                {
                    // Piano: six partials, the high ones fading first, a little brighter when played harder.
                    var y = Buffer(Math.Min(seconds, 4) + 0.3, out var count);
                    var off = (int)(Math.Min(seconds, 4) * Rate);
                    var amp = new double[6];
                    var decay = new double[6];
                    for (var h = 0; h < 6; h++)
                    {
                        amp[h] = Math.Pow(h + 1, -1.25) * (h == 0 ? 1 : 0.45 + 0.55 * vel);
                        decay[h] = Math.Exp(-1.0 / ((2.8 / Math.Pow(h + 1, 0.75)) * (note > 72 ? 0.6 : 1) * Rate));
                    }
                    double rel = 1, kr = Math.Exp(-1.0 / (0.09 * Rate));
                    for (var i = 0; i < count; i++)
                    {
                        var t = (double)i / Rate;
                        double s = 0;
                        for (var h = 0; h < 6; h++) { s += Sin(f * (h + 1) * (1 + 0.0004 * h * h) * t) * amp[h]; amp[h] *= decay[h]; }
                        y[i] = (float)(s * Math.Min(1, t / 0.002) * vel * 0.36 * rel);
                        if (i > off) rel *= kr;
                    }
                    Add(at, y, count, -0.15);
                    break;
                }
            }
        }

        /// One of Booth's own sounds, moved by some semitones. With `held` seconds it stops when the key is let go.
        void Sample(int at, float[] sound, int semitones, double level, double pan, double? held = null)
        {
            var step = (double)BoothSounds.Rate / Rate * Math.Pow(2, semitones / 12.0);
            var whole = (sound.Length - 2) / step / Rate;
            var y = Buffer(held is { } h ? Math.Min(h + 0.25, whole) : whole, out var count);
            var off = held is { } s ? (int)(s * Rate) : int.MaxValue;
            double rel = 1, kr = Math.Exp(-1.0 / (0.05 * Rate));
            for (var i = 0; i < count; i++)
            {
                var p = i * step;
                var j = (int)p;
                y[i] = (float)((sound[j] + (sound[j + 1] - sound[j]) * (p - j)) * level * rel);
                if (i > off) rel *= kr;
            }
            Add(at, y, count, pan);
        }

        void Bass(int at, int note, double vel, double seconds)
        {
            var f = Hz(note);
            var y = Buffer(seconds + 0.1, out var count);
            var off = (int)(seconds * Rate);
            double rel = 1, kr = Math.Exp(-1.0 / (0.025 * Rate)), lp = 0;
            for (var i = 0; i < count; i++)
            {
                var t = (double)i / Rate;
                var s = Sin(f * t) + 0.32 * Sin(2 * f * t) + 0.1 * Sin(3 * f * t);
                lp += (s - lp) * 0.25;
                var env = Math.Min(1, t / 0.005) * (0.72 + 0.28 * Math.Exp(-t / 0.25));
                y[i] = (float)(Math.Tanh(lp * 1.2) * env * vel * 0.62 * rel);
                if (i > off) rel *= kr;
            }
            Add(at, y, count, 0);
        }

        void Eight08(int at, int note, double vel, double seconds)
        {
            var f = Hz(note);
            var y = Buffer(Math.Max(seconds, 0.4) + 0.12, out var count);
            var off = (int)(Math.Max(seconds, 0.4) * Rate);
            double phase = 0, rel = 1, kr = Math.Exp(-1.0 / (0.04 * Rate));
            for (var i = 0; i < count; i++)
            {
                var t = (double)i / Rate;
                phase += f * (1 + 0.6 * Math.Exp(-t / 0.03)) / Rate;
                var env = Math.Min(1, t / 0.003) * Math.Exp(-t / 1.4);
                y[i] = (float)(Math.Tanh(Sin(phase) * 1.8) * env * vel * 0.7 * rel);
                if (i > off) rel *= kr;
            }
            Add(at, y, count, 0);
        }

        void Strings(int at, int note, double vel, double seconds)
        {
            var f = Hz(note);
            var y = Buffer(seconds + 0.7, out var count);
            var off = (int)(seconds * Rate);
            var p = new double[] { 0, 0.33, 0.67 };
            double lp = 0, lp2 = 0, rel = 1, kr = Math.Exp(-1.0 / (0.25 * Rate));
            var a1 = Math.Min(1, 2 * Math.PI * 1900 / Rate);
            for (var i = 0; i < count; i++)
            {
                var t = (double)i / Rate;
                var vib = 1 + 0.003 * Sin(5.1 * t + note * 0.1);
                double s = 0;
                for (var k = 0; k < 3; k++)
                {
                    p[k] += f * vib * (1 + (k - 1) * 0.0045) / Rate;
                    s += 2 * (p[k] - Math.Floor(p[k])) - 1;
                }
                lp += (s / 3 - lp) * a1;
                lp2 += (lp - lp2) * a1;
                y[i] = (float)(lp2 * Math.Min(1, t / 0.35) * vel * 0.4 * rel);
                if (i > off) rel *= kr;
            }
            Add(at, y, count, 0.1);
        }

        /// The guide tune: a soft hummed "ooh", with a little vibrato on held notes.
        void Hum(int at, int note, double vel, double seconds)
        {
            var f = Hz(note);
            var y = Buffer(seconds + 0.15, out var count);
            var off = (int)(seconds * Rate);
            double phase = 0, lp = 0, rel = 1, kr = Math.Exp(-1.0 / (0.045 * Rate));
            for (var i = 0; i < count; i++)
            {
                var t = (double)i / Rate;
                var vib = 1 + 0.005 * Math.Min(1, Math.Max(0, (t - 0.22) / 0.3)) * Sin(5.5 * t);
                phase += f * vib / Rate;
                var s = Sin(phase) + 0.22 * Sin(2 * phase) + 0.06 * Sin(3 * phase);
                lp += (s - lp) * 0.3;
                y[i] = (float)(lp * Math.Min(1, t / 0.035) * vel * 0.42 * rel);
                if (i > off) rel *= kr;
            }
            Add(at, y, count, 0);
        }

        void Drum(int at, int note, double vel)
        {
            if (Arranger.IsHandStroke(note))
            {
                var hand = kit.HandDrum();
                // The bass side sits on the singer's left, the high side on the right.
                Sample(at, BoothSounds.Get(hand, note), BoothSounds.Tune(hand, note, a.Key), vel * 0.8, note == Arranger.HandBass ? -0.12 : 0.12);
                return;
            }
            var rnd = new Rng(at * 7 + note);
            switch (note)
            {
                case Arranger.Kick:
                {
                    var (tau, top, bottom) = kit switch
                    {
                        DrumKit.EightOhEight => (0.75, 110.0, 42.0), DrumKit.Rock => (0.3, 140.0, 50.0), DrumKit.Brushed => (0.2, 100.0, 50.0),
                        DrumKit.Dusty => (0.24, 115.0, 48.0), _ => (0.19, 150.0, 52.0),
                    };
                    var y = Buffer(tau * 4, out var count);
                    double phase = 0, lp = 0;
                    for (var i = 0; i < count; i++)
                    {
                        var t = (double)i / Rate;
                        phase += (bottom + (top - bottom) * Math.Exp(-t / 0.032)) / Rate;
                        var click = kit is DrumKit.Tight or DrumKit.Rock or DrumKit.Funk ? rnd.Next() * Math.Exp(-t / 0.002) * 0.4 : 0;
                        var s = Math.Tanh(Sin(phase) * 1.5) * Math.Exp(-t / tau) + click;
                        lp += (s - lp) * (kit == DrumKit.Dusty ? 0.35 : 0.8);
                        y[i] = (float)(lp * vel * 0.95);
                    }
                    Add(at, y, count, 0);
                    break;
                }
                case Arranger.Snare:
                case Arranger.Clap:
                {
                    var clap = note == Arranger.Clap || kit == DrumKit.EightOhEight;
                    var brush = kit == DrumKit.Brushed;
                    var (tone, tau) = kit switch { DrumKit.Funk => (240.0, 0.09), DrumKit.Rock => (180.0, 0.2), DrumKit.Dusty => (190.0, 0.14), _ => (200.0, 0.12) };
                    var y = Buffer(brush ? 0.5 : 0.45, out var count);
                    double phase = 0, hp = 0, lp = 0, prev = 0;
                    for (var i = 0; i < count; i++)
                    {
                        var t = (double)i / Rate;
                        var n = rnd.Next();
                        hp = n - prev; prev = n;
                        double s;
                        if (brush) s = (n * 0.6 + hp * 0.2) * Math.Min(1, t / 0.015) * Math.Exp(-t / 0.22) * 0.6;
                        else if (clap) s = n * (Math.Exp(-t / 0.008) * 0.6 + (t > 0.011 ? Math.Exp(-(t - 0.011) / 0.008) * 0.6 : 0) + (t > 0.022 ? Math.Exp(-(t - 0.022) / 0.11) : 0)) * 0.7;
                        else
                        {
                            phase += tone / Rate;
                            s = n * 0.62 * Math.Exp(-t / tau) + Sin(phase) * 0.5 * Math.Exp(-t / 0.05);
                        }
                        lp += (s - lp) * (kit == DrumKit.Dusty || brush ? 0.4 : 0.85);
                        y[i] = (float)(lp * vel * 0.85);
                    }
                    Add(at, y, count, -0.05);
                    break;
                }
                case Arranger.Rim:
                {
                    var y = Buffer(0.12, out var count);
                    for (var i = 0; i < count; i++)
                    {
                        var t = (double)i / Rate;
                        y[i] = (float)((Sin(1700 * t) * 0.5 * Math.Exp(-t / 0.018) + rnd.Next() * 0.25 * Math.Exp(-t / 0.008)) * vel * 0.7);
                    }
                    Add(at, y, count, -0.1);
                    break;
                }
                case Arranger.ClosedHat:
                case Arranger.OpenHat:
                case Arranger.Crash:
                case Arranger.Ride:
                {
                    var (tau, level, pan, bright) = note switch
                    {
                        Arranger.ClosedHat => (kit == DrumKit.EightOhEight ? 0.025 : 0.035, 0.32, 0.25, true),
                        Arranger.OpenHat => (0.22, 0.26, 0.25, true),
                        Arranger.Crash => (1.1, 0.3, -0.25, true),
                        _ => (0.4, 0.2, 0.3, false),
                    };
                    var dull = kit is DrumKit.Dusty or DrumKit.Brushed;
                    var y = Buffer(tau * 4, out var count);
                    double prev = 0, lp = 0;
                    for (var i = 0; i < count; i++)
                    {
                        var t = (double)i / Rate;
                        var n = rnd.Next();
                        var hp = n - prev; prev = n;
                        var s = (bright ? hp : n * 0.4 + hp * 0.6) * Math.Exp(-t / tau);
                        if (note == Arranger.Ride) s += Sin(3100 * t) * 0.15 * Math.Exp(-t / 0.09);
                        lp += (s - lp) * (dull ? 0.45 : 1);
                        y[i] = (float)(lp * level * vel);
                    }
                    Add(at, y, count, pan);
                    break;
                }
                default:
                {
                    // Toms, low to high across the kit.
                    var f0 = note switch { 50 => 200.0, 47 => 160.0, 45 => 130.0, _ => 100.0 };
                    var y = Buffer(0.9, out var count);
                    double phase = 0;
                    for (var i = 0; i < count; i++)
                    {
                        var t = (double)i / Rate;
                        phase += f0 * (1 + 0.5 * Math.Exp(-t / 0.04)) / Rate;
                        y[i] = (float)(Sin(phase) * 0.8 * Math.Exp(-t / 0.28) * vel);
                    }
                    Add(at, y, count, (note - 46) / 10.0);
                    break;
                }
            }
        }
    }

    /// A small fast random source for noise, the same every render.
    struct Rng(int seed)
    {
        uint state = (uint)seed * 2654435761u + 1u;

        public double Next()
        {
            state ^= state << 13;
            state ^= state >> 17;
            state ^= state << 5;
            return state / (double)uint.MaxValue * 2 - 1;
        }
    }
}
