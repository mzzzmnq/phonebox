using PhoneBox.Agent;
using Xunit;

public sealed class PanelSampleTests
{
    [Fact]
    public void NextSamplePrecedesTheStreamAndNeverRunsInABurst()
    {
        for (var ms = 0; ms < 1000; ++ms)
        {
            int delay = SystemMonitor.SampleDelayMs(ms);
            Assert.InRange(delay, 500, 1499);
            Assert.Equal(750, (ms + delay) % 1000);
        }
    }

    [Fact]
    public void RepeatedCollectionAndSchedulingDelaysDoNotAccumulate()
    {
        var time = 750;
        for (int i = 1; i <= 3600; i++)
        {
            time += i % 41;
            time += SystemMonitor.SampleDelayMs(time % 1000);
            time += i % 17;
            Assert.InRange(time, i * 1000 + 750, i * 1000 + 766);
        }
    }
}
