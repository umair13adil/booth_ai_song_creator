using System.Text.Json;
using Booth.Core.Audio;
using Booth.Core.Breakdown;
using Booth.Core.Engine;
using Booth.Core.Memory;
using Booth.Core.Model;
using Booth.Core.Music;

namespace Booth.Core;

/// Break down a track: the singer drops in a finished song, Booth takes it apart the way a DJ would, and makes a new
/// instrumental with its tempo, key, shape and energy. The track itself never goes into the new song.
public sealed partial class Producer
{
    public const string BreakdownStart = "breakdown";

    /// Breakdowns are kept beside the songs, one folder per track, so the stems have a home.
    public string BreakdownFolder(string trackName) => Path.Combine(LibraryRoot, "Track breakdowns", Library.FileName(trackName));

    /// Breaks the track down and keeps what Booth heard in its breakdown folder.
    public TrackProfile BreakDown(string wav, string trackName, CancellationToken ct = default)
    {
        var profile = TrackAnalyzer.Analyze(wav, trackName, ct);
        var folder = BreakdownFolder(trackName);
        Directory.CreateDirectory(folder);
        File.WriteAllText(Path.Combine(folder, "breakdown.json"), JsonSerializer.Serialize(profile, Library.Json));
        Log.Step("track_breakdown", $"{profile.Bpm:0.#} BPM · {profile.Key?.LongName ?? "no clear key"} · {profile.Sections.Count} parts · {profile.Bars} bars");
        return profile;
    }

    /// Drums, bass and music as three WAVs in the track's breakdown folder.
    public List<string> SplitLayers(string wav, string trackName, CancellationToken ct = default)
    {
        var stems = StemSplitter.Split(WavFile.Read(wav), ct);
        var paths = StemSplitter.Save(stems, Path.Combine(BreakdownFolder(trackName), "Layers"), trackName);
        Log.Step("track_layers", string.Join(", ", paths.Select(Path.GetFileName)));
        return paths;
    }

    /// True when this engine can play a band Booth writes (FL Studio, Ardour), which a new instrumental needs.
    public bool CanPlayBand => Engine is not StandaloneEngine;

    /// A new song: Booth's own band playing an instrumental shaped like the track. It is a normal studio song, so the
    /// singer can change it, record on it, master and export it.
    public async Task<Song> StartFromTrackAsync(TrackProfile track, InspirationChoice choice, string? title = null, CancellationToken ct = default)
    {
        if (!CanPlayBand)
            throw new InvalidOperationException("A new instrumental needs Booth's band, which plays through FL Studio or Ardour. Switch to the studio in Settings, then try again.");
        var plan = InspirationPlan.From(track, choice);
        Directory.CreateDirectory(LibraryRoot);
        var (songTitle, auto) = NameFor(title, () => plan.Title);
        var name = Library.Slug(songTitle, LibraryRoot);
        var a = plan.Arrangement;
        var song = new Song
        {
            Title = songTitle,
            AutoNamed = auto,
            Vibe = $"{choice.Distance.Title()}, inspired by {track.Name}",
            StartedAs = BreakdownStart,
            Folder = Path.Combine(LibraryRoot, name),
            SessionName = name,
            Engine = Engine.Id,
            Arrangement = a,
            Vocal = SongFacts.StockVocal(a.Genre),
        };
        StartVocal(song);
        song.Lanes.Add(new Lane { Role = LaneRole.Vocal, Sound = "Mic take" });
        song.Lanes.Add(new Lane { Role = LaneRole.Click, Sound = "Click", LevelDb = -14, Muted = true });
        foreach (var l in plan.Lanes) song.Lanes.Add(new Lane { Role = l.Role, Sound = l.Sound, LevelDb = l.LevelDb });
        song.BandBuilt = true;
        Directory.CreateDirectory(Path.Combine(song.Folder, "Booth"));
        Library.Save(song);
        // What it was made from, in numbers only: the track stays where it was.
        File.WriteAllText(Path.Combine(song.Folder, "Booth", "inspiration.json"),
            JsonSerializer.Serialize(new { Track = track, Choice = choice, plan.Taken, plan.Own }, Library.Json));
        Log.Step("inspiration", $"{a.Genre} · {a.Key.LongName} · {a.ExactBpm:0.#} BPM · {a.Sections.Count} parts");
        await CommitVersionAsync(song, "inspired instrumental", ct);
        LastSummary = $"Your instrumental: {a.Genre.Title().ToLowerInvariant()} in {a.Key.LongName} at {a.Bpm} BPM, shaped like {track.Name}. "
                      + "Every note is Booth's own. Record over it, change it, or master and export it.";
        return song;
    }
}
