using System.Diagnostics;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Booth.Core.Agent;

namespace Booth.Core.Orchestra;

/// One answer from an agent, with what it cost.
public sealed record AgentAnswer<T>(T? Value, double Seconds, int TokensOut, string? Error);

/// Writes an instrument's next phrase.
public interface IPhraseWriter
{
    Task<AgentAnswer<Phrase>> WriteAsync(Instrument instrument, OrchestraPalette palette, string board, int bars, CancellationToken ct);
}

/// Turns the person's brief into the Maestro's plan.
public interface IPlanWriter
{
    Task<AgentAnswer<ScorePlan>> PlanAsync(OrchestraBrief brief, CancellationToken ct);
}

/// The agents' prompts and answer shapes. One small model on this computer plays every part: each agent is a
/// different system prompt on the same model, and each keeps its own slot in llama-server so its fixed
/// instructions stay cached and only the board is read each time.
public static class OrchestraPrompts
{
    public static string System(Instrument i, OrchestraPalette? palette = null)
    {
        var p = palette ?? OrchestraPalette.Hybrid;
        return $"""
        You are the {p.Title(i)} player in a small AI film-score orchestra. Your job: {p.Job(i)}.
        Each turn you write only your next phrase, as JSON. A synth plays it; you never make sound.
        Rhythm: 16 steps per bar, bars joined with no spaces. 'x' = a note, 'X' = an accented note, '-' = hold the note before, '.' = rest.
        Degrees: one number per 'x' or 'X', counted from the chord's root: 1 root, 3 third, 5 fifth, 8 root an octave up, 2 4 6 7 passing notes.
        {(i.IsDrums() ? $"For percussion the degrees are drums: 1 the low {p.Title(i).ToLowerInvariant()} stroke, 2 the high stroke, 3 a fill stroke, 4 an ensemble hit, 5 a cymbal swell." : "")}
        Octave: 1 to 5 (4 is middle C). Dynamic: 0.1 soft to 1.0 full.
        Play as part of a band: listen to what the others just played. Leave room when others are busy, fill in when the band is thin.
        Match the energy: low energy means few, long notes; high energy means driving repeated notes.
        Repeating a strong figure is good in this style. Change it a little each phrase.
        Signals (optional): offer_motif names the instrument you hand the motif to; answer_me names who may answer in your gaps; push_energy is -1, 0 or 1.
        Instruments (use these names in signals): {string.Join(", ", InstrumentInfo.All.Select(x => x.Id()))}.
        """;
    }

    public static JsonObject PhraseSchema(int bars)
    {
        var steps = bars * 16;
        var names = new JsonArray(InstrumentInfo.All.Select(i => (JsonNode)i.Id()).Append("none").ToArray());
        return new JsonObject
        {
            ["type"] = "object",
            ["additionalProperties"] = false,
            ["properties"] = new JsonObject
            {
                ["rhythm"] = new JsonObject { ["type"] = "string", ["pattern"] = $"^[xX.\\-]{{{steps}}}$" },
                ["degrees"] = new JsonObject { ["type"] = "array", ["maxItems"] = steps, ["items"] = new JsonObject { ["type"] = "integer", ["minimum"] = 1, ["maximum"] = 15 } },
                ["octave"] = new JsonObject { ["type"] = "integer", ["minimum"] = 1, ["maximum"] = 5 },
                ["dynamic"] = new JsonObject { ["type"] = "number", ["minimum"] = 0.1, ["maximum"] = 1 },
                ["offer_motif"] = new JsonObject { ["type"] = "string", ["enum"] = names.DeepClone() },
                ["answer_me"] = new JsonObject { ["type"] = "string", ["enum"] = names.DeepClone() },
                ["push_energy"] = new JsonObject { ["type"] = "integer", ["minimum"] = -1, ["maximum"] = 1 },
            },
            ["required"] = new JsonArray("rhythm", "degrees", "octave", "dynamic", "offer_motif", "answer_me", "push_energy"),
        };
    }

    public static Phrase? ParsePhrase(string json, int bars)
    {
        try
        {
            var j = JsonNode.Parse(Trim(json));
            if (j is not JsonObject o) return null;
            string? Name(string k) => o[k]?.GetValue<string>() is { } v && v != "none" ? v : null;
            return new Phrase
            {
                Bars = bars,
                Rhythm = o["rhythm"]?.GetValue<string>() ?? "",
                Degrees = (o["degrees"] as JsonArray ?? []).Select(n => n is null ? 1 : (int)Math.Round(n.GetValue<double>())).ToArray(),
                Octave = o["octave"] is { } oct ? (int)Math.Round(oct.GetValue<double>()) : 0,
                Dynamic = o["dynamic"]?.GetValue<double>() ?? 0.7,
                Signals = new PhraseSignals
                {
                    OfferMotif = Name("offer_motif"),
                    AnswerMe = Name("answer_me"),
                    PushEnergy = o["push_energy"] is { } pe ? Math.Sign((int)Math.Round(pe.GetValue<double>())) : 0,
                },
            };
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or FormatException) { return null; }
    }

