using System.Text.Json.Serialization;

namespace Booth.Core.Score;

/// What the dropped-in writing is. It decides how Booth spots the music: a film or a book gets cues that play once and
/// end, a game gets loops that can play for as long as the player stays.
[JsonConverter(typeof(JsonStringEnumConverter))]
public enum StoryMedium { Film, Book, Game }

public static class StoryMediumInfo
{
    public static string Title(this StoryMedium m) => m switch
    {
        StoryMedium.Film => "Film or series script", StoryMedium.Book => "Book or story", _ => "Game",
    };

    public static string About(this StoryMedium m) => m switch
    {
        StoryMedium.Film => "A cue for each scene that starts and ends, plus a main title and end credits.",
        StoryMedium.Book => "A track for each chapter, like an audiobook or a soundtrack album.",
        _ => "A seamless loop for each level, with a calm and an intense layer that line up bar for bar, plus menu and stingers.",
    };
}

/// One scene, chapter or level of the writing, with its own text.
/// `Hints` holds what a spreadsheet or JSON level file said outright (a "mood", "tempo" or "length" column). Booth
/// follows those over what it reads from the words.
public sealed record StoryPart(string Heading, string Text)
{
    public Dictionary<string, string> Hints { get; init; } = new(StringComparer.OrdinalIgnoreCase);

    public int Words => StoryText.CountWords(Text);
}

/// The writing Booth read, split into the parts the music follows.
public sealed record StoryDocument(string Title, StoryMedium Medium, IReadOnlyList<StoryPart> Parts)
{
    /// What the file was, in plain words ("EPUB book", "Fountain screenplay"...).
    public string SourceKind { get; init; } = "Text";
    public string SourceName { get; init; } = "";

    public int Words => Parts.Sum(p => p.Words);
}
