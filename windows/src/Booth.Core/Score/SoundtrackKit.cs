using System.Buffers.Binary;
using System.Globalization;
using System.IO.Compression;
using System.Text;
using System.Text.Json;
using Booth.Core.Audio;
using Booth.Core.Composer;
using Booth.Core.Model;
using Booth.Core.Music;

namespace Booth.Core.Score;

/// A cue as audio: the mastered mix, the stems that add up to it, and, for a loop, where it loops.
public sealed record CueAudio(AudioBuffer Mix, IReadOnlyDictionary<ComposerPart, AudioBuffer> Stems, long LoopSamples);

/// The soundtrack kit: everything a film editor, game developer, audiobook producer or composer needs to put the score
/// in their project or take it further, in one ZIP. Mastered cues at 48 kHz (44.1 kHz for a book), seamless loops with
/// loop points for games, stems and MIDI for every cue, the themes as MIDI, an Excel-ready cue sheet and a music brief.
public static class SoundtrackKit
{
    /// Film and games work at 48 kHz; music for books and albums at 44.1 kHz.
    public static int RateFor(StoryMedium m) => m == StoryMedium.Book ? 44100 : 48000;

    /// Renders one cue. A loop is cut at its last bar and the ringing that runs past it is laid over its start, so the
    /// file plays round with no gap and no click; it is mastered as two passes in a row, so the mastering is the same
    /// at the end as at the start.
    public static CueAudio Render(Cue cue, int rate, bool stems = true, CancellationToken ct = default)
    {
        var r = SketchSynth.Render(cue.Composition, withTune: true, stemRooms: stems, ct: ct);
        var mix = Resampler.To(r.Mix, rate);
        var parts = stems ? r.Stems.ToDictionary(x => x.Key, x => Resampler.To(x.Value, rate)) : new Dictionary<ComposerPart, AudioBuffer>();
        ct.ThrowIfCancellationRequested();
        if (!cue.Loop)
            return new CueAudio(Mastering.Process(mix, cue.Composition.Master), parts, 0);

        var a = cue.Composition.ToArrangement();
        var length = (int)Math.Round(a.TotalBars * a.BarSeconds * rate);
        var looped = Wrap(mix, length);
        var twice = new AudioBuffer(rate, looped.Channels.Select(ch => ch.Concat(ch).ToArray()).ToArray());
        var mastered = Mastering.Process(twice, cue.Composition.Master);
        var second = new AudioBuffer(rate, mastered.Channels.Select(ch => ch[length..]).ToArray());
        return new CueAudio(second, parts.ToDictionary(x => x.Key, x => Wrap(x.Value, length)), length);
    }

    /// The first `length` samples, with everything after them added back in from the start.
    public static AudioBuffer Wrap(AudioBuffer b, int length)
    {
        var output = AudioBuffer.Silence(b.SampleRate, b.Channels.Length, length);
        for (var ch = 0; ch < b.Channels.Length; ch++)
        {
            var src = b.Channels[ch];
            var dst = output.Channels[ch];
            for (var i = 0; i < src.Length; i++) dst[i % length] += src[i];
        }
        return output;
    }

    /// Writes a WAV with a sampler chunk that marks the whole file as one forward loop. FMOD, Wwise and samplers read
    /// it; Unity, Unreal and Godot loop the file when the clip is set to loop.
    public static void WriteLoop(string path, AudioBuffer b, long loopEnd, int bits = 24)
    {
        WavFile.Write(path, b, bits);
        var smpl = new byte[8 + 36 + 24];
        Encoding.ASCII.GetBytes("smpl").CopyTo(smpl, 0);
        BinaryPrimitives.WriteUInt32LittleEndian(smpl.AsSpan(4), 36 + 24);
        BinaryPrimitives.WriteUInt32LittleEndian(smpl.AsSpan(8 + 8), (uint)(1_000_000_000.0 / b.SampleRate));   // sample period, ns
        BinaryPrimitives.WriteUInt32LittleEndian(smpl.AsSpan(8 + 12), 60);                                        // unity note
        BinaryPrimitives.WriteUInt32LittleEndian(smpl.AsSpan(8 + 28), 1);                                         // one loop
        BinaryPrimitives.WriteUInt32LittleEndian(smpl.AsSpan(8 + 36 + 8), 0);                                     // start
        BinaryPrimitives.WriteUInt32LittleEndian(smpl.AsSpan(8 + 36 + 12), (uint)Math.Max(0, loopEnd - 1));       // end (inclusive)
        using var f = new FileStream(path, FileMode.Open, FileAccess.ReadWrite);
        f.Seek(0, SeekOrigin.End);
        f.Write(smpl);
        var riff = new byte[4];
        BinaryPrimitives.WriteUInt32LittleEndian(riff, (uint)(f.Length - 8));
        f.Seek(4, SeekOrigin.Begin);
        f.Write(riff);
    }

