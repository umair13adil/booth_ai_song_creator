using Booth.Core.Model;

namespace Booth.App;

// "Break down a track": its own screen and view model, like Quick Vocal. The rest of the app only opens it and takes the
// song it makes.
public sealed partial class MainViewModel
{
    public BreakdownViewModel Breakdown { get; private set; } = null!;
    public bool IsBreakdown => Screen == Screen.Breakdown;

    void InitBreakdown()
    {
        Breakdown = new BreakdownViewModel(this);
        PropertyChanging += (_, e) => { if (e.PropertyName == nameof(Screen) && IsBreakdown) Breakdown.Stop(); };
        PropertyChanged += (_, e) => { if (e.PropertyName == nameof(Screen)) OnPropertyChanged(nameof(IsBreakdown)); };
    }

    void ShowBreakdown()
    {
        if (IsBusy) return;
        FlushLyrics();
        StopAll();
        Song = null;
        Breakdown.Open();
        Screen = Screen.Breakdown;
    }

    /// The instrumental the breakdown made goes on in the studio, as a song of its own.
    internal void ShowFromBreakdown(Song made)
    {
        StopAll();
        Steps.Clear();
        Transcript.Clear();
        RefreshSongs();
        Song = made;
        Screen = Screen.Studio;
        Dirty = made.NeedsRender;
        LastSummary = Producer.LastSummary;
    }

    /// A track dropped on the window while the breakdown screen is open.
    public bool TakesTrackDrops => IsBreakdown && Breakdown.CanUse && !HasSheet && !IsConfirmSheet;
}
