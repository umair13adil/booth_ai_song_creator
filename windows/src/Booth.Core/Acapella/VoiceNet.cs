using System.Diagnostics;
using System.Text.Json;
using Microsoft.ML.OnnxRuntime;

namespace Booth.Core.Acapella;

/// Hears one stretch of a song and says what of it is the voice. Spectra in, spectra out: [left re, left im, right re, right im],
/// each `Bins` rows of `Frames`.
public interface IVoiceNet : IDisposable
{
    void Run(float[] song, float[] voice, CancellationToken ct);
    bool OnGpu { get; }
    /// The graphics card failed halfway through a song: next time, don't use it.
    void GaveUp(string why);
}

/// The voice model, on the graphics card when that works and is faster, else on the processor.
public sealed class VoiceNet : IVoiceNet
{
    static readonly int[] Shape = [1, 4, SongSpectrum.Bins, SongSpectrum.Frames];
    readonly InferenceSession session;
    public bool OnGpu { get; }

    /// ONNX Runtime reports how it is used to Microsoft unless it is told not to. Booth reports nothing about anyone.
    static VoiceNet() => OrtEnv.Instance().DisableTelemetryEvents();

    VoiceNet(string model, bool gpu)
    {
        OnGpu = gpu;
        using var o = new SessionOptions { LogSeverityLevel = OrtLoggingLevel.ORT_LOGGING_LEVEL_ERROR };
        if (gpu)
        {
            o.EnableMemoryPattern = false;   // DirectML can't use it
            o.ExecutionMode = ExecutionMode.ORT_SEQUENTIAL;
            // Laptops often have two graphics chips: ask for the fast one.
            o.AppendExecutionProvider("DML", new Dictionary<string, string> { ["performance_preference"] = "high_performance", ["device_filter"] = "gpu" });
        }
        else
        {
            // Gives memory back between steps instead of holding on to all of it: 3.4 GB at most instead of 5.5, and hardly slower.
            o.EnableCpuMemArena = false;
        }
        session = new InferenceSession(model, o);
    }

    public void Run(float[] song, float[] voice, CancellationToken ct)
    {
        using var run = new RunOptions();
        using var stop = ct.Register(() => run.Terminate = true);
        try
        {
            using var input = OrtValue.CreateTensorValueFromMemory(song, [.. Shape.Select(s => (long)s)]);
            using var output = OrtValue.CreateTensorValueFromMemory(voice, [.. Shape.Select(s => (long)s)]);
            session.Run(run, ["mix_spec"], [input], ["stems_spec"], [output]);
        }
        catch (OnnxRuntimeException) when (ct.IsCancellationRequested) { }
        ct.ThrowIfCancellationRequested();
    }

    public void Dispose() => session.Dispose();

    // ---------- which one to use ----------

    sealed record Choice(bool Gpu, string Why, string Runtime);
    static string ChoiceFile => Path.Combine(VoiceModel.Folder, "device.json");
    static string Runtime => $"{OrtEnv.Instance().GetVersionString()}";

    /// Opens the model. The first time on a PC, both the graphics card and the processor do the same stretch of the song:
    /// the card is used only if it gives the same answer sooner. What was found is kept.
    public static VoiceNet Open(string model, float[] trial, CancellationToken ct)
    {
        if (!OperatingSystem.IsWindows()) return new VoiceNet(model, false);
        if (Known() is { } known)
        {
            if (!known.Gpu) return new VoiceNet(model, false);
            try { return new VoiceNet(model, true); }
            catch (Exception e) when (e is OnnxRuntimeException or DllNotFoundException or EntryPointNotFoundException) { Forget(); }
        }
        VoiceNet? card = null;
        float[] fromCard = new float[trial.Length], fromCpu = new float[trial.Length];
        TimeSpan cardTime = default;
        string? wrong = null;
        var opened = false;
        try
        {
            card = new VoiceNet(model, true);
            opened = true;
            card.Run(trial, fromCard, ct);   // the first run also sets the card up, so it isn't timed
            cardTime = Time(() => card.Run(trial, fromCard, ct));
        }
        catch (OperationCanceledException) { card?.Dispose(); throw; }
        catch (Exception e) when (e is OnnxRuntimeException or DllNotFoundException or EntryPointNotFoundException) { wrong = e.Message; }
        if (wrong is not null) { card?.Dispose(); card = null; }
        VoiceNet? cpu = null;
        try
        {
            cpu = new VoiceNet(model, false);
            if (card is not null)
            {
                var cpuTime = Time(() => cpu.Run(trial, fromCpu, ct));
                if (!Same(fromCard, fromCpu)) wrong = "a different answer than the processor";
                else if (cardTime >= cpuTime) wrong = $"slower: {cardTime.TotalSeconds:0.0} s against {cpuTime.TotalSeconds:0.0} s";
                else
                {
                    Keep(true, $"{cardTime.TotalSeconds:0.0} s against {cpuTime.TotalSeconds:0.0} s on the processor");
                    cpu.Dispose();
                    return card;
                }
            }
            // Without a card that opens there is nothing to remember: a new one, or a mended driver, is found next time.
            if (opened) Keep(false, wrong!);
            card?.Dispose();
            return cpu;
        }
        catch { card?.Dispose(); cpu?.Dispose(); throw; }
    }

    static TimeSpan Time(Action a) { var t = Stopwatch.StartNew(); a(); return t.Elapsed; }

    /// The card's answer is right when what differs is at least 30 dB below the voice.
    public static bool Same(float[] a, float[] b)
    {
        double off = 0, all = 0;
        for (var i = 0; i < a.Length; i++) { var d = (double)a[i] - b[i]; off += d * d; all += (double)b[i] * b[i]; }
        return double.IsFinite(off) && off <= all * 1e-3 + 1e-6 * a.Length;
    }

    static Choice? Known()
    {
        try { return File.Exists(ChoiceFile) && JsonSerializer.Deserialize<Choice>(File.ReadAllText(ChoiceFile)) is { } c && c.Runtime == Runtime ? c : null; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { return null; }
    }

    static void Keep(bool gpu, string why)
    {
        try { Directory.CreateDirectory(VoiceModel.Folder); File.WriteAllText(ChoiceFile, JsonSerializer.Serialize(new Choice(gpu, why, Runtime))); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }   // it is tried again next time
    }

    /// The processor from now on, until Booth comes with a newer runtime.
    public void GaveUp(string why) => Keep(false, why);
    static void Forget() { try { File.Delete(ChoiceFile); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } }
}
