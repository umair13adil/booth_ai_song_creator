using System.Collections.ObjectModel;
using System.Runtime.InteropServices;
using System.Text.Json;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Media;
using Avalonia.Threading;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

public enum ActivityKind { Done, Saved, Failed }

/// One line in the notifications history: something Booth finished, saved or couldn't do.
public sealed partial class ActivityItem : ObservableObject
{
    public ActivityKind Kind { get; init; }
    public string Title { get; init; } = "";
    public string Detail { get; init; } = "";
    public DateTime At { get; init; } = DateTime.Now;
    public string? Path { get; init; }
    public double Seconds { get; init; }
    [ObservableProperty] bool isUnread = true;

    public bool HasFile => Path is not null;
    public string When => At.Date == DateTime.Today ? At.ToString("HH:mm") : At.ToString("d MMM, HH:mm");
    public string TookText => Seconds >= 1 ? $"took {BoothColors.Time(Seconds)}" : "";
    public IBrush Accent => new SolidColorBrush(Kind switch { ActivityKind.Failed => BoothColors.Coral, ActivityKind.Saved => BoothColors.Mint, _ => BoothColors.Lilac });
    public Geometry Icon => StreamGeometry.Parse(Kind switch
    {
        ActivityKind.Failed => "M12,3 L22,20 H2 Z M12,9 V14 M12,17 V17.5",
        ActivityKind.Saved => "M5,3 H15 L20,8 V21 H5 Z M15,3 V8 H20 M9,14 L11.5,16.5 L16,12",
        _ => "M12,3 A9,9 0 1 0 12.01,3 M7.5,12 L10.5,15 L16.5,9",
    });

    [RelayCommand] void Open() => Files.Open(Path);
    [RelayCommand] void ShowInFolder() => Files.Reveal(Path);
}

/// Opening files the way Windows does.
public static class Files
{
    public static void Open(string? path)
    {
        if (path is null || !File.Exists(path) && !Directory.Exists(path)) return;
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(path) { UseShellExecute = true }); }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { }
    }

    public static void Reveal(string? path)
    {
        if (path is null || !OperatingSystem.IsWindows()) return;
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", $"/select,\"{path}\"") { UseShellExecute = true }); }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { }
    }

    /// "4.2 MB"
    public static string Size(long bytes) => bytes switch
    {
        < 1024 => $"{bytes} B",
        < 1024 * 1024 => $"{bytes / 1024.0:0} KB",
        < 1024L * 1024 * 1024 => $"{bytes / 1024.0 / 1024:0.0} MB",
        _ => $"{bytes / 1024.0 / 1024 / 1024:0.00} GB",
    };

    /// What kind of export a file is, by its extension; null for files that aren't exports.
    public static string? KindOf(string path) => System.IO.Path.GetExtension(path).ToLowerInvariant() switch
    {
        ".wav" or ".mp3" or ".m4a" or ".flac" or ".ogg" or ".aiff" => "Audio",
        ".mp4" or ".mov" or ".webm" => "Video",
        ".mid" or ".midi" => "MIDI",
        ".txt" or ".lrc" or ".md" => "Lyrics",
        ".zip" => "Kits",
        _ => null,
    };
}

/// Notifications: the history of what Booth finished, and a toast when something long or a saved file is ready.
/// Kept in the app's folder so the history outlasts a restart.
public sealed partial class ActivityCenter : ObservableObject
{
    const int Keep = 200;
    /// Work that took at least this long gets a toast when it's done.
    public static readonly TimeSpan Long = TimeSpan.FromSeconds(8);
    readonly string file = System.IO.Path.Combine(Settings.Folder, "activity.json");
    readonly MainViewModel main;

    public ObservableCollection<ActivityItem> Items { get; } = [];
    public ObservableCollection<ActivityItem> Toasts { get; } = [];
    [ObservableProperty] [NotifyPropertyChangedFor(nameof(HasUnread), nameof(UnreadText))] int unread;
    public bool HasUnread => Unread > 0;
    public string UnreadText => Unread > 9 ? "9+" : Unread.ToString();
    public bool IsEmpty => Items.Count == 0;

    public ActivityCenter(MainViewModel main)
    {
        this.main = main;
        Load();
        Items.CollectionChanged += (_, _) => OnPropertyChanged(nameof(IsEmpty));
    }