    public const string MaestroSystem = """
        You are the Maestro of an AI film-score orchestra: strings, cellos and basses, horns, low brass, woodwinds, timpani, percussion, harp, choir, a hybrid synth and a piano (or the style's own lead).
        The person gives you a brief. Plan the piece as JSON: its sections, in order.
        Each section: a short name, its length in bars (a multiple of 4), its energy 0 to 10, its chords (one scale degree 1 to 7 per bar of the key's own chords), and which instruments lead and which rest. Players you don't name follow the style's usual parts for that energy.
        Leave most players resting when it is quiet; bring the whole orchestra in only at the peak.
        Shape the energy like a film cue: start low, build in steps, one clear peak, then release.
        Slow harmony suits this style: the same chord for one or two bars. Minor keys like i VI III VII; major keys like I V vi IV.
        The motif: 3 to 6 scale degrees of the key (1 is the tonic), simple and singable.
        """;

    public static JsonObject PlanSchema()
    {
        var instruments = new JsonArray(InstrumentInfo.All.Select(i => (JsonNode)i.Id()).ToArray());
        JsonObject List() => new() { ["type"] = "array", ["items"] = new JsonObject { ["type"] = "string", ["enum"] = instruments.DeepClone() } };
        return new JsonObject
        {
            ["type"] = "object",
            ["additionalProperties"] = false,
            ["properties"] = new JsonObject
            {
                ["sections"] = new JsonObject
                {
                    ["type"] = "array", ["minItems"] = 3, ["maxItems"] = 8,
                    ["items"] = new JsonObject
                    {
                        ["type"] = "object",
                        ["additionalProperties"] = false,
                        ["properties"] = new JsonObject
                        {
                            ["name"] = new JsonObject { ["type"] = "string", ["maxLength"] = 24 },
                            ["bars"] = new JsonObject { ["type"] = "integer", ["minimum"] = 4, ["maximum"] = 64 },
                            ["energy"] = new JsonObject { ["type"] = "integer", ["minimum"] = 0, ["maximum"] = 10 },
                            ["chords"] = new JsonObject { ["type"] = "array", ["minItems"] = 1, ["maxItems"] = 16, ["items"] = new JsonObject { ["type"] = "integer", ["minimum"] = 1, ["maximum"] = 7 } },
                            ["lead"] = List(),
                            ["rest"] = List(),
                        },
                        ["required"] = new JsonArray("name", "bars", "energy", "chords", "lead", "rest"),
                    },
                },
                ["motif"] = new JsonObject { ["type"] = "array", ["minItems"] = 3, ["maxItems"] = 6, ["items"] = new JsonObject { ["type"] = "integer", ["minimum"] = 1, ["maximum"] = 8 } },
            },
            ["required"] = new JsonArray("sections", "motif"),
        };
    }

    public static string PlanPrompt(OrchestraBrief b) => $"""
        Style: {b.Style.Title()} ({b.Style.Sound()}).
        Key: {b.Key.LongName}. Tempo: {b.Bpm} BPM. Length: about {b.Bars} bars.
        Band: {string.Join(", ", b.Band.Select(i => $"{i.Id()} (the {b.Palette.Title(i).ToLowerInvariant()})"))}.
        {(b.Idea.Length > 0 ? "What it is for: " + b.Idea : "")}
        {(b.Motif.Length > 0 ? "Use this motif: " + string.Join(",", b.Motif) : "")}
        """;

    /// Reads the Maestro's JSON into a plan, holding it to the brief: whole phrases, the right length, the person's motif.
    public static ScorePlan? ParsePlan(string json, OrchestraBrief brief)
    {
        try
        {
            if (JsonNode.Parse(Trim(json)) is not JsonObject o || o["sections"] is not JsonArray arr || arr.Count == 0) return null;
            var sections = new List<PlanSection>();
            foreach (var s in arr.OfType<JsonObject>())
            {
                var bars = Math.Clamp((int)Math.Round((s["bars"]?.GetValue<double>() ?? 8) / 4.0) * 4, 4, 64);
                var chords = (s["chords"] as JsonArray ?? []).Select(n => Math.Clamp((int)Math.Round(n?.GetValue<double>() ?? 1), 1, 7)).ToArray();
                if (chords.Length == 0) chords = [1];
                var energy = Math.Clamp((int)Math.Round(s["energy"]?.GetValue<double>() ?? 5), 0, 10);
                var lead = Names(s["lead"]);
                var rest = Names(s["rest"]);
                var usual = RulePlanner.RolesFor(brief.Style, energy, brief.Band);
                var roles = brief.Band.ToDictionary(i => i, i => rest.Contains(i) ? PartRole.Rest : lead.Contains(i) ? PartRole.Lead : usual[i]);
                sections.Add(new PlanSection
                {
                    Name = (s["name"]?.GetValue<string>() ?? $"Part {sections.Count + 1}").Trim(),
                    Bars = bars, Energy = energy, Roles = roles,
                    Chords = Enumerable.Range(0, bars).Select(k => chords[k % chords.Length]).ToArray(),
                });
            }
            // Keep the length near what the person asked for: stretch or cut the last sections.
            var want = Math.Clamp((int)Math.Round(brief.Bars / 4.0) * 4, 16, 256);
            var total = sections.Sum(x => x.Bars);
            if (total > want * 1.5 || total < want * 0.6)
            {
                var scale = (double)want / total;
                sections = sections.Select(x =>
                {
                    var bars = Math.Max(4, (int)Math.Round(x.Bars * scale / 4.0) * 4);
                    return x with { Bars = bars, Chords = Enumerable.Range(0, bars).Select(k => x.Chords[k % x.Chords.Length]).ToArray() };
                }).ToList();
            }
            var motif = brief.Motif.Length > 0 ? brief.Motif
                : (o["motif"] as JsonArray ?? []).Select(n => Math.Clamp((int)Math.Round(n?.GetValue<double>() ?? 1), 1, 8)).ToArray();
            if (motif.Length < 2) motif = RulePlanner.DefaultMotif(brief.Style);
            return new ScorePlan { Brief = brief, Sections = sections, Motif = motif };
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or FormatException) { return null; }
    }

