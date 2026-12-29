using System.Text;
using Booth.Core.Music;

namespace Booth.Core.Composer;

/// One track of a MIDI file: its name, the General MIDI channel and instrument, and its notes.
public sealed record MidiTrack(string Name, int Channel, int Program, IReadOnlyList<NoteEvent> Notes);

/// Writes standard MIDI files (type 1, 480 ticks a beat) that every DAW opens: FL Studio, Ableton, Logic, Cubase,
/// Pro Tools, Reaper, Studio One. The first track holds the tempo, 4/4, the key and a marker at each section.
public static class MidiFile
{
    public const int Ticks = 480;

    public static byte[] Write(string title, Arrangement a, IReadOnlyList<MidiTrack> tracks)
    {
        using var ms = new MemoryStream();
        Chunk(ms, "MThd", [0, 1, (byte)((tracks.Count + 1) >> 8), (byte)(tracks.Count + 1), Ticks >> 8, Ticks & 0xff]);
        Chunk(ms, "MTrk", Conductor(title, a));
        foreach (var t in tracks) Chunk(ms, "MTrk", Track(t));
        return ms.ToArray();
    }

    static byte[] Conductor(string title, Arrangement a)
    {
        var e = new List<(long Tick, byte[] Data)>
        {
            (0, Meta(0x03, Encoding.UTF8.GetBytes(title))),
            (0, Meta(0x51, Tempo(a.ExactBpm))),
            (0, Meta(0x58, [4, 2, 24, 8])),
            (0, Meta(0x59, KeySignature(a.Key))),
        };
        foreach (var s in a.Sections) e.Add(((s.StartBar - 1) * 4L * Ticks, Meta(0x06, Encoding.UTF8.GetBytes(s.Name))));
        return Events(e, a.TotalBars * 4L * Ticks);
    }

    static byte[] Track(MidiTrack t)
    {
        var ch = (byte)(t.Channel & 0x0f);
        var e = new List<(long Tick, byte[] Data)> { (0, Meta(0x03, Encoding.UTF8.GetBytes(t.Name))) };
        if (ch != 9) e.Add((0, [(byte)(0xC0 | ch), (byte)Math.Clamp(t.Program, 0, 127)]));
        long end = 0;
        foreach (var n in t.Notes)
        {
            var on = (long)Math.Round(n.StartBeats * Ticks);
            var off = on + Math.Max(1, (long)Math.Round(n.Length * Ticks));
            var key = (byte)Math.Clamp(n.Note, 0, 127);
            e.Add((on, [(byte)(0x90 | ch), key, (byte)Math.Clamp(n.Velocity, 1, 127)]));
            e.Add((off, [(byte)(0x80 | ch), key, 0]));
            end = Math.Max(end, off);
        }
        return Events(e, end);
    }

    /// Events in time order; at the same tick, notes stop before new ones start, so repeated notes aren't cut short.
    static byte[] Events(List<(long Tick, byte[] Data)> events, long end)
    {
        static int Order(byte[] d) => d[0] == 0xFF ? 0 : (d[0] & 0xF0) == 0x80 ? 1 : (d[0] & 0xF0) == 0xC0 ? 2 : 3;
        var sorted = events.Select((x, i) => (x.Tick, x.Data, i)).OrderBy(x => x.Tick).ThenBy(x => Order(x.Data)).ThenBy(x => x.i).ToList();
        using var ms = new MemoryStream();
        long now = 0;
        foreach (var (tick, data, _) in sorted)
        {
            VarLen(ms, tick - now);
            ms.Write(data);
            now = tick;
        }
        VarLen(ms, Math.Max(0, end - now));
        ms.Write([0xFF, 0x2F, 0x00]);
        return ms.ToArray();
    }

    static byte[] Meta(byte type, byte[] data)
    {
        using var ms = new MemoryStream();
        ms.WriteByte(0xFF);
        ms.WriteByte(type);
        VarLen(ms, data.Length);
        ms.Write(data);
        return ms.ToArray();
    }

    static byte[] Tempo(double bpm)
    {
        var us = (int)Math.Round(60_000_000 / bpm);
        return [(byte)(us >> 16), (byte)(us >> 8), (byte)us];
    }

    /// Sharps (positive) or flats (negative) of the key, and minor or not, the way MIDI wants them.
    public static byte[] KeySignature(MusicalKey key)
    {
        var major = key.Minor ? (key.Root + 3) % 12 : key.Root;
        sbyte[] fifths = [0, 7, 2, -3, 4, -1, 6, 1, -4, 3, -2, 5];   // C C# D Eb E F F# G Ab A Bb B (majors)
        var sf = fifths[major];
        if (key.Minor && sf == 7) sf = -5;   // A# minor reads as Bb minor
        return [(byte)sf, (byte)(key.Minor ? 1 : 0)];
    }

    static void VarLen(Stream s, long value)
    {
        var v = (ulong)Math.Max(0, value);
        var buffer = new Stack<byte>();
        buffer.Push((byte)(v & 0x7f));
        while ((v >>= 7) > 0) buffer.Push((byte)((v & 0x7f) | 0x80));
        while (buffer.Count > 0) s.WriteByte(buffer.Pop());
    }

    static void Chunk(Stream s, string id, byte[] data)
    {
        s.Write(Encoding.ASCII.GetBytes(id));
        s.Write([(byte)(data.Length >> 24), (byte)(data.Length >> 16), (byte)(data.Length >> 8), (byte)data.Length]);
        s.Write(data);
    }
}
