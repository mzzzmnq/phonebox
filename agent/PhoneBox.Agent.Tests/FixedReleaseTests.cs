using System.Text.Json;
using PhoneBox.Agent;
using Xunit;

public class FixedReleaseTests
{
    [Theory]
    [InlineData("{}")]
    [InlineData("{\"auto\":true,\"repo\":\"ersinkoc/phonebox\"}")]
    [InlineData("{\"auto\":false}")]
    public void CannotTurnOnUpdates(string json)
    {
        var config = JsonSerializer.Deserialize<UpdateConfig>(json, JsonSerializerOptions.Web)!;
        Assert.False(config.Auto);
        Assert.Contains("\"auto\":false", JsonSerializer.Serialize(config, JsonSerializerOptions.Web));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void ReportsLocalVersionsOnly(bool android)
    {
        var s = FixedRelease.Status(android);
        Assert.Null(s.Latest);
        Assert.Null(s.ReleaseUrl);
        Assert.Null(s.LastCheck);
        Assert.False(s.AgentUpdate);
        Assert.False(s.AppUpdate);
        Assert.Equal("idle", s.State);
        if (!android) Assert.Null(s.AppVersion);
        Assert.EndsWith("/v0.11.6/PhoneBox-0.11.6.apk", FixedRelease.AndroidDownload);
    }
}
