using System.Collections.ObjectModel;
using Avalonia.Media;
using Avalonia.Threading;
using Booth.Core.Composer;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

/// One exported file.
public sealed partial class ExportItem(ExportsViewModel owner, string path, string kind, string source, long bytes, DateTime modified) : ObservableObject
{
    public string Path { get; } = path;
    public string Kind { get; } = kind;
    public string Name => System.IO.Path.GetFileName(Path);
    public string Source { get; } = source;
    public DateTime Modified { get; } = modified;
    public string Meta => $"{Source} · {Files.Size(bytes)} · {(Modified.Date == DateTime.Today ? "today " + Modified.ToString("HH:mm") : Modified.ToString("d MMM yyyy"))}";
    public bool CanPlay => Kind == "Audio";
    [ObservableProperty] bool isPlaying;
    public string PlayLabel => IsPlaying ? "Stop" : "Play";
    partial void OnIsPlayingChanged(bool value) => OnPropertyChanged(nameof(PlayLabel));
    public IBrush Accent => new SolidColorBrush(Kind switch
    {
        "Audio" => BoothColors.Lilac, "Video" => BoothColors.Coral, "MIDI" => BoothColors.Blue, "Lyrics" => BoothColors.Mint, _ => BoothColors.Mist,
    });
    public Geometry Icon => StreamGeometry.Parse(Kind switch
    {
        "Audio" => "M3,10 V14 M7,6 V18 M11,9 V15 M15,4 V20 M19,8 V16",
        "Video" => "M3,6 H16 V18 H3 Z M16,10 L21,7 V17 L16,14",
        "MIDI" => "M3,5 H21 V19 H3 Z M7,5 V13 M12,5 V13 M17,5 V13",
        "Lyrics" => "M6,3 H18 V21 H6 Z M9,8 H15 M9,12 H15 M9,16 H13",
        _ => "M4,7 H20 V20 H4 Z M4,7 L6,3 H18 L20,7 M10,11 H14",
    });

    [RelayCommand] void Play() => owner.Play(this);
    [RelayCommand] void Open() => Files.Open(Path);
    [RelayCommand] void ShowInFolder() => Files.Reveal(Path);
}

/// A lyric sheet from the lyric book, in the Lyrics tab.
public sealed partial class LyricExport(ExportsViewModel owner, LyricItem lyric) : ObservableObject
{
    public LyricItem Lyric { get; } = lyric;
    public string Title => Lyric.Title;
    public string Meta => Lyric.Subtitle;
    public string Preview => Lyric.Preview;
    [RelayCommand] void Edit() => owner.EditLyric(Lyric);
    [RelayCommand] void SaveText() => owner.SaveLyricText(Lyric);
}

public sealed partial class ExportTab(string title, string kind) : ObservableObject
{
    public string Title { get; } = title;
    public string Kind { get; } = kind;
    [ObservableProperty] bool isSelected;
    public override string ToString() => Title;
}

/// Exports: everything Booth has made, in one place. Songs' exports, acapellas, tuned vocals, orchestra pieces and
/// shorts, producer packs and soundtrack kits, and the lyric book. Read from the library folder each time it opens.
public sealed partial class ExportsViewModel : ObservableObject
{
    readonly MainViewModel main;
    List<ExportItem> all = [];
    ExportItem? playing;

    public ExportsViewModel(MainViewModel main)
    {
        this.main = main;
        tab = Tabs[0];
        tab.IsSelected = true;
    }

    public List<ExportTab> Tabs { get; } =
    [
        new("All", ""), new("Audio", "Audio"), new("Videos", "Video"), new("MIDI", "MIDI"), new("Lyrics", "Lyrics"), new("Kits", "Kits"),
    ];
    public ObservableCollection<ExportItem> Items { get; } = [];
    public ObservableCollection<LyricExport> Lyrics { get; } = [];
    [ObservableProperty] ExportTab tab;
    [ObservableProperty] string search = "";
    [ObservableProperty] bool loading;
    [ObservableProperty] string countText = "";
    public bool ShowsLyrics => Tab.Kind is "" or "Lyrics";
    public bool IsEmpty => !Loading && Items.Count == 0 && (!ShowsLyrics || Lyrics.Count == 0);
    bool stale = true;

    partial void OnTabChanged(ExportTab value)
    {
        foreach (var t in Tabs) t.IsSelected = t == value;
        OnPropertyChanged(nameof(ShowsLyrics));
        Filter();
    }
    partial void OnSearchChanged(string value) => Filter();
    partial void OnLoadingChanged(bool value) => OnPropertyChanged(nameof(IsEmpty));

    [RelayCommand] void PickTab(ExportTab t) => Tab = t;

    /// Something was saved: the list is read again the next time it's shown.
    public void Changed()
    {
        stale = true;
        if (main.IsExports) _ = RefreshAsync();
    }

    public async Task OpenAsync()
    {
        if (stale) await RefreshAsync();
        else Filter();
    }

