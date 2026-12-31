using Booth.App;
using Booth.Core.Live;

// How long "Live on the mic" holds a voice up on this PC. Opens the mic and the headphones, sends silence out, and keeps nothing.
//   dotnet run -c Release --project tools/Booth.LiveProbe -- [seconds] ["mic name"]
var seconds = args.Length > 0 && double.TryParse(args[0], out var s) ? s : 10;
var mic = args.Length > 1 ? args[1] : AudioIO.MicName;

if (!OperatingSystem.IsWindows()) { Console.WriteLine("This needs Windows audio."); return 2; }
string? failed = null;
using var live = new LiveMonitor(new LiveSettings(LiveSound.Find("Glossy pop"))) { Volume = 0 };
live.Failed += why => failed = why;
try { live.Start(mic); }
catch (InvalidOperationException e) { Console.WriteLine($"{e.Message}\n{e.InnerException}"); return 1; }
Console.WriteLine($"mic: {mic}\nheadphones: {live.PhonesName}{(live.Wireless ? " (wireless)" : "")}");
for (var t = 1; t <= seconds && failed is null; t++)
{
    Thread.Sleep(1000);
    Console.WriteLine(live.Delay is not { } d ? $"{t,3} s  not measured yet"
        : $"{t,3} s  {d.Total:0.0} ms in all: voice {d.Voice:0.0}, waiting {d.Queue:0.0}, mic lumps {d.MicLump:0.0}, headphone lumps {d.PhoneLump:0.0}; raw {d.Raw}; gaps {d.Gaps}; mic peak {live.TakePeak():0.0000}");
}
live.Stop();
if (failed is not null) Console.WriteLine(failed);
return failed is null && live.Delay is not null ? 0 : 1;
