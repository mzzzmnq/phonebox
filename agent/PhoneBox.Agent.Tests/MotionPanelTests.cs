using System.Text.Json;
using PhoneBox.Agent;
using Xunit;

namespace PhoneBox.Agent.Tests;

public class MotionPanelTests
{
    [Fact]
    public void TabletUsesLocalMediaWithoutChangingTheHostProfile()
    {
        var config = new AgentConfig
        {
            Display = new() { Appearance = new() { Radius = 6, Font = "mono" } },
            Pages = [new PageConfig { Id = "home", Widgets = [
                new() { Type = "clock" }, new() { Type = "media" },
                new() { Type = "stat", Appearance = new() { WidgetFill = 82, FontScale = 116 } }
            ] }]
        };
        var opts = new JsonSerializerOptions(JsonSerializerDefaults.Web);
        var before = JsonSerializer.Serialize(config, opts);
        var screen = JsonSerializer.SerializeToElement(config.ToPublic(motion: true), opts);
        Assert.Equal("699299829804828391", screen.GetProperty("wallpaperRev").GetString());
        var display = screen.GetProperty("display");
        Assert.Equal(23, display.GetProperty("wallpaper").GetProperty("dim").GetInt32());
        Assert.Equal("mono", display.GetProperty("appearance").GetProperty("font").GetString());
        var cards = screen.GetProperty("pages")[0].GetProperty("widgets");
        Assert.Equal(new[] { 20, 52, 67 }, cards.EnumerateArray().Select(x =>
            x.GetProperty("appearance").GetProperty("widgetFill").GetInt32()).ToArray());
        Assert.Equal(116, cards[2].GetProperty("appearance").GetProperty("fontScale").GetInt32());
        Assert.Equal(before, JsonSerializer.Serialize(config, opts));
        var desktop = JsonSerializer.SerializeToElement(config.ToPublic(wallpaperRev: 42), opts);
        Assert.Equal("42", desktop.GetProperty("wallpaperRev").GetString());
        Assert.False(MotionPanel.AppliesTo(""));
        Assert.False(MotionPanel.AppliesTo("0.11.6"));
    }
}
