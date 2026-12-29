using Booth.Core.Music;

namespace Booth.Core.Audio;

/// The hand drums Booth plays itself, because neither FL Studio's templates nor Ardour have them.
public enum HandDrum { Tabla, Dholak, Dhol }

/// The sounds Booth makes itself: tabla, dholak, dhol, harmonium and tumbi. They are calculated, not recorded, so there
/// is no license to follow and nothing to download. A sound is always the same, sample for sample.
/// FL Studio plays them from WAV files (`WriteFile`), the live jam straight from memory (`Get`).
public static class BoothSounds
{
    public const int Rate = 44100;
    /// Goes into the file names. Raise it when a sound changes, so songs don't keep playing the old file.
    const int Version = 1;

    /// "Booth/Harmonium" in the sound lists is one of these, as "Chillout/Piano" is a channel of a template.
    public const string Source = "Booth", Harmonium = "Harmonium", Tumbi = "Tumbi";
    public static readonly string[] Instruments = [Harmonium, Tumbi];

    /// A harmonium note lasts as long as the key is down; a plucked one dies away by itself.
    public static bool Sustains(string instrument) => instrument == Harmonium;

    public static string Name(HandDrum d, int note) => $"{d} {note switch
    {
        Arranger.HandBass => "bass", Arranger.HandRing => "ring", Arranger.HandOpen => "open", _ => "slap",
    }}";

    static readonly System.Collections.Concurrent.ConcurrentDictionary<string, Lazy<float[]>> made = new();

    /// Mono, at `Rate`. Every pitched sound is middle C (note 60).
    public static float[] Get(string name) => made.GetOrAdd(name, n => new(() => Make(n))).Value;

    public static float[] Get(HandDrum d, int note) => Get(Name(d, note));

    /// Only the tabla's right-hand drum is tuned, to the song's home note: how far to move it from C.
    public static int Tune(HandDrum d, int note, MusicalKey key) =>
        d == HandDrum.Tabla && note is (Arranger.HandRing or Arranger.HandOpen) ? (key.Root + 5) % 12 - 5 : 0;

    /// The sound as a WAV file in this folder, made the first time it is needed.
    public static string WriteFile(string folder, string name)
    {
        var file = Path.Combine(folder, $"{name.ToLowerInvariant().Replace(' ', '-')}-{Version}.wav");
        if (File.Exists(file)) return file;
        Directory.CreateDirectory(folder);
        var tmp = $"{file}.{Guid.NewGuid():N}.tmp";
        WavFile.Write(tmp, new AudioBuffer(Rate, [Get(name)]), 16);
        File.Move(tmp, file, overwrite: true);
        return file;
    }

    // ---------- how they are made ----------

    static float[] Make(string name) => name switch
    {
        Harmonium => Reed(),
        Tumbi => Pluck(),
        // Pitched head: the tabla's black patch makes its overtones line up like a string's, which is why it sings.
        "Tabla ring" => Hit(0.7, 1, [(261.6, 0.35, 0.22), (523.3, 1, 0.3), (784.9, 0.75, 0.22), (1046.5, 0.35, 0.14), (1308, 0.2, 0.09)], click: 0.35, clickSeconds: 0.004),
        "Tabla open" => Hit(0.9, 0.75, [(261.6, 1, 0.42), (523.3, 0.35, 0.24), (784.9, 0.14, 0.12)], click: 0.15, clickSeconds: 0.004),
        "Tabla bass" => Hit(0.9, 1, [(84, 1, 0.34), (168, 0.32, 0.2), (252, 0.12, 0.08)], click: 0.12, clickSeconds: 0.006, bend: 0.3, bendSeconds: 0.09),
        "Tabla slap" => Hit(0.18, 0.7, [(190, 0.5, 0.03), (410, 0.4, 0.02)], click: 0.9, clickSeconds: 0.014),
        // The dholak and dhol have plain heads: their overtones don't line up, so they knock instead of sing.
        "Dholak ring" => Hit(0.35, 0.95, [(340, 0.9, 0.1), (541, 0.7, 0.07), (727, 0.5, 0.05), (782, 0.4, 0.05), (901, 0.3, 0.04)], click: 0.5, clickSeconds: 0.006),
        "Dholak open" => Hit(0.4, 0.75, [(300, 1, 0.12), (477, 0.4, 0.08), (642, 0.2, 0.05)], click: 0.25, clickSeconds: 0.005),
        "Dholak bass" => Hit(0.7, 1, [(96, 1, 0.22), (153, 0.35, 0.12), (205, 0.2, 0.08)], click: 0.2, clickSeconds: 0.006, bend: 0.42, bendSeconds: 0.07),
        "Dholak slap" => Hit(0.15, 0.7, [(260, 0.5, 0.025), (620, 0.3, 0.015)], click: 0.9, clickSeconds: 0.012),
        "Dhol ring" => Hit(0.3, 1, [(430, 0.8, 0.07), (684, 0.7, 0.055), (920, 0.6, 0.045), (1140, 0.4, 0.035)], click: 0.9, clickSeconds: 0.009),
        "Dhol open" => Hit(0.3, 0.75, [(390, 0.9, 0.07), (620, 0.5, 0.05), (835, 0.3, 0.04)], click: 0.5, clickSeconds: 0.007),
        "Dhol bass" => Hit(0.9, 1, [(66, 1, 0.3), (105, 0.55, 0.18), (141, 0.35, 0.12), (175, 0.25, 0.08)], click: 0.55, clickSeconds: 0.01, bend: -0.12, bendSeconds: 0.05),
        "Dhol slap" => Hit(0.15, 0.7, [(330, 0.5, 0.025), (760, 0.4, 0.015)], click: 1, clickSeconds: 0.01),
        _ => throw new ArgumentException($"Booth makes no sound called {name}", nameof(name)),
    };

    static uint Next(ref uint seed) { seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; return seed; }
    static double Noise(ref uint seed) => Next(ref seed) / (double)uint.MaxValue * 2 - 1;

    /// A struck drum: the head's tones, each dying at its own speed, and the click of the finger or stick.
    /// `bend` is how far the pitch slides (0.3 = up by 30%), as a palm pressing into the bass head does.
    static float[] Hit(double seconds, double peak, (double Hz, double Level, double Decay)[] tones, double click, double clickSeconds, double bend = 0, double bendSeconds = 1)
    {
        var x = new double[(int)(seconds * Rate)];
        var phase = new double[tones.Length];
        uint seed = 2463534242;
        double low = 0;
        for (var i = 0; i < x.Length; i++)
        {
            var t = (double)i / Rate;
            var slide = 1 + bend * (1 - Math.Exp(-t / bendSeconds));
            for (var k = 0; k < tones.Length; k++)
            {
                phase[k] += tones[k].Hz * slide / Rate;
                x[i] += Math.Sin(2 * Math.PI * phase[k]) * tones[k].Level * Math.Exp(-t / tones[k].Decay);
            }
            low += (Noise(ref seed) - low) * 0.45;   // takes the hiss off
            x[i] = x[i] * Math.Min(1, t / 0.0008) + low * click * 1.6 * Math.Exp(-t / clickSeconds);
        }
        return Finish(x, peak * 0.85, fadeOut: 0.03);
    }

    /// Three reeds, one an octave up, slightly out of tune with each other, with the air pressing in at the start.
    static float[] Reed()
    {
        const int size = 4096;
        var cycle = new double[size];
        // Buzzy but not shrill: strong low overtones and a bump around 1.2 kHz.
        for (var n = 1; n <= 22; n++)
        {
            var hz = 261.6 * n;
            var level = Math.Pow(n, -0.95) * (1 + 1.3 * Math.Exp(-Math.Pow((hz - 1200) / 600, 2))) * Math.Exp(-hz / 5200);
            for (var i = 0; i < size; i++) cycle[i] += level * Math.Sin(2 * Math.PI * n * i / size + n * n * 0.7);
        }
        var x = new double[14 * Rate];   // long enough for a slow bar, also when it plays high notes
        (double Hz, double Level)[] reeds = [(261.6256 * 0.9994, 1), (261.6256 * 1.0011, 0.8), (523.2511 * 1.0004, 0.28)];
        var at = new double[reeds.Length];
        for (var i = 0; i < x.Length; i++)
        {
            var t = (double)i / Rate;
            for (var k = 0; k < reeds.Length; k++)
            {
                var p = at[k] * size;
                var j = (int)p;
                x[i] += reeds[k].Level * (cycle[j % size] + (cycle[(j + 1) % size] - cycle[j % size]) * (p - j));
                at[k] += reeds[k].Hz / Rate;
                if (at[k] >= 1) at[k] -= 1;
            }
            x[i] *= (1 - Math.Exp(-t / 0.035)) * (1 + 0.04 * Math.Sin(2 * Math.PI * 0.6 * t));   // the bellows breathe
        }
        return Finish(x, 0.6, fadeOut: 0.3);
    }

    /// One bright string, plucked close to the bridge (Karplus and Strong's string).
    static float[] Pluck()
    {
        var x = new double[(int)(1.4 * Rate)];
        const double hz = 261.6256;
        const double delay = Rate / hz - 0.5;   // the averaging below adds half a sample
        var whole = (int)delay;
        var part = delay - whole;
        var line = new double[whole + 2];
        uint seed = 88172645;
        for (var i = 0; i < line.Length; i++) line[i] = Noise(ref seed);
        // Plucking near the end of the string leaves out the low overtones' weight.
        var dry = (double[])line.Clone();
        for (var i = 0; i < line.Length; i++) line[i] = dry[i] - 0.8 * dry[(i + line.Length - line.Length / 9) % line.Length];
        double before = 0;
        for (var i = 0; i < x.Length; i++)
        {
            double Back(int d) => i - d >= 0 ? x[i - d] : line[((i - d) % line.Length + line.Length) % line.Length];
            var now = Back(whole) * (1 - part) + Back(whole + 1) * part;
            x[i] = (now + before) * 0.5 * 0.994;
            before = now;
        }
        return Finish(x, 0.8, fadeOut: 0.1);
    }

    static float[] Finish(double[] x, double peak, double fadeOut)
    {
        var mean = x.Average();
        var top = x.Max(v => Math.Abs(v - mean));
        var fade = (int)(fadeOut * Rate);
        return x.Select((v, i) => (float)((v - mean) / top * peak * Math.Min(1, (x.Length - 1 - i) / (double)fade))).ToArray();
    }
}
