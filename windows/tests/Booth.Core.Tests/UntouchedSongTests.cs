using Booth.Core.Model;
using Booth.Core.Music;
using Booth.Core.FLStudio;
using Xunit;

namespace Booth.Core.Tests;

/// Opening a way to start makes a song. Going back without doing anything removes it again, so this must never match a song with work in it.
public sealed class UntouchedSongTests : IDisposable
{
    readonly string root = Path.Combine(Path.GetTempPath(), "booth-untouched-" + Guid.NewGuid());
    public void Dispose() { if (Directory.Exists(root)) Directory.Delete(root, true); }

    Song Started(string title = "", string vibe = "") =>
        new Producer(new FlStudioEngine(new FlStudioInstall(), new FlKit()), root).StartGuided(title, vibe, Genre.Lofi, GuideSource.Raw);

    [Fact]
    public void ASongJustOpenedIsUntouched() => Assert.True(Library.IsUntouched(Started(), root));

    [Fact]
    public void ANamedOrDescribedSongIsKept()
    {
        Assert.False(Library.IsUntouched(Started(title: "Rain"), root));
        Assert.False(Library.IsUntouched(Started(vibe: "slow and warm"), root));
        var renamed = Started();
        Library.Rename(renamed, "Monsoon");
        Assert.False(Library.IsUntouched(renamed, root));
    }

    [Fact]
    public void ASongWithWordsOrATakeIsKept()
    {
        var words = Started();
        words.Lyrics = "first line";
        Assert.False(Library.IsUntouched(words, root));
        var sung = Started();
        sung.Takes.Add(new Take { Number = 1 });
        Assert.False(Library.IsUntouched(sung, root));
    }

    [Fact]
    public void AnyFileInTheFolderKeepsIt()
    {
        var s = Started();
        Directory.CreateDirectory(Path.Combine(s.Folder, "Takes"));
        Assert.True(Library.IsUntouched(s, root));
        File.WriteAllText(Path.Combine(s.Folder, "Takes", "take.wav"), "x");
        Assert.False(Library.IsUntouched(s, root));
    }

    [Fact]
    public void ASongOutsideTheLibraryIsLeftAlone() => Assert.False(Library.IsUntouched(Started(), Path.Combine(root, "elsewhere")));
}
