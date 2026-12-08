using System.Runtime.CompilerServices;
using Microsoft.Playwright;

namespace EOCDispatcherPortal.E2E;

/// <summary>
/// Saves a screenshot, with a plain-English caption, for the HTML test report (_framework/scripts/New-TestReport.ps1).
/// <para>
/// Call it at the moments a person reading the report would want to SEE, and call it BEFORE the
/// assertion that checks that moment -- so if the assertion fails, the report still shows what the
/// browser was actually displaying. One test may capture several times; the report shows them in order.
/// </para>
/// <para>
/// Does nothing unless the TEST_SHOTS_DIR environment variable is set (the report script sets it), so
/// running tests from Visual Studio or a plain <c>dotnet test</c> never litters the repo.
/// The test is identified as "FullClassName.MethodName" -- the same key the report matches on.
/// </para>
/// </summary>
public static class Shots
{
    public const string DirEnvVar = "TEST_SHOTS_DIR";

    private static readonly Dictionary<string, int> Counts = new();

    /// <param name="caption">One plain-English sentence: what the reader should notice in the picture.</param>
    public static async Task CaptureAsync(IPage page, object test, string caption, [CallerMemberName] string method = "")
    {
        var dir = Environment.GetEnvironmentVariable(DirEnvVar);
        if (string.IsNullOrWhiteSpace(dir)) return;

        var key = $"{test.GetType().FullName}.{method}";
        int n;
        lock (Counts) { Counts[key] = n = Counts.GetValueOrDefault(key) + 1; }

        Directory.CreateDirectory(dir);
        var stem = Path.Combine(dir, $"{key}__{n:00}");
        await page.ScreenshotAsync(new PageScreenshotOptions { Path = stem + ".jpg", Type = ScreenshotType.Jpeg, Quality = 70 });
        await File.WriteAllTextAsync(stem + ".txt", caption);
    }
}