    /// The loop's last sample (exclusive) as written in a file's sampler chunk, or null when it has none.
    public static long? LoopEnd(string path)
    {
        var d = File.ReadAllBytes(path);
        for (var o = 12; o + 8 <= d.Length;)
        {
            var id = Encoding.ASCII.GetString(d, o, 4);
            var size = (int)BinaryPrimitives.ReadUInt32LittleEndian(d.AsSpan(o + 4));
            if (id == "smpl" && size >= 60) return BinaryPrimitives.ReadUInt32LittleEndian(d.AsSpan(o + 8 + 36 + 12)) + 1L;
            o += 8 + size + (size & 1);
        }
        return null;
    }

    static string Time(double seconds) => $"{(int)(seconds / 60)}:{(int)Math.Round(seconds % 60):00}".Replace(":60", ":59");

    public static string FileSafe(string s)
    {
        var bad = Path.GetInvalidFileNameChars().Concat(['/', '\\', ':', '*', '?', '"', '<', '>', '|']).ToHashSet();
        var clean = new string(s.Where(ch => !bad.Contains(ch)).ToArray()).Trim().TrimEnd('.');
        return clean.Length == 0 ? "Untitled" : clean.Length > 80 ? clean[..80].Trim() : clean;
    }

    /// The file name of a cue's mastered audio.
    public static string AudioName(Cue c, int order) =>
        FileSafe($"{order:00} {c.Number} {c.FullTitle}") + (c.Loop ? " (loop).wav" : ".wav");

    static string Csv(string s) => s.Contains(',') || s.Contains('"') || s.Contains('\n') ? "\"" + s.Replace("\"", "\"\"") + "\"" : s;

    /// The cue sheet, one row per cue, ready to open in Excel or Google Sheets.
    public static string CueSheet(Soundtrack s, IReadOnlyDictionary<Cue, (string File, double Lufs, long Loop)>? audio = null)
    {
        var rate = RateFor(s.Medium);
        var sb = new StringBuilder();
        sb.AppendLine(string.Join(",", "Order", "Cue", "Title", "Plays under", "Kind", "Layer", "Mood", "Intensity", "Key", "Tempo (BPM)", "Bars",
            "Length", "Seconds", "Loop", "Loop start (sample)", "Loop end (sample)", "Theme", "Theme instrument", "Style", "Loudness (LUFS)", "Audio file", "Why"));
        var order = 1;
        foreach (var c in s.Cues)
        {
            var a = c.Arrangement;
            var info = audio is not null && audio.TryGetValue(c, out var x) ? x : default;
            var loopEnd = c.Loop ? (info.Loop > 0 ? info.Loop : (long)Math.Round(a.TotalBars * a.BarSeconds * rate)) : 0;
            sb.AppendLine(string.Join(",", new[]
            {
                order.ToString(CultureInfo.InvariantCulture), c.Number, c.Title, c.Scene, c.Kind.ToString(), c.Layer == CueLayer.Full ? "" : c.Layer.Title(),
                c.Mood.Title(), c.Intensity.ToString("0.00", CultureInfo.InvariantCulture), a.Key.LongName, c.Composition.Bpm.ToString(CultureInfo.InvariantCulture),
                a.TotalBars.ToString(CultureInfo.InvariantCulture), Time(c.Seconds), c.Seconds.ToString("0.0", CultureInfo.InvariantCulture),
                c.Loop ? "Yes" : "No", c.Loop ? "0" : "", c.Loop ? loopEnd.ToString(CultureInfo.InvariantCulture) : "", c.Theme,
                MoodSound.ThemeInstrument(c.Mood), c.Composition.Genre.Title(), info.File is null ? "" : info.Lufs.ToString("0.0", CultureInfo.InvariantCulture),
                info.File ?? AudioName(c, order), string.Join(" ", c.Why),
            }.Select(Csv)));
            order++;
        }
        return sb.ToString();
    }