    /// A file is ready: it goes in the history and in Exports, and a toast says so with buttons to open it.
    public void Saved(string path, string? what = null)
    {
        Dispatcher.UIThread.Post(() =>
        {
            var name = System.IO.Path.GetFileName(path);
            // The work that made it was just logged as done: the saved file takes its place.
            var last = Items.FirstOrDefault();
            var seconds = 0.0;
            if (last is { Kind: ActivityKind.Done, Path: null } && (DateTime.Now - last.At).TotalSeconds < 3) { seconds = last.Seconds; Remove(last); }
            Add(new ActivityItem
            {
                Kind = ActivityKind.Saved, Title = $"{what ?? Files.KindOf(path) switch { "Video" => "Video", "MIDI" => "MIDI", "Kits" => "Kit", "Lyrics" => "Lyrics", _ => "Audio" }} ready",
                Detail = name, Path = path, Seconds = seconds,
            }, toast: true);
            main.Exports.Changed();
        });
    }

    /// Work finished: logged always, shown as a toast when it took a while.
    public void Finished(string label, TimeSpan took)
    {
        if (took < Long) return;
        Dispatcher.UIThread.Post(() => Add(new ActivityItem { Kind = ActivityKind.Done, Title = $"{Sentence(label)} is done", Detail = "", Seconds = took.TotalSeconds }, toast: true));
    }

    public void Failed(string label, string message, TimeSpan took) =>
        Dispatcher.UIThread.Post(() => Add(new ActivityItem { Kind = ActivityKind.Failed, Title = $"{Sentence(label)} didn't finish", Detail = message, Seconds = took.TotalSeconds }, toast: took >= Long));

    static string Sentence(string label)
    {
        var l = label.Trim().TrimEnd('.', '…');
        return l.Length == 0 ? "Booth's work" : l;
    }

    void Add(ActivityItem item, bool toast)
    {
        Items.Insert(0, item);
        while (Items.Count > Keep) Items.RemoveAt(Items.Count - 1);
        Unread = Items.Count(i => i.IsUnread);
        Save();
        if (!toast) return;
        Toasts.Insert(0, item);
        while (Toasts.Count > 3) Toasts.RemoveAt(Toasts.Count - 1);
        DispatcherTimer.RunOnce(() => Toasts.Remove(item), TimeSpan.FromSeconds(item.Kind == ActivityKind.Failed ? 12 : 9));
        Flash();
    }

    void Remove(ActivityItem item) { Items.Remove(item); Toasts.Remove(item); }

    [RelayCommand] void Dismiss(ActivityItem item) => Toasts.Remove(item);

    public void MarkRead()
    {
        foreach (var i in Items) i.IsUnread = false;
        Unread = 0;
        Save();
    }

    [RelayCommand]
    void Clear()
    {
        Items.Clear();
        Toasts.Clear();
        Unread = 0;
        Save();
    }

    /// When Booth isn't the window in front, its taskbar button flashes until it is.
    static void Flash()
    {
        if (!OperatingSystem.IsWindows()) return;
        if (Avalonia.Application.Current?.ApplicationLifetime is not IClassicDesktopStyleApplicationLifetime { MainWindow: { } w } || w.IsActive) return;
        if (w.TryGetPlatformHandle()?.Handle is not { } h) return;
        var info = new FlashInfo { Size = (uint)Marshal.SizeOf<FlashInfo>(), Window = h, Flags = 3 | 12, Count = 0, Timeout = 0 };   // all, until in front
        FlashWindowEx(ref info);
    }

    [StructLayout(LayoutKind.Sequential)]
    struct FlashInfo { public uint Size; public IntPtr Window; public uint Flags; public uint Count; public uint Timeout; }

    [DllImport("user32.dll")]
    static extern bool FlashWindowEx(ref FlashInfo info);

    // ---------- kept between runs ----------

    sealed record Stored(ActivityKind Kind, string Title, string Detail, DateTime At, string? Path, double Seconds, bool Unread);

    void Load()
    {
        try
        {
            if (!File.Exists(file)) return;
            var list = JsonSerializer.Deserialize<List<Stored>>(File.ReadAllText(file)) ?? [];
            foreach (var s in list.Take(Keep))
                Items.Add(new ActivityItem { Kind = s.Kind, Title = s.Title, Detail = s.Detail, At = s.At, Path = s.Path, Seconds = s.Seconds, IsUnread = s.Unread });
            Unread = Items.Count(i => i.IsUnread);
        }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { }
    }

    void Save()
    {
        try
        {
            Directory.CreateDirectory(System.IO.Path.GetDirectoryName(file)!);
            File.WriteAllText(file, JsonSerializer.Serialize(Items.Select(i => new Stored(i.Kind, i.Title, i.Detail, i.At, i.Path, i.Seconds, i.IsUnread)).ToList()));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}
