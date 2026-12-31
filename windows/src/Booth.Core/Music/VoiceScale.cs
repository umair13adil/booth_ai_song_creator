namespace Booth.Core.Music;

/// The notes a voice may land on, as steps up from the home note. Thaats are named beside the scale they match.
public sealed record VoiceScale(string Name, int[] Steps)
{
    public static readonly VoiceScale[] All =
    [
        new("Major", [0, 2, 4, 5, 7, 9, 11]),
        new("Minor", [0, 2, 3, 5, 7, 8, 10]),
        new("Harmonic minor", [0, 2, 3, 5, 7, 8, 11]),
        new("Major pentatonic", [0, 2, 4, 7, 9]),
        new("Minor pentatonic", [0, 3, 5, 7, 10]),
        new("Blues", [0, 3, 5, 6, 7, 10]),
        new("Dorian (Kafi)", [0, 2, 3, 5, 7, 9, 10]),
        new("Mixolydian (Khamaj)", [0, 2, 4, 5, 7, 9, 10]),
        new("Phrygian (Bhairavi)", [0, 1, 3, 5, 7, 8, 10]),
        new("Lydian (Kalyan)", [0, 2, 4, 6, 7, 9, 11]),
        new("Bhairav", [0, 1, 4, 5, 7, 8, 11]),
        new("Every note", [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]),
    ];

    /// The twelve notes from C, on or off, with this scale starting at `root`.
    public bool[] From(int root) => Enumerable.Range(0, 12).Select(n => Steps.Contains(((n - root) % 12 + 12) % 12)).ToArray();
    /// For harmonies, which need to know if the third is a minor one.
    public bool IsMinor => Steps.Contains(3) && !Steps.Contains(4);

    public static VoiceScale Of(MusicalKey key) => All[key.Minor ? 1 : 0];
    /// The scale these notes make on `root`. Null for a choice of the singer's own.
    public static VoiceScale? Find(int root, IReadOnlyList<bool> notes) => All.FirstOrDefault(s => s.From(root).SequenceEqual(notes));
}
