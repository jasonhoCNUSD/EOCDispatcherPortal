using Microsoft.AspNetCore.Hosting;
using System.Text.RegularExpressions;
using EOCDispatcherPortal.Web.Data;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;

namespace EOCDispatcherPortal.IntegrationTests;

/// <summary>The real web app, in memory, with its own throwaway SQLite file and a clock the tests can move.</summary>
public sealed class EocApp : WebApplicationFactory<Program>
{
    private readonly string _dbFile = Path.Combine(Path.GetTempPath(), $"eoc-test-{Guid.NewGuid():N}.db");
    public TestClock Clock { get; } = new(new DateTimeOffset(2026, 12, 8, 18, 0, 0, TimeSpan.Zero));

    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        builder.UseEnvironment("Development");
        builder.UseSetting("Eoc:DatabasePath", _dbFile);
        builder.ConfigureServices(s => s.AddSingleton<TimeProvider>(Clock));
    }

    public HttpClient NewBrowser() => CreateClient(new WebApplicationFactoryClientOptions { AllowAutoRedirect = false });

    public T Query<T>(Func<EocDbContext, T> q)
    {
        using var scope = Services.CreateScope();
        return q(scope.ServiceProvider.GetRequiredService<EocDbContext>());
    }

    public static async Task<string> TokenAsync(HttpClient c, string url)
    {
        var html = await c.GetStringAsync(url);
        return Regex.Match(html, "name=\"__RequestVerificationToken\"[^>]*value=\"([^\"]+)\"").Groups[1].Value;
    }

    /// <summary>Sets up a dispatcher on this browser (name, seat, zones), as the setup page does.</summary>
    public static async Task<HttpResponseMessage> SetupAsync(HttpClient c, string name, int seat, params int[] zones)
    {
        var token = await TokenAsync(c, "/Dispatch/Setup");
        var f = new List<KeyValuePair<string, string>> { new("Name", name), new("Seat", seat.ToString()), new("__RequestVerificationToken", token) };
        f.AddRange(zones.Select(z => new KeyValuePair<string, string>("Zones", z.ToString())));
        return await c.PostAsync("/Dispatch/Setup", new FormUrlEncodedContent(f));
    }

    public static async Task<HttpResponseMessage> SubmitAsync(HttpClient c, params (string Field, string Value)[] answers)
    {
        var token = await TokenAsync(c, "/");
        var f = answers.Select(a => new KeyValuePair<string, string>("Input." + a.Field, a.Value)).ToList();
        f.Add(new("__RequestVerificationToken", token));
        return await c.PostAsync("/", new FormUrlEncodedContent(f));
    }

    protected override void Dispose(bool disposing)
    {
        base.Dispose(disposing);
        foreach (var f in new[] { _dbFile, _dbFile + "-shm", _dbFile + "-wal" })
            try { File.Delete(f); } catch (IOException) { /* a pooled connection may still hold it; the temp folder cleans up */ }
    }
}

public sealed class TestClock(DateTimeOffset start) : TimeProvider
{
    private DateTimeOffset _now = start;
    public override DateTimeOffset GetUtcNow() => _now;
    public override TimeZoneInfo LocalTimeZone => TimeZoneInfo.Utc;
    public void Advance(TimeSpan by) => _now += by;
}
