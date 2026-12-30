using System.Text.Json.Serialization;
using Booth.Core.Music;

namespace Booth.Core.Model;

/// What the singer decided about one note: another note to put it on, or to leave it as it was sung.
public sealed record NoteFix(int? Note = null, bool AsSung = false);

/// How "Tune a vocal" corrects a recording. The three looks (`Looks`) set the first four; the singer can move each one.
public sealed record TuneSettings
{
    public MusicalKey Key { get; init; } = new(0, false);
    /// The notes the voice may land on, twelve from C. Null is the key's own scale.
    public IReadOnlyList<bool>? Notes { get; init; }

    /// How long the voice takes to reach the right note, in milliseconds: 0 snaps (the robotic sound), 100 and more only
    /// moves whole notes and leaves slides alone.
    public double SpeedMs { get; init; } = 100;
    /// How much of the way to the right note, 0 to 1.
    public double Amount { get; init; } = 0.85;
    /// How much of the singer's vibrato stays, 0 to 1. Only a fast speed takes any away.
    public double Vibrato { get; init; } = 1;
    /// Every note goes to one of the chosen notes. Off, a note held clearly outside them is taken as meant.
    public bool Strict { get; init; }

    /// What A is, in Hz. A backing track that isn't at 440 needs its own.
    public double A4 { get; init; } = 440;
    /// Turn down room noise first.
    public bool Clean { get; init; }

    public HarmonyStyle Harmony { get; init; }
    public double HarmonyLevel { get; init; } = 0.5;
    /// The name of one of VocalSound.QuickPresets to put on afterwards. Null leaves the voice dry.
    public string? Finish { get; init; }

    /// Notes changed by hand, by the frame they start at.
    public IReadOnlyDictionary<int, NoteFix> Fixes { get; init; } = new Dictionary<int, NoteFix>();

    public const double MaxSpeedMs = 200, MinA4 = 415, MaxA4 = 466;

    [JsonIgnore] public VocalSound? Sound => VocalSound.QuickPresets.FirstOrDefault(p => p.Name == Finish);

    /// Everything that decides how the result sounds, to name a finished file with.
    [JsonIgnore]
    public string SoundKey => string.Join("|", Key, Notes is null ? "" : string.Concat(Notes.Select(n => n ? '1' : '0')), $"{SpeedMs:0}", $"{Amount:0.00}",
        $"{Vibrato:0.00}", Strict, $"{A4:0.0}", Clean, Harmony, $"{HarmonyLevel:0.00}", Finish, string.Join(",", Fixes.OrderBy(f => f.Key).Select(f => $"{f.Key}:{f.Value.Note}:{f.Value.AsSung}")));
}

/// A starting point for the sliders.
public sealed record TuneLook(string Name, string About, double SpeedMs, double Amount, double Vibrato, bool Strict)
{
    public static readonly TuneLook[] All =
    [
        new("Natural", "Fixes the notes that drifted. Your slides and vibrato stay.", 100, 0.85, 1, false),
        new("Modern pop", "Every note lands, tight and polished, with your vibrato kept.", 30, 1, 0.7, true),
        new("Robot", "Notes snap like steps. The famous hard-tuned effect.", 0, 1, 0, true),
    ];

    public TuneSettings On(TuneSettings s) => s with { SpeedMs = SpeedMs, Amount = Amount, Vibrato = Vibrato, Strict = Strict };
    public bool Is(TuneSettings s) => Math.Abs(s.SpeedMs - SpeedMs) < 0.5 && Math.Abs(s.Amount - Amount) < 0.005 && Math.Abs(s.Vibrato - Vibrato) < 0.005 && s.Strict == Strict;
}
