using System.Diagnostics;
using System.Text;
using System.Text.Json;
using Booth.Core.Agent;
using Booth.Core.Music;
using Booth.Core.Orchestra;

// Realtime Orchestra speed test (phase 0 of the plan).
//   models                                     list the local models Booth can find
//   speed [options]                            play a whole piece in real time against a local model, then report
//     --model <part of a name>                 which local model (default: the biggest Qwen3 found)
//     --endpoint <url> --served <name>         use a server that is already running (OpenAI-compatible, on this PC)
//     --no-model                               the band with reflexes only, for comparison
//     --style epic|tense|heroic|elegy or any style name (KDramaBallad, SufiEpic...)   default epic
//     --preset "<name>"                        a ready-made brief, such as "Gugak fusion" (overrides style, key, tempo, length)
//     --bars <n>  --bpm <n>  --phrase <bars>   default 32 bars, the style's tempo, 4-bar phrases
//     --out <folder>                           where report.txt, plan.json, orchestra.wav and orchestra.mid go
// Pass: fewer than 1 phrase in 10 covered by the reflex because it was late, and fewer than 1 in 10 unreadable.

var cmd = args.Length > 0 ? args[0] : "speed";
string? Opt(string name) { var i = Array.IndexOf(args, name); return i >= 0 && i + 1 < args.Length ? args[i + 1] : null; }
bool Flag(string name) => args.Contains(name);

switch (cmd)
{
    case "presets":
        foreach (var p in OrchestraPreset.All) Console.WriteLine($"{p.Name}: {p.Line} ({p.Style.Title()}, {p.Key.LongName}, {p.Bpm} BPM, {p.Bars} bars)");
        break;
    case "models":
        foreach (var m in await LocalAI.DetectAsync()) Console.WriteLine(m.Label);
        break;
    case "speed":
        await Speed();
        break;
    default:
        Console.WriteLine("usage: models | speed [--model name] [--endpoint url --served name] [--no-model] [--style epic|tense|heroic|elegy] [--bars n] [--bpm n] [--phrase n] [--out folder]");
        break;
}

