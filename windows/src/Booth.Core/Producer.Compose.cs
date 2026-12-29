using Booth.Core.Composer;
using Booth.Core.Memory;
using Booth.Core.Model;
using Booth.Core.Music;

namespace Booth.Core;

public sealed partial class Producer
{
    /// Composer → studio: the composed song becomes an ordinary Booth song with its band already built, in FL Studio
    /// or Ardour, ready to record on. The guide the singer hears while recording is the whole band and a quiet click.
    /// The composition goes with it (composition.json and the guide tune as MIDI), so nothing chosen is lost.
    public async Task<Song> StartComposedAsync(Composition c, CancellationToken ct = default)
    {
        Directory.CreateDirectory(LibraryRoot);
        var (songTitle, auto) = NameFor(c.Title, () => SongNamer.Provisional("band", c.TemplateTitle, c.Genre, c.Key));
        var name = Library.Slug(songTitle, LibraryRoot);
        var a = c.ToArrangement();
        var song = new Song
        {
            Title = songTitle,
            AutoNamed = auto,
            Vibe = c.TemplateTitle.Length > 0 ? $"Composed from {c.TemplateTitle}" : $"Composed {c.Genre.Title()}",
            StartedAs = "compose",
            Folder = Path.Combine(LibraryRoot, name),
            SessionName = name,
            Engine = Engine.Id,
            Arrangement = a,
            Vocal = SongFacts.StockVocal(c.Genre),
            MasterStyle = c.Master,
            BandBuilt = true,   // the band comes first here; reopening the song must not build it again
        };
        StartVocal(song);
        double Level(ComposerPart p) => Math.Clamp(c.Level(p), -40, 6);
        song.Lanes.Add(new Lane { Role = LaneRole.Vocal, Sound = "Mic take" });
        song.Lanes.Add(new Lane { Role = LaneRole.Click, Sound = "Click", LevelDb = -16 });
        song.Lanes.Add(new Lane { Role = LaneRole.Keys, Sound = c.Genre.KeysSound(), LevelDb = Level(ComposerPart.Keys), Muted = c.Muted.Contains(ComposerPart.Keys) });
        song.Lanes.Add(new Lane { Role = LaneRole.Bass, Sound = "Warm sub", LevelDb = Level(ComposerPart.Bass), Muted = c.Muted.Contains(ComposerPart.Bass) });
        song.Lanes.Add(new Lane { Role = LaneRole.Drums, Sound = a.Kit.Name(), LevelDb = Level(ComposerPart.Drums), Muted = c.Muted.Contains(ComposerPart.Drums) });
        if (a.Strings) song.Lanes.Add(new Lane { Role = LaneRole.Pad, Sound = "Soft strings", LevelDb = Level(ComposerPart.Strings), Muted = c.Muted.Contains(ComposerPart.Strings) });
        Directory.CreateDirectory(song.Folder);
        c.Title = songTitle;
        File.WriteAllText(Path.Combine(song.Folder, Composition.FileName), System.Text.Json.JsonSerializer.Serialize(c, Library.Json));
        if (c.GuideTune)
        {
            var tune = ProducerPack.Tracks(c).First(t => t.Name == "Guide tune");
            File.WriteAllBytes(Path.Combine(song.Folder, "Guide tune.mid"), MidiFile.Write("Guide tune", a, [tune]));
        }
        Library.Save(song);
        Log.Step("compose", $"{a.Key.LongName} · {c.Bpm} BPM · {c.Shape.Title} · {a.Sections.Count} sections · {a.TotalBars} bars");
        await RenderGuideAsync(song, ct);
        Library.Save(song);
        LastSummary = $"Your {c.Genre.Title().ToLowerInvariant()} song is set up with the band you composed. Sing when you're ready.";
        return song;
    }
}
