using System.Diagnostics;
using System.Runtime;
using System.Runtime.InteropServices;
using Booth.Core.Live;
using Booth.Core.Model;
using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace Booth.App;

/// The microphone through the voice changer into the headphones, with as little delay as Windows allows. One thread does it all.
/// A take is written beside it, both as it was heard and as it was sung.
public sealed class LiveMonitor : IDisposable
{
    readonly ManualResetEvent stop = new(false);
    Thread? thread;
    volatile LiveChanger? changer;
    volatile Take? take;
    volatile int rateNow;
    LiveSettings settings;

    public LiveMonitor(LiveSettings settings) => this.settings = settings;

    public bool Running => thread is not null;
    public LiveSettings Settings
    {
        get => settings;
        set { settings = value; if (changer is { } c) c.Settings = value; }
    }

    /// 0 to 1. What is recorded doesn't change with it.
    public float Volume { get; set; } = 0.7f;

    // What the screen shows, filled in by the sound thread.
    float loudest;
    /// The loudest the mic has been since this was last asked.
    public float TakePeak() => Interlocked.Exchange(ref loudest, 0);
    public double Sung => changer?.Sung ?? double.NaN;
    public double Heard => changer?.Heard ?? double.NaN;

    /// Everything a singer waits for, in milliseconds.
    public sealed record Delays(double Total, double Voice, double Queue, double MicLump, double PhoneLump, bool Raw, int Gaps);
    /// From the voice reaching the mic to it leaving for the headphones, by Windows' own clocks. Null until it's been measured.
    /// What happens inside a wireless headset isn't in it: Windows doesn't know.
    public Delays? Delay { get; private set; }

    public string PhonesName { get; private set; } = "";
    /// Bluetooth adds a tenth of a second or more, whatever a program does.
    public bool Wireless { get; private set; }
    /// The sound stopped by itself, such as when something was unplugged. Comes on the sound thread.
    public event Action<string>? Failed;

