namespace Booth.Core.Live;

/// The voice changer: sings the picked sound, and slides over to another one while the singer goes on.
public sealed class LiveChanger(LiveSettings settings, int rate)
{
    LiveVoice now = new(settings, rate);
    LiveVoice? coming;
    LiveVoice? asked;
    int done;
    readonly float[] left = new float[256], right = new float[256];
    /// The new sound listens for a moment before it is heard, so it starts on the right note.
    readonly int warm = (int)(rate * 0.045), fade = (int)(rate * 0.03);

    /// Can be set from any thread; the last one wins.
    public LiveSettings Settings { get => settings; set { settings = value; Interlocked.Exchange(ref asked, new LiveVoice(value, rate)); } }
    public double Delay => now.Delay;
    public double Sung => now.Sung;
    public double Heard => now.Heard;

    public void Process(ReadOnlySpan<float> mic, Span<float> l, Span<float> r)
    {
        for (var from = 0; from < mic.Length; from += left.Length)
        {
            var n = Math.Min(left.Length, mic.Length - from);
            Part(mic.Slice(from, n), l.Slice(from, n), r.Slice(from, n));
        }
    }

    void Part(ReadOnlySpan<float> mic, Span<float> l, Span<float> r)
    {
        now.Process(mic, l, r);
        if (coming is null && Interlocked.Exchange(ref asked, null) is { } a) (coming, done) = (a, 0);
        if (coming is null) return;
        var x = left.AsSpan(0, mic.Length);
        var y = right.AsSpan(0, mic.Length);
        coming.Process(mic, x, y);
        for (var i = 0; i < mic.Length; i++, done++)
        {
            var g = Math.Clamp((done - warm) / (float)fade, 0, 1);
            l[i] += (x[i] - l[i]) * g;
            r[i] += (y[i] - r[i]) * g;
        }
        if (done >= warm + fade) (now, coming) = (coming, null);
    }
}
