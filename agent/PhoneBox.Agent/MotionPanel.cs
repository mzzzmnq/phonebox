namespace PhoneBox.Agent;

// The first Motion APK already has this revision in main.js. It uses the tablet's local
// video when this exact identifier arrives. No media, host identity or pairing data is shared.
internal static class MotionPanel
{
    internal const long Revision = 699299829804828391L;
    internal static readonly byte[] TransparentPixel =
        Convert.FromBase64String("R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7");

    // The 0.10.20 client sends a version, not its package name. This is a presentation
    // preference for an opt-in build only. Never use this header to grant access.
    internal static bool AppliesTo(string appVersion)
    {
#if PHONEBOX_MOTION
        return appVersion == "0.10.20";
#else
        return false;
#endif
    }

    internal static void Style(DisplayConfig copy)
    {
        copy.Wallpaper = new WallpaperConfig { Dim = 23, Blur = 0 };
        copy.WidgetFill = 60;
        var surface = copy.Appearance?.Clone() ?? new AppearanceConfig();
        surface.Style = "flat";
        surface.Radius = 18;
        surface.Border = true;
        surface.Shadow = false;
        copy.Appearance = surface;
    }

    internal static AppearanceConfig? Card(WidgetConfig widget)
    {
        int fill = widget.Type switch { "clock" => 20, "media" => 52, "stat" => 67, _ => -1 };
        if (fill < 0) return widget.Appearance;
        var card = widget.Appearance?.Clone() ?? new AppearanceConfig();
        card.UseGlobalFill = false;
        card.WidgetFill = fill;
        return card;
    }
}