async Task Speed()
{
    var style = (Opt("--style") ?? "epic").ToLowerInvariant() switch
    {
        "tense" => OrchestraStyle.TenseBuild, "heroic" => OrchestraStyle.HeroicRise, "elegy" => OrchestraStyle.Elegy,
        var s when Enum.TryParse<OrchestraStyle>(s, true, out var named) => named,
        _ => OrchestraStyle.EpicHybrid,
    };
    var brief = new OrchestraBrief
    {
        Style = style,
        Bpm = int.TryParse(Opt("--bpm"), out var bpm) ? bpm : style.Bpm(),
        Bars = int.TryParse(Opt("--bars"), out var bars) ? bars : 32,
        Key = new MusicalKey(2, style.Minor()),
        Idea = "a storm rolls in, then the hero stands",
    };
    if (Opt("--preset") is { } pn)
    {
        var preset = OrchestraPreset.All.FirstOrDefault(p => p.Name.Contains(pn, StringComparison.OrdinalIgnoreCase));
        if (preset is null) { Console.WriteLine("Presets: " + string.Join(", ", OrchestraPreset.All.Select(p => p.Name))); return; }
        brief = preset.Brief();
        if (int.TryParse(Opt("--bars"), out var pbars)) brief = brief with { Bars = pbars };
        style = brief.Style;
    }
    var phraseBars = int.TryParse(Opt("--phrase"), out var pb) ? pb : 4;
    var output = Opt("--out") ?? Path.Combine(Path.GetTempPath(), "booth-orchestra");
    Directory.CreateDirectory(output);
    var report = new StringBuilder();
    void Say(string line) { Console.WriteLine(line); report.AppendLine(line); }

    var machine = Machine.Current(LocalCatalog.ModelsDir);
    Say($"{machine.Summary}, {Environment.OSVersion}");
    Say($"Style {style.Title()}, {brief.Bpm} BPM, {brief.Bars} bars, {phraseBars}-bar phrases, bar = {brief.BarSeconds:0.00} s");

    using var runtime = new LocalRuntime();
    LocalOrchestraAgents? agents = null;
    if (!Flag("--no-model"))
    {
        string endpoint, model;
        if (Opt("--endpoint") is { } ep) { endpoint = ep; model = Opt("--served") ?? "booth-local"; Say($"Model: {model} at {endpoint}"); }
        else
        {
            var found = await LocalAI.DetectAsync();
            var want = Opt("--model");
            var m = want is null
                ? found.Where(x => x.Name.Contains("qwen3", StringComparison.OrdinalIgnoreCase)).OrderByDescending(x => x.SizeBytes).FirstOrDefault() ?? found.FirstOrDefault()
                : found.FirstOrDefault(x => x.Label.Contains(want, StringComparison.OrdinalIgnoreCase));
            if (m is null) { Console.WriteLine("No local model found. Download one in Booth (Settings › Ask Booth › On this computer), or pass --endpoint."); return; }
            Say($"Model: {m.Label}");
            var load = Stopwatch.StartNew();
            (endpoint, model) = await runtime.EnsureAsync(m, s => Console.WriteLine("  " + s), default, slots: LocalOrchestraAgents.Slots(brief.Band.Length));
            Say($"Loaded in {load.Elapsed.TotalSeconds:0.0} s, {LocalOrchestraAgents.Slots(brief.Band.Length)} slots");
        }
        agents = new LocalOrchestraAgents(endpoint, model);
    }
    else Say("No model: every part plays its reflex phrases.");

    // The Maestro plans.
    ScorePlan plan;
    if (agents is not null)
    {
        var a = await agents.PlanAsync(brief, default);
        plan = a.Value ?? RulePlanner.Plan(brief);
        Say($"Maestro plan: {(a.Value is null ? "unreadable (" + a.Error + "), used the rule plan" : "ok")} in {a.Seconds:0.0} s, {a.TokensOut} tokens");
    }
    else plan = RulePlanner.Plan(brief);
    Say("Plan: " + string.Join(" | ", plan.Sections.Select(s => $"{s.Name} {s.Bars} bars, energy {s.Energy}, chords {string.Join("", s.Chords.Take(8))}")));
    Say("Motif: " + string.Join(",", plan.Motif));
    File.WriteAllText(Path.Combine(output, "plan.json"), JsonSerializer.Serialize(plan.Sections.Select(s => new { s.Name, s.Bars, s.Energy, s.Chords }), new JsonSerializerOptions { WriteIndented = true }));

    var board = new ScoreBoard(plan, phraseBars);
    using var conductor = new Conductor(board, agents);
    var band = new OrchestraBand(board, 48000);

    // Rehearse during the count-in, as the app does.
    var count = OrchestraBand.CountInBars * brief.BarSeconds;
    var rehearse = Stopwatch.StartNew();
    await conductor.RehearseAsync(TimeSpan.FromSeconds(count));
    Say($"Rehearsal: first phrases in {rehearse.Elapsed.TotalSeconds:0.0} s (count-in is {count:0.0} s)");

    // Play in real time: render as the sound card would, and let the agents keep up.
    using var cts = new CancellationTokenSource();
    var run = conductor.RunAsync(() => band.NextPlanBar, cts.Token);
    var server = runtime.Server;
    long peakMemory = 0;
    var clock = Stopwatch.StartNew();
    var buf = new float[2 * 480];
    long frames = 0;
    var lastPrint = -1;
    while (!band.Finished)
    {
        band.Render(buf, 0, 480);
        frames += 480;
        var ahead = frames / 48000.0 - clock.Elapsed.TotalSeconds;
        if (ahead > 0.05) await Task.Delay(TimeSpan.FromSeconds(ahead - 0.02));
        if (band.Bar != lastPrint && band.Bar > 0)
        {
            lastPrint = band.Bar;
            if (server is not null) { server.Refresh(); peakMemory = Math.Max(peakMemory, server.WorkingSet64); }
            Console.Write($"\r  bar {band.Bar,3} of {plan.TotalBars}, energy {board.EnergyAt(band.PlanBar)}  ");
        }
    }
    cts.Cancel();
    try { await run; } catch (OperationCanceledException) { }
    Console.WriteLine();

    Say("");
    Say($"{"Agent",-14}{"calls",6}{"mean s",8}{"max s",8}{"tok/s",7}{"agent",7}{"repeat",7}{"reflex",7}{"late",6}{"fixed",7}");
    int calls = 0, late = 0, agentPhrases = 0, fallbacks = 0, repeats = 0;
    long tokens = 0;
    double busy = 0;
    foreach (var i in board.Band)
    {
        var s = conductor.Stats(i);
        calls += s.Calls; late += s.Late; agentPhrases += s.Written; fallbacks += s.Fallbacks; repeats += s.Repeats; tokens += s.TokensOut; busy += s.Seconds;
        Say($"{i.Title(),-14}{s.Calls,6}{s.MeanSeconds,8:0.00}{s.MaxSeconds,8:0.00}{(s.Seconds > 0 ? s.TokensOut / s.Seconds : 0),7:0}{s.Written,7}{s.Repeats,7}{s.Fallbacks,7}{s.Late,6}{s.Fixed,7}");
    }
    var played = clock.Elapsed.TotalSeconds;
    var phrases = agentPhrases + fallbacks + repeats;
    Say("");
    Say($"Played {played:0} s. {tokens} tokens written, {tokens / Math.Max(1, played):0.0} tokens/s across the band.");
    if (server is not null) Say($"llama-server peak memory: {peakMemory / 1e9:0.00} GB");
    var lateShare = phrases == 0 ? 0 : (double)late / phrases;
    var unreadable = Math.Max(0, fallbacks - late);
    Say($"Late (reflex covered): {late} of {phrases} phrases ({lateShare:P0}). Unreadable or missing: {unreadable}.");
    if (agents is not null)
        Say(lateShare < 0.1 && unreadable < Math.Max(1, phrases / 10) ? "PASS: the agents keep up at this tempo and phrase length." : "NOT YET: try longer phrases (--phrase 8), a smaller model, or the graphics card.");

    OrchestraExport.SaveWav(Path.Combine(output, "orchestra.wav"), band.Played, brief.Bpm, palette: brief.Palette);
    OrchestraExport.SaveMidi(Path.Combine(output, "orchestra.mid"), "Realtime Orchestra test", band.Played, brief);
    File.WriteAllText(Path.Combine(output, "report.txt"), report.ToString());
    Console.WriteLine($"Saved report.txt, plan.json, orchestra.wav and orchestra.mid in {output}");
}