    /// The music brief: what the score is, its themes, where each plays, and how to put it in a project.
    public static string Brief(Soundtrack s)
    {
        var sb = new StringBuilder();
        var head = $"{s.Title}: soundtrack kit from Booth Vocal Studio";
        sb.AppendLine(head).AppendLine(new string('=', Math.Min(76, head.Length))).AppendLine();
        sb.AppendLine($"Written for:  {s.Medium.Title()}{(s.Source.Length > 0 ? $" ({s.Source}, {s.SourceKind})" : "")}");
        sb.AppendLine($"Cues:         {s.Cues.Count}, about {Time(s.Seconds)} of music{(s.Medium == StoryMedium.Game ? " (counting each level once)" : "")}");
        sb.AppendLine($"Home key:     {s.HomeKey.LongName}");
        sb.AppendLine($"Main feeling: {s.Main.Title()}");
        sb.AppendLine($"Sound:        {(s.Palette == ScorePalette.Auto ? (s.SouthAsian ? "South Asian (Booth picked it: the story is set there)" : "Cinematic (Booth picked it)") : s.Palette.Title())}");
        sb.AppendLine();
        sb.AppendLine("Themes");
        sb.AppendLine();
        foreach (var t in s.Themes)
        {
            var where = s.Cues.Where(c => c.Theme == t.Name || c.Theme == $"{t.Name}'s theme").Select(c => c.Number).Distinct().ToList();
            sb.AppendLine($"  {t.Name,-16} {(t.Name == "Main theme" ? "the story itself: main title, end credits and every scene without a lead character" : $"plays when {t.Name} leads a scene")}");
            if (where.Count > 0) sb.AppendLine($"  {"",-16} cues {string.Join(", ", where)}");
        }
        sb.AppendLine("  Themes/Themes.mid has each one on its own track, in the home key.");
        sb.AppendLine();
        sb.AppendLine("Cues");
        sb.AppendLine();
        foreach (var c in s.Cues)
        {
            sb.AppendLine($"  {c.Number,-5} {c.FullTitle}");
            sb.AppendLine($"        {c.Scene} · {c.Mood.Title()} · {c.Composition.Genre.Title()}, {c.Composition.Bpm} BPM, {c.Arrangement.Key.LongName} · {Time(c.Seconds)}{(c.Loop ? " · loops" : "")}");
            foreach (var w in c.Why) sb.AppendLine($"        {w}");
        }
        sb.AppendLine();
        sb.AppendLine("Putting it in your project");
        sb.AppendLine();
        switch (s.Medium)
        {
            case StoryMedium.Film:
                sb.AppendLine("  Drop the files in Score/ on the timeline at the scene each one is named for. Cues start soft and");
                sb.AppendLine("  end on a held chord, so they can be trimmed or faded at a cut. Stems and MIDI/ has every part of");
                sb.AppendLine("  every cue as its own WAV and MIDI, so a re-recording mixer can duck the drums under dialogue or a");
                sb.AppendLine("  composer can replace Booth's instruments with an orchestra.");
                break;
            case StoryMedium.Book:
                sb.AppendLine("  Score/ is the soundtrack album, one track per chapter, in reading order. For an audiobook, lay each");
                sb.AppendLine("  track under its chapter about 12 dB below the narration, or use the stems to keep only the keys and strings.");
                break;
            default:
                sb.AppendLine("  Loops/ holds every level's music as seamless loops. Each file ends exactly on its last bar and the");
                sb.AppendLine("  ringing is folded back into its start, so it plays round with no gap. Loop points are in the file");
                sb.AppendLine("  (FMOD, Wwise and samplers read them); in Unity, Unreal or Godot set the clip or stream to loop.");
                sb.AppendLine();
                sb.AppendLine("  Explore and Intense layers of a level share tempo, key, chords and length. Start both together and");
                sb.AppendLine("  fade between them as the action changes (vertical layering). In FMOD or Wwise put them on two");
                sb.AppendLine("  tracks of one event with a parameter on their volumes.");
                sb.AppendLine("  Victory and Game Over are short stings to play once over a fade of the loop.");
                break;
        }
        sb.AppendLine();
        sb.AppendLine("About the sound");
        sb.AppendLine();
        sb.AppendLine("  Booth wrote every note from your text; no recordings of other music are used. The audio is played on");
        sb.AppendLine("  Booth's built-in instruments. For the final mix, put your own instruments or sample libraries on the MIDI,");
        sb.AppendLine("  or open a cue in Booth's composer and take it to the studio to play it with FL Studio or Ardour.");
        sb.AppendLine("  Score.json opens the whole score in Booth again.");
        return sb.ToString();
    }

