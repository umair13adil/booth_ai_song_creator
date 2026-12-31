using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using NAudio.CoreAudioApi;

namespace Booth.App;

/// Opens a mic or headphones through Windows' shared sound engine in the shortest lumps the driver allows (IAudioClient3, from
/// Windows 10), which NAudio doesn't cover. Everything after opening goes through NAudio.
static class LowLatency
{
    public sealed record Stream(AudioClient Client, int Rate, int Channels, int Period, bool Raw) : IDisposable
    {
        public void Dispose() => Client.Dispose();
    }

    /// About the shortest lump a program in C# can answer in time, every time.
    const double Shortest = 0.0026;

    public static Stream Open(string deviceId, EventWaitHandle ready)
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
        COMException? why = null;
        // Without the driver's own effects first: they take time, and a mic's noise filter and automatic level fight with singing.
        foreach (var (raw, quick) in new[] { (true, true), (false, true), (false, false) })
        {
            try { return Open(deviceId, ready, raw, quick); }
            catch (COMException e) when ((uint)e.HResult is not (0x80070005 or 0x88890004)) { why = e; }   // not allowed, or gone: trying again won't help
            catch (InvalidCastException) { }   // a Windows without IAudioClient3
        }
        throw why ?? new COMException("Windows couldn't open the sound device.");
    }

    [SupportedOSPlatform("windows")]
    static Stream Open(string deviceId, EventWaitHandle ready, bool raw, bool quick)
    {
        var devices = (IDevices)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E"), true)!)!;
        Check(devices.GetDevice(deviceId, out var device));
        var iid = quick ? typeof(IClient3).GUID : new Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2");
        Check(device.Activate(ref iid, 23, IntPtr.Zero, out var made));
        var client = new AudioClient((NAudio.CoreAudioApi.Interfaces.IAudioClient)made);
        var mix = IntPtr.Zero;
        try
        {
            var format = client.MixFormat;
            if (format.BitsPerSample != 32) throw new COMException("Windows mixes this device in a format Booth doesn't know.");
            int period;
            if (quick)
            {
                var c = (IClient3)made;
                if (raw)
                {
                    var p = new Properties { Size = Marshal.SizeOf<Properties>(), Options = 1 };
                    Check(c.SetClientProperties(ref p));
                }
                Check(c.GetMixFormat(out mix));
                Check(c.GetSharedModeEnginePeriod(mix, out _, out var step, out var least, out var most));
                step = Math.Max(1, step);
                period = (int)Math.Clamp((uint)Math.Ceiling(format.SampleRate * Shortest / step) * step, least, most);
                Check(c.InitializeSharedAudioStream(0x00040000, (uint)period, mix, IntPtr.Zero));   // tells `ready` when there's work
            }
            else
            {
                client.Initialize(AudioClientShareMode.Shared, AudioClientStreamFlags.EventCallback, 0, 0, format, Guid.Empty);
                period = (int)Math.Round(client.DefaultDevicePeriod / 1e7 * format.SampleRate);
            }
            client.SetEventHandle(ready.SafeWaitHandle.DangerousGetHandle());
            return new Stream(client, format.SampleRate, format.Channels, period, raw);
        }
        catch { client.Dispose(); throw; }
        finally { if (mix != IntPtr.Zero) Marshal.FreeCoTaskMem(mix); }
    }

    static void Check(int hr) { if (hr < 0) Marshal.ThrowExceptionForHR(hr); }

    [StructLayout(LayoutKind.Sequential)]
    struct Properties { public int Size, Offload, Category, Options; }

    // The methods must stay in Windows' own order: they are found by their place.

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevices
    {
        [PreserveSig] int EnumAudioEndpoints(int flow, int states, out IntPtr devices);
        [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IDevice device);
        [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevice
    {
        [PreserveSig] int Activate(ref Guid iid, int context, IntPtr parameters, [MarshalAs(UnmanagedType.IUnknown)] out object made);
    }

    [ComImport, Guid("7ED4EE07-8E67-4CD4-8C1A-2B7A5987AD42"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IClient3
    {
        // IAudioClient
        [PreserveSig] int Initialize(int mode, int flags, long duration, long period, IntPtr format, IntPtr session);
        [PreserveSig] int GetBufferSize(out uint frames);
        [PreserveSig] int GetStreamLatency(out long latency);
        [PreserveSig] int GetCurrentPadding(out uint frames);
        [PreserveSig] int IsFormatSupported(int mode, IntPtr format, IntPtr closest);
        [PreserveSig] int GetMixFormat(out IntPtr format);
        [PreserveSig] int GetDevicePeriod(out long usual, out long least);
        [PreserveSig] int Start();
        [PreserveSig] int Stop();
        [PreserveSig] int Reset();
        [PreserveSig] int SetEventHandle(IntPtr handle);
        [PreserveSig] int GetService(ref Guid iid, out IntPtr service);
        // IAudioClient2
        [PreserveSig] int IsOffloadCapable(int category, out int capable);
        [PreserveSig] int SetClientProperties(ref Properties properties);
        [PreserveSig] int GetBufferSizeLimits(IntPtr format, int events, out long least, out long most);
        // IAudioClient3
        [PreserveSig] int GetSharedModeEnginePeriod(IntPtr format, out uint usual, out uint step, out uint least, out uint most);
        [PreserveSig] int GetCurrentSharedModeEnginePeriod(out IntPtr format, out uint period);
        [PreserveSig] int InitializeSharedAudioStream(int flags, uint period, IntPtr format, IntPtr session);
    }
}
