using System.Runtime.InteropServices;
using System.Security.Cryptography;
using Booth.Core.Acapella;
using Booth.Core.Audio;
using Booth.Core.Engine;
using Booth.Core.Model;
using Microsoft.ML.OnnxRuntime;

namespace Booth.Core;

/// A song taken apart into its voice and everything else, and the files to listen to. Together the two are the song again.
public sealed record SplitSong(string Name, AudioBuffer Song, AudioBuffer Voice, AudioBuffer Music, string SongFile, string VoiceFile, string MusicFile)
{
    /// Quieter than this against the song (-40 dB), what came out isn't singing.
    public bool HasVoice => Loud(Voice) > Loud(Song) * 0.01;
    static double Loud(AudioBuffer b) => Math.Sqrt(b.Channels.Sum(c => c.Sum(v => (double)v * v)) / Math.Max(1, b.Length));
}

/// "Extract a vocal": the singing on its own, from a finished song. The song itself is never changed.
public sealed partial class Producer
{
    /// Beside the songs, one folder per song.
    public string AcapellaFolder(string name) => Path.Combine(LibraryRoot, "Acapellas", Library.FileName(name));

    /// Takes the song apart. It can take minutes, so what comes out is kept: the same song again is there at once.
    public SplitSong TakeApart(string name, AudioBuffer song, Func<float[], CancellationToken, IVoiceNet> open, IProgress<ExtractProgress>? progress = null, CancellationToken ct = default)
    {
        VoiceExtractor.Check(song);
        var folder = Path.Combine(AcapellaFolder(name), "Listen");
        song = VoiceExtractor.Prepare(song);
        var key = MixWindow.Hash([.. song.Channels.SelectMany(c => SHA256.HashData(MemoryMarshal.AsBytes(c.AsSpan())))]);
        string File(string part) => Path.Combine(folder, $"{part} {key}.wav");
        AudioBuffer? voice = null;
        if (System.IO.File.Exists(File("voice")))
        {
            try { voice = WavFile.Read(File("voice")); }
            catch (Exception e) when (e is IOException or InvalidDataException or UnauthorizedAccessException) { }
            if (voice?.Length != song.Length || voice.Channels.Length != 2) voice = null;
        }
        if (voice is null)
        {
            voice = Extract(song, open, progress, ct);
            Keep(File("voice"), voice);
            Log.Step("took_out_vocal", name);
        }
        var music = VoiceExtractor.Without(song, voice);
        if (!System.IO.File.Exists(File("song"))) Keep(File("song"), song);
        if (!System.IO.File.Exists(File("music"))) Keep(File("music"), music);
        return new SplitSong(name, song, voice, music, File("song"), File("voice"), File("music"));

        // 32-bit, because a voice or a band alone can be louder than the song they came from.
        static void Keep(string file, AudioBuffer b)
        {
            WavFile.Write(file + ".tmp", b, 32);
            System.IO.File.Move(file + ".tmp", file, true);
        }
    }

    static AudioBuffer Extract(AudioBuffer song, Func<float[], CancellationToken, IVoiceNet> open, IProgress<ExtractProgress>? progress, CancellationToken ct)
    {
        try
        {
            using (var net = open(VoiceExtractor.Trial(song), ct))
            {
                try { return VoiceExtractor.Extract(song, net, progress, ct); }
                catch (Exception e) when (net.OnGpu && e is OnnxRuntimeException or InvalidDataException) { net.GaveUp(e.Message); }
            }
            // The graphics card stopped halfway. The processor always works, only slower.
            using var again = open(VoiceExtractor.Trial(song), ct);
            return VoiceExtractor.Extract(song, again, progress, ct);
        }
        catch (Exception e) when (e is OnnxRuntimeException or OutOfMemoryException)
        {
            throw new InvalidOperationException("Booth couldn't finish this song. It needs about 4 GB of free memory: close other programs and try again.", e);
        }
    }

    /// Saves one part as a 24-bit WAV, or in the format `convert` makes from a 16-bit WAV. Earlier ones stay.
    public string SavePart(string name, AudioBuffer part, string what, string ext = ".wav", Action<string, string>? convert = null)
    {
        var folder = AcapellaFolder(name);
        Directory.CreateDirectory(folder);
        var file = Path.Combine(folder, $"{Library.FileName(name)} {what}{ext}");
        for (var n = 2; File.Exists(file); n++) file = Path.Combine(folder, $"{Library.FileName(name)} {what} {n}{ext}");
        // Turned down only if it would clip.
        var audio = part;
        if (part.Peak() > 0.999f) { audio = new AudioBuffer(part.SampleRate, [.. part.Channels.Select(c => (float[])c.Clone())]); audio.NormalizePeak(-0.1); }
        if (convert is null) WavFile.Write(file, audio, 24);
        else
        {
            var plain = Path.Combine(Path.GetTempPath(), $"booth-part-{Guid.NewGuid():N}.wav");
            try { WavFile.Write(plain, audio, 16); convert(plain, file); }
            catch { if (File.Exists(file)) File.Delete(file); throw; }
            finally { File.Delete(plain); }
        }
        Log.Step("saved_part", Path.GetFileName(file));
        return file;
    }
}
