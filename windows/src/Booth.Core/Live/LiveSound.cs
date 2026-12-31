using Booth.Core.Music;

namespace Booth.Core.Live;

/// A second voice beside the singer's, made from the same breath: a few cents and milliseconds off for a double, whole octaves
/// or steps of the scale away for a harmony.
public sealed record LiveCopy(double Cents, double DelayMs, double Gain, double Pan, int Octaves = 0, int ScaleSteps = 0, double Size = 1);

/// How a live voice sounds. Every one is made from the singer's own voice with these numbers; none is modelled on a real person.
public sealed record LiveSound(string Name, string About)
{
    /// Whole octaves only: anything else would take the singer out of the song's key.
    public int Octaves { get; init; }
    /// The size of the throat and mouth: above 1 is smaller and brighter, below 1 bigger and deeper. The note stays.
    public double Size { get; init; } = 1;
    /// How much breath is mixed in, and how much the voice cracks, 0 to 1.
    public double Air { get; init; }
    public double Rasp { get; init; }
    /// The metallic ring of a robot, 0 to 1.
    public double Ring { get; init; }

    /// How strongly the voice is pulled to the notes, 0 to 1, until the singer moves the slider.
    public double Tune { get; init; }

    public double BodyDb { get; init; }
    public double PresenceDb { get; init; }
    public double AirDb { get; init; }
    /// How much loud and soft words are evened out, 0 to 1.
    public double Smooth { get; init; } = 0.35;

    public IReadOnlyList<LiveCopy> Copies { get; init; } = [];

    public double EchoMs { get; init; } = 330;
    public double Echo { get; init; }
    public double RoomSize { get; init; } = 0.5;
    public double Room { get; init; }

    public static readonly LiveSound[] Voices =
    [
        new("My own voice", "Nothing changed. Turn up the tuning to sing with that alone."),
        new("Deeper", "A bigger, darker voice on the same notes.") { Size = 0.84, BodyDb = 2.5, AirDb = -1 },
        new("Brighter", "A smaller, lighter voice on the same notes.") { Size = 1.17, BodyDb = -2, PresenceDb = 1 },
        new("Airy", "Soft and breathy, close to the ear.") { Size = 1.04, Air = 0.6, BodyDb = -4, AirDb = 4, Room = 0.1 },
        new("Raspy", "Rough at the edges, like after a long night.") { Size = 0.97, Rasp = 0.6, PresenceDb = 2 },
        new("Low voice", "An octave down, from a much bigger singer.") { Octaves = -1, Size = 0.8, PresenceDb = 2, AirDb = 2 },
        new("High voice", "An octave up, from a much smaller singer.") { Octaves = 1, Size = 1.2, BodyDb = -1 },
        new("Robot", "Notes snap like steps, with a metal ring.") { Tune = 1, Ring = 0.55, Smooth = 0.7, PresenceDb = 2 },
    ];

    public static readonly LiveSound[] Styles =
    [
        new("Glossy pop", "Tight, bright and doubled on both sides.")
        {
            Tune = 0.8, Size = 1.02, BodyDb = -2, PresenceDb = 2, AirDb = 4, Smooth = 0.7, Room = 0.16, RoomSize = 0.4, Echo = 0.1, EchoMs = 250,
            Copies = [new(-9, 17, 0.4, -0.8), new(8, 24, 0.4, 0.8)],
        },
        new("Moody melodic rap", "Hard-tuned and dark, with a low shadow and long echoes.")
        {
            Tune = 0.95, Size = 0.96, BodyDb = 2, PresenceDb = 1, AirDb = 1, Smooth = 0.75, Room = 0.2, RoomSize = 0.75, Echo = 0.3, EchoMs = 420,
            Copies = [new(0, 8, 0.28, 0, Octaves: -1, Size: 0.88)],
        },
        new("Dreamy R&B", "Breathy, warm and far away, with a harmony above.")
        {
            Tune = 0.45, Air = 0.25, BodyDb = 1, AirDb = 3, Smooth = 0.6, Room = 0.42, RoomSize = 0.85, Echo = 0.14, EchoMs = 380,
            Copies = [new(5, 20, 0.3, 0.5, ScaleSteps: 2), new(-6, 14, 0.3, -0.6)],
        },
        new("Arena rock", "Rough and loud, bouncing off the back wall.")
        {
            Tune = 0.2, Rasp = 0.35, PresenceDb = 3, Smooth = 0.65, Room = 0.24, RoomSize = 0.8, Echo = 0.22, EchoMs = 120,
            Copies = [new(-7, 21, 0.25, 0.6)],
        },
    ];

    public static IEnumerable<LiveSound> All => Voices.Concat(Styles);
    public static LiveSound Find(string? name) => All.FirstOrDefault(s => s.Name == name) ?? Voices[0];
}

/// Everything the singer can set while singing. Never changed in place, so the sound thread can take a new one at any moment.
public sealed record LiveSettings(LiveSound Sound)
{
    /// How far to go towards the sound, 0 (the singer's own voice) to 1. The tuning, echo and room have their own controls.
    public double Amount { get; init; } = 1;
    public double Tune { get; init; } = Sound.Tune;
    /// Echo and room against how the sound comes, 0 to 2.
    public double Space { get; init; } = 1;
    public MusicalKey Key { get; init; } = new(0, false);
    /// The notes the voice may land on, twelve from C.
    public IReadOnlyList<bool> Notes { get; init; } = VoiceScale.All[^1].From(0);

    /// How long the voice takes to be pulled over, in milliseconds.
    public double SpeedMs => 220 * Math.Pow(1 - Math.Clamp(Tune, 0, 1), 1.5);
}