    static HashSet<Instrument> Names(JsonNode? n) =>
        (n as JsonArray ?? []).Select(x => InstrumentInfo.Parse(x?.GetValue<string>())).OfType<Instrument>().ToHashSet();

    /// Some models wrap JSON in a code fence or add words around it.
    static string Trim(string s)
    {
        var a = s.IndexOf('{');
        var b = s.LastIndexOf('}');
        return a >= 0 && b > a ? s[a..(b + 1)] : s;
    }
}

/// The agents, backed by one llama-server (or any OpenAI-compatible server) on this computer.
/// Each instrument gets its own slot number, so llama.cpp keeps that agent's instructions cached.
public sealed class LocalOrchestraAgents(string endpoint, string model, double temperature = 0.8, int players = LocalOrchestraAgents.MaxPlayerSlots) : IPhraseWriter, IPlanWriter
{
    /// Players share at most this many model slots, so memory stays small with the whole orchestra: each slot keeps
    /// its own cache, and llama-server queues a player whose slot is busy.
    public const int MaxPlayerSlots = 6;

    /// Slots the server needs for a band: one for the Maestro, and one per player up to MaxPlayerSlots.
    public static int Slots(int band) => Math.Clamp(band, 1, MaxPlayerSlots) + 1;

    static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(60) };

    public async Task<AgentAnswer<Phrase>> WriteAsync(Instrument instrument, OrchestraPalette palette, string board, int bars, CancellationToken ct)
    {
        var sw = Stopwatch.StartNew();
        try
        {
            // "/no_think" keeps Qwen3 from writing its reasoning first, on any server (Ollama ignores the template switch).
            var (json, use) = await AskAsync(OrchestraPrompts.System(instrument, palette), board + "\n/no_think", OrchestraPrompts.PhraseSchema(bars),
                slot: 1 + (int)instrument % Math.Clamp(players, 1, MaxPlayerSlots), room: 90 + bars * 60, ct);
            var p = OrchestraPrompts.ParsePhrase(json, bars);
            return new(p, sw.Elapsed.TotalSeconds, (int)use.Output, p is null ? "unreadable answer" : null);
        }
        catch (Exception e) when (e is HttpRequestException or InvalidOperationException or TaskCanceledException && !ct.IsCancellationRequested)
        {
            return new(null, sw.Elapsed.TotalSeconds, 0, e.Message);
        }
    }

    public async Task<AgentAnswer<ScorePlan>> PlanAsync(OrchestraBrief brief, CancellationToken ct)
    {
        var sw = Stopwatch.StartNew();
        try
        {
            var (json, use) = await AskAsync(OrchestraPrompts.MaestroSystem, OrchestraPrompts.PlanPrompt(brief) + "\n/no_think", OrchestraPrompts.PlanSchema(), slot: 0, room: 900, ct);
            var plan = OrchestraPrompts.ParsePlan(json, brief);
            return new(plan, sw.Elapsed.TotalSeconds, (int)use.Output, plan is null ? "unreadable plan" : null);
        }
        catch (Exception e) when (e is HttpRequestException or InvalidOperationException or TaskCanceledException && !ct.IsCancellationRequested)
        {
            return new(null, sw.Elapsed.TotalSeconds, 0, e.Message);
        }
    }

    async Task<(string, TokenUse)> AskAsync(string system, string prompt, JsonObject schema, int slot, int room, CancellationToken ct)
    {
        CloudGuard.RequireThisComputer(endpoint);
        return await OpenAiCompatible.JsonAsync(Http, "The local AI", format =>
        {
            var body = OpenAiCompatible.JsonRequest(model, system, prompt, schema, format);
            body["temperature"] = temperature;
            body["max_tokens"] = room;
            body["stream"] = false;
            body["chat_template_kwargs"] = new JsonObject { ["enable_thinking"] = false };
            // llama.cpp: keep each agent on its own slot so its instructions stay in the cache.
            body["id_slot"] = slot;
            body["cache_prompt"] = true;
            return new HttpRequestMessage(HttpMethod.Post, endpoint.TrimEnd('/') + "/chat/completions")
            {
                Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json"),
            };
        }, ct);
    }
}
