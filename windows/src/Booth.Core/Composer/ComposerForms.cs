using Booth.Core.Music;

namespace Booth.Core.Composer;

/// One part of a song shape before it is fitted to a length: its kind, how long it usually is, and how far it may grow
/// or shrink when the singer asks for a longer or shorter song.
public sealed record FormPart(string Name, SectionKind Kind, int Bars, int MinBars, int MaxBars, bool PreChorus = false);

/// A song shape the composer offers ("Radio single", "Hook first"...). The parts are in the order they play.
public sealed record ComposerForm(string Id, string Title, string About, IReadOnlyList<FormPart> Parts)
{
    /// The shape keeps its own length whatever length is asked for (a sting is a few seconds, not a minute).
    public bool Fixed { get; init; }
    public int Bars => Parts.Sum(p => p.Bars);
}

/// The song shapes, and how one is stretched or shortened to the length the singer picks. Pure functions, tested.
public static class ComposerForms
{
    static FormPart Intro(int bars = 4) => new("Intro", SectionKind.Intro, bars, 2, 8);
    static FormPart Verse(int bars = 8) => new("Verse", SectionKind.Verse, bars, 4, 16);
    static FormPart Pre() => new("Pre-chorus", SectionKind.Verse, 4, 2, 8, PreChorus: true);
    static FormPart Chorus(int bars = 8, string name = "Chorus") => new(name, SectionKind.Chorus, bars, 4, 16);
    static FormPart Bridge(int bars = 8) => new("Bridge", SectionKind.Bridge, bars, 4, 8);
    static FormPart Outro(int bars = 4) => new("Outro", SectionKind.Outro, bars, 2, 8);

    public static IReadOnlyList<ComposerForm> All { get; } =
    [
        new("radio", "Radio single", "Verse, pre-chorus, chorus twice, a bridge, then the last chorus. The shape most hits use.",
            [Intro(), Verse(), Pre(), Chorus(), Verse(), Pre(), Chorus(), Bridge(), Chorus(), Outro()]),
        new("short", "Short and sweet", "Verse and chorus twice. Quick to write, easy to finish.",
            [Intro(), Verse(), Chorus(), Verse(), Chorus(), Outro()]),
        new("hook", "Hook first", "Opens on the chorus so the catchy part comes first, like a lot of dance and rap songs.",
            [Intro(2), Chorus(), Verse(), Chorus(), Verse(), Chorus(), Outro()]),
        new("story", "Story song", "Two verses before the first chorus, for songs with a lot to say.",
            [Intro(), Verse(), Verse(), Chorus(), Verse(), Chorus(), Bridge(), Chorus(), Outro()]),
        new("loop", "Long verses", "Long verses on one groove with a short hook between them. Good for rap and freestyle.",
            [Intro(), Verse(16), Chorus(8, "Hook"), Verse(16), Chorus(8, "Hook"), Outro()]),
        new("club", "Club mix", "A long intro and outro for DJs, a breakdown in the middle and a double chorus at the end.",
            [Intro(8), Verse(), Chorus(), Verse(), Chorus(), Bridge(8) with { Name = "Breakdown" }, Chorus(16), Outro(8)]),
    ];

    /// Shapes for film, book and game music (see `Booth.Core.Score`). They aren't offered on the composer screen,
    /// but a cue opened there keeps its shape.
    public static IReadOnlyList<ComposerForm> Score { get; } =
    [
        new("score-cue", "Score cue", "Opens quietly, states the theme, rises, comes back to the theme and resolves.",
            [new("Opening", SectionKind.Intro, 4, 2, 8), new("Theme", SectionKind.Verse, 8, 4, 16), new("Rise", SectionKind.Chorus, 8, 4, 16),
             new("Theme", SectionKind.Verse, 8, 4, 16), new("Resolve", SectionKind.Outro, 4, 2, 8)]),
        new("score-underscore", "Underscore", "Low and steady under dialogue: no big lift, the theme only hinted at.",
            [new("Opening", SectionKind.Intro, 4, 2, 8), new("Bed", SectionKind.Verse, 8, 4, 16), new("Bed", SectionKind.Verse, 8, 4, 16),
             new("Turn", SectionKind.Bridge, 8, 4, 8), new("Fade", SectionKind.Outro, 4, 2, 8)]),
        new("score-suite", "Main title", "The story's theme in full: an opening, the theme twice, a big statement and a held ending.",
            [new("Opening", SectionKind.Intro, 4, 2, 8), new("Theme", SectionKind.Verse, 8, 4, 16), new("Statement", SectionKind.Chorus, 8, 4, 16),
             new("Interlude", SectionKind.Bridge, 8, 4, 8), new("Statement", SectionKind.Chorus, 8, 4, 16), new("Finale", SectionKind.Outro, 4, 2, 8)]),
        new("score-loop", "Game loop", "Two halves that repeat with no start or end, so a game can play it for as long as the level lasts.",
            [new("Loop A", SectionKind.Verse, 8, 4, 16), new("Loop B", SectionKind.Chorus, 8, 4, 16), new("Loop A", SectionKind.Verse, 8, 4, 16),
             new("Loop B", SectionKind.Chorus, 8, 4, 16)]),
        new("score-sting", "Sting", "A few seconds for a moment: a win, a loss, a door opening.",
            [new("Hit", SectionKind.Chorus, 1, 1, 1), new("Ring", SectionKind.Outro, 1, 1, 1)]) { Fixed = true },
    ];

