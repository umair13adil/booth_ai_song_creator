using Booth.Core.Model;

namespace Booth.Core;

/// "Live on the mic": what was sung through the voice changer, beside the tuned vocals.
public sealed partial class Producer
{
    public string LiveFolder => Path.Combine(LibraryRoot, "Tuned vocals", "Live takes");

    /// Two new files for a take: the voice as it was heard, and as it was sung.
    public (string Changed, string Plain) NextLiveTake(string sound)
    {
        Directory.CreateDirectory(LiveFolder);
        for (var n = 1; ; n++)
        {
            var changed = Path.Combine(LiveFolder, $"Take {n} {Library.FileName(sound)}.wav");
            var plain = Path.Combine(LiveFolder, $"Take {n} as sung.wav");
            if (!File.Exists(plain) && Directory.GetFiles(LiveFolder, $"Take {n} *.wav").Length == 0) return (changed, plain);
        }
    }
}