    /// The themes, one MIDI track each, two bars of the motif and two bars of its answer, in the home key.
    public static byte[] ThemesMidi(Soundtrack s)
    {
        var sections = new List<Section>();
        var tracks = new List<MidiTrack>();
        for (var i = 0; i < s.Themes.Count; i++)
        {
            var t = s.Themes[i];
            var start = i * 4;
            sections.Add(new Section(t.Name, start + 1, 4, SectionKind.Verse));
            var tonic = Leitmotif.Tonic(t, s.HomeKey, 60, 79);
            var notes = Leitmotif.Notes(t, s.HomeKey, tonic, start * 4.0, 88).Concat(Leitmotif.Notes(t, s.HomeKey, tonic, start * 4.0 + 8, 82, 1)).ToList();
            int[] voices = [40, 71, 42];   // violin, clarinet, cello for the characters
            tracks.Add(new MidiTrack(t.Name, i, i == 0 ? MoodSound.ThemeProgram(s.Main) : voices[(i - 1) % voices.Length], notes));
        }
        var a = Arrangement.For(Genre.Ballad, s.HomeKey, 80) with { Sections = sections };
        return MidiFile.Write($"{s.Title} themes", a, tracks);
    }

    /// The MIDI tracks of a cue: the composer's parts, with the theme named and voiced for its instrument.
    public static List<MidiTrack> Tracks(Cue c) => ProducerPack.Tracks(c.Composition)
        .Select(t => t.Name == "Guide tune" ? t with { Name = $"Theme ({c.Theme}, {MoodSound.ThemeInstrument(c.Mood)})", Program = MoodSound.ThemeProgram(c.Mood) } : t)
        .ToList();

    /// About how big the kit will be, in bytes: 24-bit stereo audio barely shrinks in a ZIP, and stems are most of it.
    public static long EstimateBytes(Soundtrack s, bool stems)
    {
        var rate = RateFor(s.Medium);
        double total = 0;
        foreach (var c in s.Cues)
        {
            var parts = stems ? ComposerPartInfo.All.Count(c.Composition.Plays) : 0;
            total += (c.Seconds + (c.Loop ? 0 : 2.5)) * rate * 2 * 3 * (1 + parts);
        }
        return (long)(total * 0.93);
    }

