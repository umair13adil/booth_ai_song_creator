using Booth.Core.Orchestra;
using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace Booth.App;

/// Realtime Orchestra's sound out through WASAPI (shared mode, low latency), at the device's own rate.
public sealed class OrchestraAudio : IDisposable
{
    WasapiOut? output;
    const int LatencyMs = 50;

    /// The output device's sample rate: the band is built at this rate.
    public static int DeviceRate()
    {
        if (!OperatingSystem.IsWindows()) return 48000;
        using var en = new MMDeviceEnumerator();
        return en.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia).AudioClient.MixFormat.SampleRate;
    }

    public void Start(OrchestraBand band)
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException("Realtime Orchestra needs Windows audio.");
        Stop();
        using var en = new MMDeviceEnumerator();
        var mix = en.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia).AudioClient.MixFormat;
        output = new WasapiOut(AudioClientShareMode.Shared, true, LatencyMs);
        output.Init(new BandProvider(band, mix.SampleRate, Math.Max(1, mix.Channels)));
        output.Play();
    }

    public void Stop()
    {
        output?.Stop();
        output?.Dispose();
        output = null;
    }

    public void Dispose() => Stop();

    /// The band's stereo, copied into however many channels the device has.
    sealed class BandProvider(OrchestraBand band, int rate, int channels) : ISampleProvider
    {
        float[] stereo = [];
        public WaveFormat WaveFormat { get; } = WaveFormat.CreateIeeeFloatWaveFormat(rate, channels);

        public int Read(float[] buffer, int offset, int count)
        {
            var frames = count / channels;
            if (stereo.Length < frames * 2) stereo = new float[frames * 2];
            band.Render(stereo, 0, frames);
            for (var i = 0; i < frames; i++)
                for (var c = 0; c < channels; c++)
                    buffer[offset + i * channels + c] = channels == 1 ? (stereo[2 * i] + stereo[2 * i + 1]) * 0.5f : stereo[2 * i + (c & 1)];
            return frames * channels;
        }
    }
}