    [RelayCommand]
    async Task RefreshAsync()
    {
        stale = false;
        Loading = true;
        var root = main.Settings.LibraryRoot;
        var extra = main.Activity.Items.Where(i => i.Path is not null).Select(i => i.Path!).ToList();
        try { all = await Task.Run(() => Scan(root, extra)); }
        finally { Loading = false; }
        Filter();
    }

    List<ExportItem> Scan(string root, List<string> extra)
    {
        var found = new Dictionary<string, ExportItem>(StringComparer.OrdinalIgnoreCase);
        void Add(string file, string source)
        {
            if (found.ContainsKey(file) || Files.KindOf(file) is not { } kind) return;
            try
            {
                var f = new FileInfo(file);
                if (!f.Exists || f.Length == 0) return;
                found[file] = new ExportItem(this, file, kind, source, f.Length, f.LastWriteTime);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
        void Walk(string folder, string source, int depth = 3)
        {
            if (!Directory.Exists(folder) || depth < 0) return;
            try
            {
                foreach (var f in Directory.EnumerateFiles(folder)) Add(f, source);
                foreach (var d in Directory.EnumerateDirectories(folder))
                {
                    var n = System.IO.Path.GetFileName(d);
                    // Stems and working files stay in their folders; the finished files are the exports.
                    if (n.StartsWith('.') || n.StartsWith("Stems", StringComparison.OrdinalIgnoreCase) || n is "Takes" or "Renders" or "Cache") continue;
                    Walk(d, source, depth - 1);
                }
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }

        if (Directory.Exists(root))
        {
            try
            {
                // Each song keeps its finished files in its own Exports folder.
                foreach (var song in Directory.EnumerateDirectories(root))
                    Walk(System.IO.Path.Combine(song, "Exports"), System.IO.Path.GetFileName(song), 1);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
        Walk(System.IO.Path.Combine(root, "Orchestra"), "Realtime Orchestra");
        Walk(System.IO.Path.Combine(root, "Acapellas"), "Acapellas");
        Walk(System.IO.Path.Combine(root, "Tuned vocals"), "Tuned vocals");
        Walk(System.IO.Path.Combine(root, "Producer packs"), "Producer packs", 0);
        Walk(System.IO.Path.Combine(root, "Soundtrack kits"), "Soundtrack kits", 0);
        Walk(System.IO.Path.Combine(root, "Lyrics"), "Lyrics", 0);
        Walk(System.IO.Path.Combine(Composition.DraftsFolder(root), "Beats"), "Beats", 0);
        foreach (var f in extra) Add(f, System.IO.Path.GetFileName(System.IO.Path.GetDirectoryName(f)) ?? "");
        return found.Values.OrderByDescending(i => i.Modified).ToList();
    }

    void Filter()
    {
        var q = Search.Trim();
        Items.Clear();
        foreach (var i in all.Where(i => (Tab.Kind == "" || i.Kind == Tab.Kind) && (q.Length == 0 || i.Name.Contains(q, StringComparison.OrdinalIgnoreCase) || i.Source.Contains(q, StringComparison.OrdinalIgnoreCase))))
            Items.Add(i);
        Lyrics.Clear();
        if (ShowsLyrics)
            foreach (var l in main.SavedLyricItems.Where(l => q.Length == 0 || l.Title.Contains(q, StringComparison.OrdinalIgnoreCase)))
                Lyrics.Add(new LyricExport(this, l));
        CountText = (Items.Count + Lyrics.Count) switch { 0 => "Nothing here yet", 1 => "1 item", var n => $"{n} items" };
        OnPropertyChanged(nameof(IsEmpty));
    }

    internal void Play(ExportItem item)
    {
        if (playing is { } p) p.IsPlaying = false;
        if (playing == item) { main.Audio.StopPlayback(); playing = null; return; }
        try
        {
            main.Audio.Play(item.Path);
            item.IsPlaying = true;
            playing = item;
        }
        catch (Exception e) when (e is IOException or InvalidOperationException or NotSupportedException or UnauthorizedAccessException)
        {
            main.Error = $"Booth couldn't play {item.Name}: {e.Message}";
        }
    }

    public void StopPlaying()
    {
        if (playing is null) return;
        playing.IsPlaying = false;
        playing = null;
        main.Audio.StopPlayback();
    }

    internal void EditLyric(LyricItem l)
    {
        StopPlaying();
        main.ShowStartLyric(l);
    }

    /// Writes the words as a plain text file in the library's Lyrics folder.
    internal void SaveLyricText(LyricItem l)
    {
        if (l.Saved is not { } s) return;
        try
        {
            var folder = System.IO.Path.Combine(main.Settings.LibraryRoot, "Lyrics");
            Directory.CreateDirectory(folder);
            var file = System.IO.Path.Combine(folder, Booth.Core.Model.Library.FileName(s.Title) + ".txt");
            File.WriteAllText(file, s.Title + Environment.NewLine + Environment.NewLine + s.Text);
            main.Activity.Saved(file, "Lyrics");
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { main.Error = $"Booth couldn't save the lyrics: {e.Message}"; }
    }
}