    /// Writes the kit as `<title> soundtrack kit.zip` in `folder` and returns its path. `progress` gets a line per step
    /// and the fraction done. Without `stems`, each cue's folder holds its MIDI, sheet and composition only.
    public static string Write(Soundtrack s, string folder, Action<string, double>? progress = null, CancellationToken ct = default, bool stems = true)
    {
        var title = FileSafe(s.Title.Length > 0 ? s.Title : "My story");
        var rate = RateFor(s.Medium);
        Directory.CreateDirectory(folder);
        var work = Path.Combine(Path.GetTempPath(), "booth-score-" + Guid.NewGuid().ToString("N"));
        var root = Path.Combine(work, title + " soundtrack kit");
        var game = s.Medium == StoryMedium.Game;
        var mixes = Path.Combine(root, game ? "Loops" : "Score");
        Directory.CreateDirectory(mixes);
        Directory.CreateDirectory(Path.Combine(root, "Themes"));
        var parts = Path.Combine(root, "Stems and MIDI");
        try
        {
            var audio = new Dictionary<Cue, (string File, double Lufs, long Loop)>();
            for (var i = 0; i < s.Cues.Count; i++)
            {
                ct.ThrowIfCancellationRequested();
                var c = s.Cues[i];
                progress?.Invoke($"Playing {c.Number} {c.FullTitle}", (double)i / s.Cues.Count * 0.92);
                var r = Render(c, rate, stems, ct);
                var name = AudioName(c, i + 1);
                var file = Path.Combine(mixes, name);
                if (c.Loop) WriteLoop(file, r.Mix, r.LoopSamples); else WavFile.Write(file, r.Mix, 24);
                audio[c] = (Path.GetRelativePath(root, file).Replace('\\', '/'), Loudness.Integrated(r.Mix), r.LoopSamples);

                var cueFolder = Path.Combine(parts, FileSafe($"{c.Number} {c.FullTitle}"));
                if (stems) Directory.CreateDirectory(Path.Combine(cueFolder, "Stems"));
                Directory.CreateDirectory(Path.Combine(cueFolder, "MIDI"));
                // One gain for every stem, so they keep their balance and add up to the mix without clipping.
                var sum = AudioBuffer.Silence(rate, 2, r.Stems.Values.FirstOrDefault()?.Length ?? 0);
                foreach (var st in r.Stems.Values)
                    for (var ch = 0; ch < 2; ch++)
                        for (var k = 0; k < sum.Length && k < st.Length; k++) sum.Channels[ch][k] += st.Channels[ch][k];
                var peak = Math.Max(1e-6f, sum.Peak());
                var gain = peak > 0.7f ? 0.7f / peak : 1f;
                var n = 1;
                foreach (var part in ComposerPartInfo.All)
                {
                    if (!r.Stems.TryGetValue(part, out var st)) continue;
                    var copy = new AudioBuffer(st.SampleRate, st.Channels.Select(x => (float[])x.Clone()).ToArray());
                    copy.Gain(gain);
                    var stemName = $"{n++:00} {(part == ComposerPart.Melody ? "Theme" : part.Title())}.wav";
                    if (c.Loop) WriteLoop(Path.Combine(cueFolder, "Stems", stemName), copy, r.LoopSamples); else WavFile.Write(Path.Combine(cueFolder, "Stems", stemName), copy, 24);
                }
                var a = c.Arrangement;
                var tracks = Tracks(c);
                File.WriteAllBytes(Path.Combine(cueFolder, "MIDI", "All parts.mid"), MidiFile.Write(c.FullTitle, a, tracks));
                foreach (var t in tracks) File.WriteAllBytes(Path.Combine(cueFolder, "MIDI", FileSafe(t.Name) + ".mid"), MidiFile.Write(t.Name, a, [t]));
                File.WriteAllText(Path.Combine(cueFolder, "Song sheet.txt"), ProducerPack.Sheet(c.Composition));
                File.WriteAllText(Path.Combine(cueFolder, "Composition.json"), JsonSerializer.Serialize(c.Composition, Library.Json));
            }

            progress?.Invoke("Writing the cue sheet and brief", 0.95);
            File.WriteAllBytes(Path.Combine(root, "Themes", "Themes.mid"), ThemesMidi(s));
            // A byte-order mark, so Excel reads names with accents and Urdu correctly.
            File.WriteAllText(Path.Combine(root, "Cue sheet.csv"), CueSheet(s, audio), new UTF8Encoding(true));
            File.WriteAllText(Path.Combine(root, "Read me first.txt"), Brief(s));
            File.WriteAllText(Path.Combine(root, "Score.json"), JsonSerializer.Serialize(s, Library.Json));

            var zip = Path.Combine(folder, title + " soundtrack kit.zip");
            if (File.Exists(zip)) File.Delete(zip);
            ZipFile.CreateFromDirectory(work, zip, CompressionLevel.Optimal, includeBaseDirectory: false);
            progress?.Invoke("Done", 1);
            return zip;
        }
        finally
        {
            try { Directory.Delete(work, recursive: true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
    }
}
