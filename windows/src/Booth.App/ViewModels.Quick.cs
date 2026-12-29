using Booth.Core.Model;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

// Quick Vocal: a beat and a voice, nothing to install.
public sealed partial class MainViewModel
{
    public QuickVocalViewModel Quick { get; }
    public bool IsQuick => Screen == Screen.Quick;

    /// Booth has looked for the studio program at least once.
    [ObservableProperty] bool engineChecked;
    partial void OnEngineCheckedChanged(bool value) => RaiseTiles();

    [RelayCommand] void OpenQuick() => ShowQuick(null);

    void ShowQuick(Song? s)
    {
        if (IsBusy) return;
        FlushLyrics();
        StopAll();
        Song = null;
        Quick.Open(s);
        Screen = Screen.Quick;
    }

    /// The setup assistant's shortcut: no studio program, no AI, straight to a beat.
    internal void StartInQuick() => OpenQuick();

    internal void ShowNewSongs() => RefreshSongs();

    /// A quick song goes on in the studio, as a song of its own.
    internal void ShowFromQuick(Song made)
    {
        StopAll();
        Steps.Clear();
        Transcript.Clear();
        RefreshSongs();
        Song = made;
        Screen = Screen.Studio;
        Dirty = made.NeedsRender;
        LastSummary = "Your beat and your voice are in the studio. Press play to hear them. To add chords or a band, use “Redo a step” at the top.";
    }

    /// A beat dropped on the window, or picked on the start screen.
    public async Task DropBeat(string path)
    {
        if (!IsQuick) { if (!IsStart) return; ShowQuick(null); }
        if (IsQuick) await Quick.UseBeat(path);
    }
    public bool TakesDrops => !Setup.IsOpen && !Tours.IsOpen && !HasSheet && !IsConfirmSheet && (IsQuick ? Quick.CanUse : IsStart && ShowsTiles && !IsBusy);
}
