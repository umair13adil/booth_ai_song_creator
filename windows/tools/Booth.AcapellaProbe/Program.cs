using System.Diagnostics;
using Booth.App;
using Booth.Core.Acapella;
using Booth.Core.Audio;

// Takes the vocal out of songs from the command line, to measure it or try it on another PC:
//   dotnet run -c Release --project windows/tools/Booth.AcapellaProbe -- <out folder> <song> [<song> ...]
if (args.Length < 2) { Console.WriteLine("usage: <out folder> <song> [<song> ...]"); return 1; }
var last = -1;
var model = await VoiceModel.GetAsync(new Now<(string Text, double Fraction)>(p => { if ((int)(p.Fraction * 10) is var t && t != last) { last = t; Console.WriteLine(p.Text); } }), default);
VoiceNet? net = null;
foreach (var path in args[1..])
{
    var tmp = Path.Combine(Path.GetTempPath(), "booth-probe");
    var song = VoiceExtractor.Prepare(WavFile.Read(AudioIO.ToWav(path, tmp)));
    VoiceExtractor.Check(song);
    var t = Stopwatch.StartNew();
    if (net is null)
    {
        net = VoiceNet.Open(model, VoiceExtractor.Trial(song), default);
        Console.WriteLine($"opened in {t.Elapsed.TotalSeconds:0.0} s, on the {(net.OnGpu ? "graphics card" : "processor")}");
        var why = Path.Combine(VoiceModel.Folder, "device.json");
        if (File.Exists(why)) Console.WriteLine(File.ReadAllText(why));
        t.Restart();
    }
    var voice = VoiceExtractor.Extract(song, net);
    Console.WriteLine($"{Path.GetFileName(path)}: {song.Seconds:0} s of song in {t.Elapsed.TotalSeconds:0} s");
    var name = Path.Combine(args[0], Path.GetFileNameWithoutExtension(path));
    WavFile.Write(name + ".vocal.wav", voice, 32);
    if (OperatingSystem.IsWindows())
    {
        WavFile.Write(name + ".16.wav", voice, 16);
        AudioIO.ToMp3(name + ".16.wav", name + ".vocal.mp3");
        Console.WriteLine($"mp3 saved, {new FileInfo(name + ".vocal.mp3").Length} bytes");
    }
}
Console.WriteLine($"most memory used: {Process.GetCurrentProcess().PeakWorkingSet64 / 1e9:0.0} GB");
net?.Dispose();
return 0;

sealed class Now<T>(Action<T> on) : IProgress<T> { public void Report(T v) => on(v); }
