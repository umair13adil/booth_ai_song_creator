using System.IO.Compression;
using System.Text;
using Booth.Core.Audio;
using Booth.Core.Music;

namespace Booth.Core.Composer;

/// Everything a producer needs to take a composed song further in their own DAW, in one ZIP:
/// the mastered instrumental, the same with the guide tune, a stem for every part, MIDI for every part (one file with
/// all of them too), a song sheet Booth can read back in, and a page that explains it all.
public static class ProducerPack
{
    /// The General MIDI instrument closest to each of Booth's keys sounds.
    public static int MidiProgram(KeysTone t) => t switch
    {
        KeysTone.ElectricPiano => 4, KeysTone.Pluck => 25, KeysTone.Organ => 17, KeysTone.Synth => 81, KeysTone.Harmonium => 20, KeysTone.Tumbi => 105, _ => 0,
    };

    /// The MIDI tracks of a composition, in the order a producer expects them.
    public static List<MidiTrack> Tracks(Composition c)
    {
        var notes = c.Notes();
        var keys = SketchSynth.ToneFor(c.Genre.KeysSound());
        var eight = c.Kit == DrumKit.EightOhEight && c.Genre is Genre.Trap or Genre.HipHop or Genre.Rnb or Genre.Reggaeton;
        var tracks = new List<MidiTrack>
        {
            new("Drums", 9, 0, notes[ComposerPart.Drums]),
            new(eight ? "808 bass" : "Bass", 1, eight ? 38 : 33, notes[ComposerPart.Bass]),
            new($"Keys ({c.Genre.KeysSound()})", 0, MidiProgram(keys), notes[ComposerPart.Keys]),
        };
        if (c.Strings) tracks.Add(new("Strings", 2, 48, notes[ComposerPart.Strings]));
        if (c.GuideTune) tracks.Add(new("Guide tune", 3, 53, notes[ComposerPart.Melody]));
        return tracks;
    }

    static string Time(double seconds) => $"{(int)(seconds / 60)}:{(int)(seconds % 60):00}";

    /// A song sheet in the form Booth's "From a song sheet" reads, so the song can come back into Booth or go to an AI.
    public static string Sheet(Composition c)
    {
        var a = c.ToArrangement();
        var chords = a.ChordPerBar;
        var sb = new StringBuilder();
        sb.AppendLine(c.Title.Length > 0 ? c.Title : "My song");
        sb.AppendLine();
        sb.AppendLine("Track Specs");
        sb.AppendLine();
        sb.AppendLine($"* Key: {MusicalKey.Names[a.Key.Root]} {(a.Key.Minor ? "Minor" : "Major")}");
        sb.AppendLine($"* Tempo: {c.Bpm} BPM ({c.Genre.Title()})");
        sb.AppendLine("* Time Signature: 4/4");
        if (c.Groove is { } g)
        {
            static string Beats(IEnumerable<double> b) => string.Join(" & ", b.Select(x => x == Math.Floor(x) ? $"Beat {(int)x}" : $"the \"and\" of Beat {(int)x}"));
            var back = g.Backbeat == Backbeat.Snare ? "Snare" : g.Backbeat == Backbeat.Rim ? "Rimshot" : "Snare/Rimshot";
            sb.AppendLine($"* Rhythm Feel: Kick on {Beats(g.Kicks)}; {back} on {Beats(g.Backbeats)}{(g.Ghost16 ? $"; {g.Percussion ?? "shaker"} ghost notes on 16ths" : "")}.");
        }
        sb.AppendLine();
        sb.AppendLine("Song Structure");
        foreach (var s in a.Sections)
        {
            sb.AppendLine($"[{s.Name} — {s.Bars} Bars]");
            var row = Enumerable.Range(s.StartBar, s.Bars).Where(b => b - 1 < chords.Length).Select(b => chords[b - 1].NameIn(a.Key)).ToList();
            for (var i = 0; i < row.Count; i += 4)
                sb.AppendLine("| " + string.Join(" | ", row.Skip(i).Take(4)) + " |");
            if (s.Cues?.DrumsFromBar is { } d) sb.AppendLine($"Bring in the drums on bar {d}. Bring in the bass on bar {s.Cues.BassFromBar ?? d}.");
            if (s.Cues?.DropOutBeat is { } drop) sb.AppendLine($"The band stops on beat {(int)drop} of bar {s.Bars}.");
            if (s.Cues?.SustainEnd == true) sb.AppendLine("Ending on a sustained chord.");
        }
        return sb.ToString();
    }