    public void Start(string mic)
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException("Singing live needs Windows audio.");
        Stop();
        stop.Reset();
        Delay = null;
        var opened = new TaskCompletionSource();
        var t = thread = new Thread(() => Run(mic, opened)) { IsBackground = true, Priority = ThreadPriority.Highest, Name = "Booth live voice" };
        t.Start();
        try { opened.Task.GetAwaiter().GetResult(); }
        catch { thread = null; throw; }
    }

    public void Stop()
    {
        if (thread is not { } t) return;
        stop.Set();
        if (t != Thread.CurrentThread) t.Join(2000);
        thread = null;
        changer = null;
        StopRecording();
    }

    public void Dispose() { Stop(); stop.Dispose(); }

    // ---------- the sound thread ----------

    void Run(string mic, TaskCompletionSource opened)
    {
        var before = GCSettings.LatencyMode;
        var pro = IntPtr.Zero;
        try
        {
            var index = 0;
            pro = AvSetMmThreadCharacteristics("Pro Audio", ref index);
            GCSettings.LatencyMode = GCLatencyMode.SustainedLowLatency;
            using var devices = new MMDeviceEnumerator();
            using var inReady = new AutoResetEvent(false);
            using var outReady = new AutoResetEvent(false);
            using var input = LowLatency.Open(MicId(devices, mic), inReady);
            using var output = LowLatency.Open(Phones(devices), outReady);
            Loop(input, output, inReady, outReady, opened);
        }
        catch (Exception e)
        {
            var said = Say(e);
            if (!opened.TrySetException(new InvalidOperationException(said, e))) Failed?.Invoke(said);
        }
        finally
        {
            GCSettings.LatencyMode = before;
            if (pro != IntPtr.Zero) AvRevertMmThreadCharacteristics(pro);
        }
    }

    static string Say(Exception e) => (uint)e.HResult switch
    {
        0x80070005 => "Windows won't let Booth use the microphone. Check Windows Settings › Privacy › Microphone.",
        0x88890004 => "The mic or the headphones were unplugged or changed. Press Start to go on.",
        0x8889000A => "Another program has the mic or the headphones for itself. Close it, then press Start.",
        0x80070490 => "Booth can't find a microphone and headphones. Plug them in, then press Start.",
        _ => e is COMException ? $"Windows couldn't open the mic or the headphones (0x{e.HResult:X8}). Try another mic, or unplug it and plug it in again." : e.Message,
    };

    static string MicId(MMDeviceEnumerator devices, string mic)
    {
        var all = devices.EnumerateAudioEndPoints(DataFlow.Capture, DeviceState.Active).ToList();
        var names = all.Select(d => { try { return d.FriendlyName; } catch (COMException) { return ""; } }).ToList();
        var at = Mics.Endpoint(names, mic);
        var id = at >= 0 ? all[at].ID : devices.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Multimedia).ID;
        foreach (var d in all) d.Dispose();
        return id;
    }

    static readonly PropertyKey Bus = new(new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0"), 24);

    string Phones(MMDeviceEnumerator devices)
    {
        using var d = devices.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
        PhonesName = d.FriendlyName;
        Wireless = d.Properties.Contains(Bus) && d.Properties[Bus].Value is string bus && bus.StartsWith("BTH", StringComparison.OrdinalIgnoreCase);
        return d.ID;
    }

    static double Now => (double)Stopwatch.GetTimestamp() / Stopwatch.Frequency;

    unsafe void Loop(LowLatency.Stream input, LowLatency.Stream output, AutoResetEvent inReady, AutoResetEvent outReady, TaskCompletionSource opened)
    {
        int rate = output.Rate, room = output.Client.BufferSize, period = output.Period;
        rateNow = rate;
        var voice = changer = new LiveChanger(settings, rate);
        if (!ReferenceEquals(voice.Settings, settings)) voice.Settings = settings;   // moved while this was opening
        var queue = new LiveQueue(input.Rate, rate);
        var capture = input.Client.AudioCaptureClient;
        var render = output.Client.AudioRenderClient;
        var clock = output.Client.AudioClockClient;
        var ticks = (double)clock.Frequency;
        float[] heard = new float[Math.Max(input.Client.BufferSize, 4096)], mono = new float[room], left = new float[room], right = new float[room];
        var peaks = new double[input.Channels];
        var channel = 0;
        double heardUntil = 0, total = 0;
        long written = 0;
        int gaps = 0, showing = 0;
        // A little more than one lump waits for the headphones, so being woken late isn't heard.
        var spare = Math.Max((int)(rate * 0.0013), period / 5);

        var first = Math.Min(room, period + spare);
        render.GetBuffer(first);
        render.ReleaseBuffer(first, AudioClientBufferFlags.Silent);
        written = first;
        input.Client.Start();
        output.Client.Start();
        opened.SetResult();
        WaitHandle[] any = [stop, outReady, inReady];
        while (true)
        {
            var woke = WaitHandle.WaitAny(any, 2000);
            if (woke == 0) break;
            if (woke == WaitHandle.WaitTimeout) throw new COMException("", unchecked((int)0x88890004));

            // Everything the mic has.
            while (capture.GetNextPacketSize() > 0)
            {
                var from = capture.GetBuffer(out var frames, out var flags, out _, out var at);
                if (frames > heard.Length) heard = new float[frames];
                if ((flags & AudioClientBufferFlags.Silent) != 0) Array.Clear(heard, 0, frames);
                else channel = Loudest(new ReadOnlySpan<float>((void*)from, frames * input.Channels), heard, peaks, channel);
                capture.ReleaseBuffer(frames);
                queue.Write(heard.AsSpan(0, frames), Now);
                heardUntil = at / 1e7 + (double)frames / input.Rate;
            }
            if (woke != 1) continue;

            var waiting = output.Client.CurrentPadding;
            if (waiting == 0 && written > rate / 2)
            {
                // Booth was too late: keep a little more ready from now on.
                gaps++;
                spare = Math.Min(spare + period / 2, room - period);
            }
            var n = Math.Min(room, period + spare) - waiting;
            if (n <= 0) continue;
            queue.Read(mono.AsSpan(0, n), Now);
            voice.Process(mono.AsSpan(0, n), left.AsSpan(0, n), right.AsSpan(0, n));
            take?.Add(mono.AsSpan(0, n), left.AsSpan(0, n), right.AsSpan(0, n));
            var peak = 0f;
            for (var i = 0; i < n; i++) peak = Math.Max(peak, Math.Abs(mono[i]));
            if (peak > loudest) loudest = peak;
            Send(render, output.Channels, left, right, n, Volume);
            written += n;

            // When the last sample just sent will be played, against when it was sung.
            if (heardUntil > 0 && clock.GetPosition(out var played, out var when) && played > 0)
            {
                var ms = 1000 * (when / 1e7 + (double)written / rate - played / ticks - (heardUntil - queue.Waiting) + voice.Delay);
                if (ms is > 0 and < 1000) total = total == 0 ? ms : total + 0.05 * (ms - total);
            }
            if ((showing += n) < rate / 5) continue;
            showing = 0;
            if (total > 0) Delay = new(total, voice.Delay * 1000, queue.Waiting * 1000, 1000.0 * input.Period / input.Rate, 1000.0 * period / rate, input.Raw && output.Raw, gaps + queue.Dry);
        }
        input.Client.Stop();
        output.Client.Stop();
    }

    /// One mic out of an input that may have several channels: an audio interface has the voice on one of them.
    static int Loudest(ReadOnlySpan<float> all, float[] mono, double[] peaks, int channel)
    {
        var n = peaks.Length;
        for (var i = 0; i < all.Length; i++)
        {
            var c = i % n;
            peaks[c] = Math.Max(peaks[c] * 0.99999, Math.Abs(all[i]));
        }
        for (var c = 0; c < n; c++) if (peaks[c] > 4 * peaks[channel] && peaks[c] > 0.003) channel = c;
        for (int i = channel, k = 0; i < all.Length; i += n, k++) mono[k] = all[i];
        return channel;
    }

    static unsafe void Send(AudioRenderClient render, int channels, float[] left, float[] right, int n, float volume)
    {
        var to = new Span<float>((void*)render.GetBuffer(n), n * channels);
        to.Clear();
        for (var i = 0; i < n; i++)
        {
            if (channels == 1) { to[i] = (left[i] + right[i]) * 0.5f * volume; continue; }
            to[i * channels] = left[i] * volume;
            to[i * channels + 1] = right[i] * volume;
        }
        render.ReleaseBuffer(n, AudioClientBufferFlags.None);
    }

    // ---------- takes ----------

    public bool Recording => take is not null;
    public double RecordedSeconds => take?.Seconds ?? 0;

    public void StartRecording(string changed, string plain)
    {
        if (Running && take is null) take = new Take(changed, plain, rateNow);
    }

    public void StopRecording()
    {
        var t = take;
        take = null;
        t?.Finish();
    }

    /// The sound thread only leaves samples here; another one writes them to the disk, which can take its time.
    sealed class Take
    {
        const int Size = 1 << 19;   // about ten seconds
        readonly float[] plain = new float[Size], left = new float[Size], right = new float[Size];
        readonly int rate;
        long added, saved;
        volatile bool ending;
        readonly Task writing;

        public Take(string changedFile, string plainFile, int rate)
        {
            this.rate = rate;
            var one = new WaveFileWriter(plainFile, new WaveFormat(rate, 24, 1));
            WaveFileWriter two;
            try { two = new WaveFileWriter(changedFile, new WaveFormat(rate, 24, 2)); }
            catch { one.Dispose(); throw; }
            writing = Task.Run(async () =>
            {
                using (one)
                using (two)
                    while (true)
                    {
                        var last = ending;
                        for (var to = Interlocked.Read(ref added); saved < to; saved++)
                        {
                            var i = saved & (Size - 1);
                            one.WriteSample(plain[i]);
                            two.WriteSample(left[i]);
                            two.WriteSample(right[i]);
                        }
                        if (last) return;
                        await Task.Delay(100);
                    }
            });
        }

        public double Seconds => (double)Interlocked.Read(ref added) / rate;

        public void Add(ReadOnlySpan<float> x, ReadOnlySpan<float> l, ReadOnlySpan<float> r)
        {
            var at = added;
            for (var k = 0; k < x.Length; k++, at++)
            {
                var i = at & (Size - 1);
                (plain[i], left[i], right[i]) = (x[k], l[k], r[k]);
            }
            Interlocked.Exchange(ref added, at);
        }

        public void Finish()
        {
            Thread.Sleep(15);   // the sound thread may be in the middle of Add
            ending = true;
            writing.GetAwaiter().GetResult();
        }
    }

    [DllImport("avrt.dll", CharSet = CharSet.Unicode, EntryPoint = "AvSetMmThreadCharacteristicsW")]
    static extern IntPtr AvSetMmThreadCharacteristics(string task, ref int index);
    [DllImport("avrt.dll")]
    static extern bool AvRevertMmThreadCharacteristics(IntPtr handle);
}
