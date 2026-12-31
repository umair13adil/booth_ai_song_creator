using System.Text.Json;
using Booth.Core.Audio;
using Booth.Core.Engine;
using Booth.Core.Model;

namespace Booth.Core;

/// "Tune a vocal": any recording, tuned and saved, with no song and no music program. The recording itself is never changed.
public sealed partial class Producer
{
    /// Beside the songs, one folder per recording: what's saved, and the settings, so dropping the same file in again carries on.
    public string TuneFolder(string name) => Path.Combine(LibraryRoot, "Tuned vocals", Library.FileName(name));

    sealed record TuneNote(long Samples, int Rate, TuneSettings Settings);
    string TuneFile(string name) => Path.Combine(TuneFolder(name), "tuning.json");

    public void KeepTuning(string name, VocalTake take, TuneSettings settings)
    {
        Directory.CreateDirectory(TuneFolder(name));
        File.WriteAllText(TuneFile(name), JsonSerializer.Serialize(new TuneNote(take.Audio.Length, take.Audio.SampleRate, settings), Library.Json));
    }

    /// The settings kept for this recording. Null for a new one, or another recording with the same name.
    public TuneSettings? KeptTuning(string name, VocalTake take)
    {
        try
        {
            if (!File.Exists(TuneFile(name))) return null;
            var n = JsonSerializer.Deserialize<TuneNote>(File.ReadAllText(TuneFile(name)), Library.Json);
            return n is { Settings: { Key: not null, Fixes: not null } } && n.Samples == take.Audio.Length && n.Rate == take.Audio.SampleRate ? n.Settings : null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { return null; }
    }

    /// The two files to listen to and compare: tuned, and as it was sung, just as loud.
    public (string Tuned, string Sung) TunePreview(string name, VocalTake take, TuneSettings settings, CancellationToken ct = default)
    {
        var folder = Path.Combine(TuneFolder(name), "Listen");
        var key = MixWindow.Hash($"{VoiceTuner.Revision}|{take.Audio.Length}|{settings.SoundKey}");
        string tuned = Path.Combine(folder, $"tuned {key}.wav"), sung = Path.Combine(folder, $"sung {key}.wav");
        if (File.Exists(tuned) && File.Exists(sung)) return (tuned, sung);
        var audio = take.Render(settings, ct);
        var plain = take.AsSung(audio);
        ct.ThrowIfCancellationRequested();
        WavFile.Write(sung + ".tmp", plain, 16);
        WavFile.Write(tuned + ".tmp", audio, 16);
        File.Move(sung + ".tmp", sung, overwrite: true);
        File.Move(tuned + ".tmp", tuned, overwrite: true);
        Tidy(folder, tuned, sung);
        return (tuned, sung);
    }

    /// Saves the tuned vocal as a 24-bit WAV. Another format comes from `convert`, which gets a 16-bit WAV (44.1 or 48 kHz)
    /// and the file to make. Earlier ones stay.
    public string SaveTuned(string name, VocalTake take, TuneSettings settings, string ext = ".wav", Action<string, string>? convert = null, CancellationToken ct = default)
    {
        var folder = TuneFolder(name);
        Directory.CreateDirectory(folder);
        var file = Path.Combine(folder, $"{Library.FileName(name)} tuned{ext}");
        for (var n = 2; File.Exists(file); n++) file = Path.Combine(folder, $"{Library.FileName(name)} tuned {n}{ext}");
        var audio = take.Render(settings, ct);
        if (convert is null) WavFile.Write(file, audio, 24);
        else
        {
            var plain = Path.Combine(Path.GetTempPath(), $"booth-tuned-{Guid.NewGuid():N}.wav");
            try
            {
                WavFile.Write(plain, audio.SampleRate is 44100 or 48000 ? audio : Resampler.To(audio, 48000), 16);
                convert(plain, file);
            }
            catch { if (File.Exists(file)) File.Delete(file); throw; }
            finally { File.Delete(plain); }
        }
        KeepTuning(name, take, settings);
        Log.Step("tuned_vocal", Path.GetFileName(file));
        return file;
    }
}