    public static ComposerForm Get(string id) => All.FirstOrDefault(f => f.Id == id) ?? Score.FirstOrDefault(f => f.Id == id) ?? All[0];

    public const double ShortestSeconds = 60, LongestSeconds = 420;

    static double BarSeconds(double bpm) => 240.0 / bpm;

    /// How long the shape lasts at this tempo before any fitting.
    public static double NaturalSeconds(ComposerForm form, double bpm) => form.Bars * BarSeconds(bpm);

    /// The shape fitted to about `targetSeconds` at `bpm`: verses and choruses grow or shrink four bars at a time
    /// (intros, outros and pre-choruses two), and a last chorus is added when even the longest parts are too short.
    /// Sections are named for the singer ("Verse 2", "Chorus 3") and placed bar after bar from bar 1.
    public static List<Section> Fit(ComposerForm form, double targetSeconds, double bpm)
    {
        var target = Math.Clamp(targetSeconds, ShortestSeconds, LongestSeconds);
        var wanted = (int)Math.Round(target / BarSeconds(bpm));
        var parts = form.Parts.ToList();
        var bars = parts.Select(p => p.Bars).ToList();
        if (form.Fixed) wanted = bars.Sum();

        static int Step(FormPart p) => p.Kind is SectionKind.Intro or SectionKind.Outro || p.PreChorus ? 2 : 4;

        // Grow: verses first, then choruses, then the rest; each pass adds one step to one part.
        int[] GrowOrder() => Enumerable.Range(0, parts.Count)
            .OrderBy(i => parts[i].Kind switch { SectionKind.Verse when !parts[i].PreChorus => 0, SectionKind.Chorus => 1, SectionKind.Bridge => 2, _ => 3 })
            .ThenBy(i => bars[i] - parts[i].Bars).ThenBy(i => i).ToArray();
        // Shrink: intros and outros first, then pre-choruses and bridges, then verses, choruses last.
        int[] ShrinkOrder() => Enumerable.Range(0, parts.Count)
            .OrderBy(i => parts[i].Kind switch { SectionKind.Intro or SectionKind.Outro => 0, SectionKind.Bridge => 1, SectionKind.Verse when parts[i].PreChorus => 1, SectionKind.Verse => 2, _ => 3 })
            .ThenByDescending(i => bars[i] - parts[i].MinBars).ThenByDescending(i => i).ToArray();

        for (var guard = 0; guard < 200; guard++)
        {
            var total = bars.Sum();
            if (total < wanted - 2)
            {
                var grow = GrowOrder().FirstOrDefault(i => bars[i] + Step(parts[i]) <= parts[i].MaxBars && total + Step(parts[i]) <= wanted + 2, -1);
                if (grow >= 0) { bars[grow] += Step(parts[grow]); continue; }
                var full = GrowOrder().All(i => bars[i] + Step(parts[i]) > parts[i].MaxBars);
                var chorus = parts.FindLastIndex(p => p.Kind == SectionKind.Chorus);
                if (full && chorus >= 0 && total + 8 <= wanted + 4)
                {
                    // Every part is at its longest: one more chorus before the outro.
                    var at = parts.FindLastIndex(p => p.Kind == SectionKind.Outro);
                    if (at < 0) at = parts.Count;
                    parts.Insert(at, parts[chorus] with { Bars = 8 });
                    bars.Insert(at, 8);
                    continue;
                }
                break;
            }
            if (total > wanted + 2)
            {
                var shrink = ShrinkOrder().FirstOrDefault(i => bars[i] - Step(parts[i]) >= parts[i].MinBars, -1);
                if (shrink < 0) break;
                bars[shrink] -= Step(parts[shrink]);
                continue;
            }
            break;
        }

        var output = new List<Section>();
        var counts = new Dictionary<string, int>();
        var bar = 1;
        for (var i = 0; i < parts.Count; i++)
        {
            var p = parts[i];
            var n = counts[p.Name] = counts.GetValueOrDefault(p.Name) + 1;
            var name = n == 1 || p.Kind is SectionKind.Intro or SectionKind.Outro ? p.Name : $"{p.Name} {n}";
            output.Add(new Section(name, bar, bars[i], p.Kind));
            bar += bars[i];
        }
        return output;
    }

    public static bool IsPreChorus(Section s) => s.Kind == SectionKind.Verse && s.Name.StartsWith("Pre-chorus", StringComparison.Ordinal);
}
