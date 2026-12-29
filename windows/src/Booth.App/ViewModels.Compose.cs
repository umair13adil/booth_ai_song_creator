using Booth.Core.Composer;
using Booth.Core.Model;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

// Compose first: the composer screen, and where a composed song goes next.
public sealed partial class MainViewModel
{
    ComposerViewModel? composer;
    public ComposerViewModel Composer => composer ??= new ComposerViewModel(this);
    public bool IsCompose => Screen == Screen.Compose;

    [RelayCommand] void OpenComposer() => ShowComposer();

    void ShowComposer()
    {
        if (IsBusy) return;
        FlushLyrics();
        StopAll();
        Song = null;
        Composer.Open();
        Screen = Screen.Compose;
    }

    /// Sing on it now: the composed instrumental becomes a Quick Vocal beat, at the tempo it was composed at.
    internal async Task SingOnComposedAsync(string beat, Composition c)
    {
        ShowQuick(null);
        if (!IsQuick) return;
        await Quick.UseBeat(beat);
        if (Quick.Song is null) return;
        Quick.Bpm = c.Bpm;
        LastSummary = "Your composed song is the beat. Put headphones on and sing.";
    }

    /// Take it to the studio: an ordinary Booth song with the composed band already built, ready to record on.
    internal async Task StudioFromComposedAsync(Composition c)
    {
        Song? made = null;
        await Run("Setting up the studio", async ct => made = await Producer.StartComposedAsync(c, ct));
        RefreshSongs();
        if (made is null) return;
        Steps.Clear();
        Transcript.Clear();
        Song = made;
        LastSummary = Producer.LastSummary;
        Screen = Screen.Record;
    }
}
