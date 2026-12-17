namespace PhoneBox.Agent;

/// <summary>Read-only version information for the fixed build. No hosted UpdateService or APK proxy.</summary>
internal static class FixedRelease
{
    internal const string AndroidVersion = "0.11.6";
    internal const string AndroidDownload =
        $"https://github.com/ersinkoc/phonebox/releases/download/v{AndroidVersion}/PhoneBox-{AndroidVersion}.apk";

    internal static UpdateStatus Status(bool android) =>
        new(AppPaths.Version, android ? UpdateService.AppVersion : null, null, null,
            false, false, null, "idle", null);

    internal static void Map(WebApplication app)
    {
        app.MapGet("/api/update", (HttpRequest request) => Results.Json(new
        {
            status = Status(!RequestGate.IsIosApp(request.Headers)),
            auto = false, installed = UpdateService.RunningInstalled, pinned = true,
            androidVersion = AndroidVersion,
        }));

        // A settings tab left open during migration may still call the former update actions.
        static IResult Disabled() => Results.Json(new { error = "Updates are disabled in this fixed build." },
            statusCode: StatusCodes.Status403Forbidden);
        app.MapPost("/api/phone/install", Disabled);
        app.MapPost("/api/update/check", Disabled);
        app.MapPost("/api/update/apply", Disabled);
        app.MapGet("/api/update/changelog", Disabled);
        app.MapGet("/api/app/apk", () => Results.NotFound());
    }
}