    /// The page a producer reads first.
    public static string ReadMe(Composition c)
    {
        var a = c.ToArrangement();
        var bar = 240.0 / a.ExactBpm;
        var chords = a.ChordPerBar;
        var sb = new StringBuilder();
        var title = c.Title.Length > 0 ? c.Title : "My song";
        sb.AppendLine($"{title}: producer pack from Booth Vocal Studio");
        sb.AppendLine(new string('=', Math.Min(72, title.Length + 38)));
        sb.AppendLine();
        sb.AppendLine($"Key:        {a.Key.LongName}");
        sb.AppendLine($"Tempo:      {c.Bpm} BPM, 4/4");
        sb.AppendLine($"Length:     {a.TotalBars} bars, {Time(a.TotalBars * bar)}");
        sb.AppendLine($"Style:      {c.Genre.Title()}{(c.TemplateTitle.Length > 0 ? $" (from the \"{c.TemplateTitle}\" template)" : "")}");
        sb.AppendLine($"Groove:     {(c.Groove is { } g ? g.Summary : c.Drums.Title())}, {c.Kit.Name()} kit");
        sb.AppendLine($"Mastering:  {Mastering.Title(c.Master)} on the full mixes only. Stems and MIDI are untouched.");
        sb.AppendLine();
        sb.AppendLine("Structure (bar numbers from 1, times from 0:00)");
        sb.AppendLine();
        foreach (var s in a.Sections)
        {
            var row = string.Join(" ", Enumerable.Range(s.StartBar, s.Bars).Where(b => b - 1 < chords.Length).Select(b => chords[b - 1].NameIn(a.Key)));
            sb.AppendLine($"  {s.Name,-14} bars {s.StartBar,3}-{s.EndBar - 1,-3}  {Time((s.StartBar - 1) * bar)}  {row}");
        }
        sb.AppendLine();
        sb.AppendLine("What's in here");
        sb.AppendLine();
        sb.AppendLine("  Instrumental (mastered).wav   the band, mastered, no guide tune. 44.1 kHz, 24-bit.");
        if (c.GuideTune) sb.AppendLine("  With guide tune (mastered).wav  the same with the guide tune on top, to hear the melody idea.");
        sb.AppendLine("  Stems/                        one WAV per part, at its level in the mix, all starting at 0:00.");
        sb.AppendLine("                                Add them up and you get the unmastered mix. Room reverb is printed in.");
        sb.AppendLine("  MIDI/All parts.mid            every part on its own track, with tempo, key and section markers.");
        sb.AppendLine("  MIDI/<part>.mid               the same parts one file each. Drums use General MIDI notes on channel 10.");
        sb.AppendLine("  Song sheet.txt                key, tempo and chords per bar. Booth's \"From a song sheet\" reads it back.");
        sb.AppendLine();
        sb.AppendLine("Notes for the producer");
        sb.AppendLine();
        sb.AppendLine("  The sounds are Booth's built-in sketch instruments. The MIDI is the real arrangement: put your own");
        sb.AppendLine("  instruments on it and keep, change or replace anything.");
        if (c.GuideTune)
            sb.AppendLine("  The guide tune is a melody idea Booth wrote for the singer to learn and change. The singer's own melody wins.");
        sb.AppendLine("  Booth plays every song in 4/4 and on a steady tempo, so the grid lines up from bar 1.");
        return sb.ToString();
    }

    static string FileSafe(string s)
    {
        var bad = Path.GetInvalidFileNameChars().Concat(['/', '\\', ':', '*', '?', '"', '<', '>', '|']).ToHashSet();
        var clean = new string(s.Where(ch => !bad.Contains(ch)).ToArray()).Trim();
        return clean.Length == 0 ? "My song" : clean;
    }

    /// Writes the pack as `<title> producer pack.zip` in `folder` and returns its path. `progress` gets a line per step.
    public static string Write(Composition c, string folder, Action<string>? progress = null, CancellationToken ct = default)
    {
        var title = FileSafe(c.Title.Length > 0 ? c.Title : "My song");
        Directory.CreateDirectory(folder);
        var work = Path.Combine(Path.GetTempPath(), "booth-pack-" + Guid.NewGuid().ToString("N"));
        var root = Path.Combine(work, title + " producer pack");
        Directory.CreateDirectory(Path.Combine(root, "Stems"));
        Directory.CreateDirectory(Path.Combine(root, "MIDI"));
        try
        {
            progress?.Invoke("Playing the band");
            var full = SketchSynth.Render(c, withTune: true, stemRooms: true, ct: ct);
            progress?.Invoke("Mastering");
            var plain = AudioBuffer.Silence(SketchSynth.Rate, 2, full.Mix.Length);
            foreach (var (part, stem) in full.Stems)
            {
                if (part == ComposerPart.Melody) continue;
                for (var ch = 0; ch < 2; ch++)
                    for (var i = 0; i < plain.Length; i++) plain.Channels[ch][i] += stem.Channels[ch][i];
            }
            WavFile.Write(Path.Combine(root, "Instrumental (mastered).wav"), Mastering.Process(plain, c.Master), 24);
            if (c.GuideTune) WavFile.Write(Path.Combine(root, "With guide tune (mastered).wav"), Mastering.Process(full.Mix, c.Master), 24);
            ct.ThrowIfCancellationRequested();

            progress?.Invoke("Writing the stems");
            // One gain for every stem, so they keep their balance and add up to the mix without clipping.
            var peak = Math.Max(1e-6f, full.Mix.Peak());
            var gain = peak > 0.7f ? 0.7f / peak : 1f;
            var number = 1;
            foreach (var part in ComposerPartInfo.All)
            {
                if (!full.Stems.TryGetValue(part, out var stem)) continue;
                var copy = new AudioBuffer(stem.SampleRate, stem.Channels.Select(ch => (float[])ch.Clone()).ToArray());
                copy.Gain(gain);
                WavFile.Write(Path.Combine(root, "Stems", $"{number++:00} {part.Title()}.wav"), copy, 24);
            }

            progress?.Invoke("Writing the MIDI");
            var a = c.ToArrangement();
            var tracks = Tracks(c);
            File.WriteAllBytes(Path.Combine(root, "MIDI", "All parts.mid"), MidiFile.Write(title, a, tracks));
            foreach (var t in tracks) File.WriteAllBytes(Path.Combine(root, "MIDI", FileSafe(t.Name) + ".mid"), MidiFile.Write(t.Name, a, [t]));
            File.WriteAllText(Path.Combine(root, "Song sheet.txt"), Sheet(c));
            File.WriteAllText(Path.Combine(root, "Read me first.txt"), ReadMe(c));

            var zip = Path.Combine(folder, title + " producer pack.zip");
            if (File.Exists(zip)) File.Delete(zip);
            ZipFile.CreateFromDirectory(work, zip, CompressionLevel.Optimal, includeBaseDirectory: false);
            progress?.Invoke("Done");
            return zip;
        }
        finally
        {
            try { Directory.Delete(work, recursive: true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
    }
}
