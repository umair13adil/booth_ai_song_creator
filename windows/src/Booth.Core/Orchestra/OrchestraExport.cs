using Booth.Core.Audio;
using Booth.Core.Composer;
using Booth.Core.Music;

namespace Booth.Core.Orchestra;

/// Saves a performance: a WAV of exactly what was heard, and a MIDI file with a track per instrument to open in
/// FL Studio (or any DAW) and play with real orchestral libraries.
public static class OrchestraExport
{
    public static void SaveWav(string path, IReadOnlyList<PlayedNote> notes, int bpm, int sampleRate = 48000, OrchestraPalette? palette = null, int bits = 24) =>
        SaveWav(path, OrchestraBand.RenderOffline(notes, bpm, sampleRate, palette: palette), sampleRate, bits);

    public static void SaveWav(string path, OfflineRender render, int bits = 24) => SaveWav(path, render.Stereo, render.SampleRate, bits);

    static void SaveWav(string path, float[] inter, int sampleRate, int bits)
    {
        var frames = inter.Length / 2;
        var l = new float[frames];
        var r = new float[frames];
        for (var i = 0; i < frames; i++) { l[i] = inter[2 * i]; r[i] = inter[2 * i + 1]; }
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
        WavFile.Write(path, new AudioBuffer(sampleRate, [l, r]), bits);
    }

    public static byte[] Midi(string title, IReadOnlyList<PlayedNote> notes, OrchestraBrief brief)
    {
        var arrangement = Arrangement.For(Genre.Pop, brief.Key, brief.Bpm);
        var tracks = notes.GroupBy(n => n.Instrument).OrderBy(g => g.Key).Select(g => new MidiTrack(
            brief.Palette.Title(g.Key),
            g.Key.IsDrums() ? 9 : (int)g.Key < 9 ? (int)g.Key : Math.Min(15, (int)g.Key + 1),   // channel 10 (9) is drums
            brief.Palette.Program(g.Key),
            g.Select(n => new NoteEvent(n.Bar, 1 + n.Step / 4.0, n.Midi, n.Velocity, Math.Max(0.25, n.Steps / 4.0))).ToList())).ToList();
        return MidiFile.Write(title, arrangement, tracks);
    }

    public static void SaveMidi(string path, string title, IReadOnlyList<PlayedNote> notes, OrchestraBrief brief)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
        File.WriteAllBytes(path, Midi(title, notes, brief));
    }

    /// The notes of one plan section as the band played it, moved to start at bar 1, at most `maxSeconds` long:
    /// the part of a performance that goes into a short. Empty when that section wasn't played.
    public static List<PlayedNote> Section(IReadOnlyList<PlayedNote> notes, IReadOnlyDictionary<int, int> barMap, ScorePlan plan, int section, double maxSeconds = 60)
    {
        var first = plan.StartBar(section);
        var last = first + plan.Sections[section].Bars - 1;
        var bars = barMap.Where(kv => kv.Value >= first && kv.Value <= last).Select(kv => kv.Key).OrderBy(b => b).ToList();
        if (bars.Count == 0) return [];
        // The first unbroken run of performance bars that played this section.
        var run = new List<int> { bars[0] };
        foreach (var b in bars.Skip(1)) { if (b == run[^1] + 1) run.Add(b); else break; }
        var most = Math.Max(1, (int)(maxSeconds / plan.Brief.BarSeconds));
        run = run.Take(most).ToList();
        var from = run[0];
        var to = run[^1];
        return notes.Where(n => n.Bar >= from && n.Bar <= to).Select(n => n with { Bar = n.Bar - from + 1 }).ToList();
    }
}
