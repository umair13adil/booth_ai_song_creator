using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

// Exports and notifications: two pages of their own, open from the start screen and from the bell anywhere.
public sealed partial class MainViewModel
{
    public ActivityCenter Activity { get; private set; } = null!;
    public ExportsViewModel Exports { get; private set; } = null!;
    public bool IsExports => Screen == Screen.Exports;
    public bool IsNotifications => Screen == Screen.Notifications;
    Screen backTo = Screen.Start;

    void InitExports()
    {
        Activity = new ActivityCenter(this);
        Exports = new ExportsViewModel(this);
        PropertyChanged += (_, e) =>
        {
            if (e.PropertyName != nameof(Screen)) return;
            OnPropertyChanged(nameof(IsExports));
            OnPropertyChanged(nameof(IsNotifications));
        };
        PropertyChanging += (_, e) => { if (e.PropertyName == nameof(Screen) && IsExports) Exports.StopPlaying(); };
    }

    [RelayCommand]
    async Task OpenExports()
    {
        if (!IsExports && !IsNotifications) backTo = Screen;
        Screen = Screen.Exports;
        await Exports.OpenAsync();
    }

    [RelayCommand]
    void OpenNotifications()
    {
        if (!IsExports && !IsNotifications) backTo = Screen;
        Screen = Screen.Notifications;
        Activity.MarkRead();
    }

    /// Back to wherever the page was opened from.
    [RelayCommand] void CloseExtraPage() => Screen = backTo is Screen.Exports or Screen.Notifications ? Screen.Start : backTo;

    /// From Exports: the lyric book on the start screen, with those words open.
    internal void ShowStartLyric(LyricItem l)
    {
        Screen = Screen.Start;
        LyricsTab = true;
        OpenLyricCommand.Execute(l);
    }
}
