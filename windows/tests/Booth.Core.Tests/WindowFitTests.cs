using Avalonia;
using Booth.App;
using Xunit;

namespace Booth.Core.Tests;

public sealed class WindowFitTests
{
    static readonly Size Want = new(1440, 920), Min = new(1100, 720), Frame = new(16, 39);

    // A 1920x1080 screen with a 40-pixel taskbar, at each Windows display scaling.
    [Theory]
    [InlineData(1.0, 1440, 920)]
    [InlineData(1.25, 1440, 793)]
    [InlineData(1.5, 1264, 654)]
    public void TheWindowFitsAFullHdScreen(double scale, double width, double height)
    {
        var area = new Size(1920 / scale, 1040 / scale);
        var (size, min) = WindowFit.For(Want, Min, area, Frame);
        Assert.Equal(width, size.Width, 0);
        Assert.Equal(height, size.Height, 0);
        Assert.True(size.Width + Frame.Width <= area.Width && size.Height + Frame.Height <= area.Height);
        // A minimum bigger than the screen would push the window back off it.
        Assert.True(min.Width <= size.Width && min.Height <= size.Height);
    }

    [Fact]
    public void ItSitsInTheMiddleOfTheFreePartOfTheScreen()
    {
        Assert.Equal(new PixelPoint(-1860, 5), WindowFit.Middle(new PixelRect(-1920, 0, 1920, 1040), new PixelSize(1800, 1030)));
        Assert.Equal(new PixelPoint(0, 40), WindowFit.Middle(new PixelRect(0, 40, 1000, 700), new PixelSize(1200, 800)));   // never above or left of it
    }

    [Theory]
    [InlineData(900, 550, 210)]
    [InlineData(623.5, 550, 73)]
    [InlineData(480, 550, 60)]
    public void ThePitchLaneTakesTheSpaceThatIsLeft(double room, double others, double height) =>
        Assert.Equal(height, WindowFit.Lane(room, others));
}
