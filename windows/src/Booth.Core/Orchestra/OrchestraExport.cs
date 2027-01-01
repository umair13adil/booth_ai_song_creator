using Booth.Core.Audio;
using Booth.Core.Composer;
using Booth.Core.Music;

namespace Booth.Core.Orchestra;

/// Saves a performance: a WAV of exactly what was heard, and a MIDI file with a track per instrument to open in
/// FL Studio (or any DAW) and play with real orchestral libraries.
public static class OrchestraExport
{
    public static void SaveWav(string path, IReadOnlyList<PlayedNote> notes, int bpm, int sampleRate = 48000, OrchestraPalette? palette = null)
    {
        var inter = OrchestraBand.RenderOffline(notes, bpm, sampleRate, palette: palette);
        var frames = inter.Length / 2;
        var l = new float[frames];
        var r = new float[frames];
        for (var i = 0; i < frames; i++) { l[i] = inter[2 * i]; r[i] = inter[2 * i + 1]; }
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
        WavFile.Write(path, new AudioBuffer(sampleRate, [l, r]));
    }

    public static byte[] Midi(string title, IReadOnlyList<PlayedNote> notes, OrchestraBrief brief)
    {
        var arrangement = Arrangement.For(Genre.Pop, brief.Key, brief.Bpm);
        var tracks = notes.GroupBy(n => n.Instrument).OrderBy(g => g.Key).Select(g => new MidiTrack(
            brief.Palette.Title(g.Key),
            g.Key == Instrument.Percussion ? 9 : (int)g.Key,
            brief.Palette.Program(g.Key),
            g.Select(n => new NoteEvent(n.Bar, 1 + n.Step / 4.0, n.Midi, n.Velocity, Math.Max(0.25, n.Steps / 4.0))).ToList())).ToList();
        return MidiFile.Write(title, arrangement, tracks);
    }

    public static void SaveMidi(string path, string title, IReadOnlyList<PlayedNote> notes, OrchestraBrief brief)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
        File.WriteAllBytes(path, Midi(title, notes, brief));
    }
}
