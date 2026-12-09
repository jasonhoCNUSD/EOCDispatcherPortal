using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using Microsoft.Playwright;

namespace EOCDispatcherPortal.E2E;

/// <summary>Starts the real web app on a free local port with a throwaway database, and a real browser to drive it.</summary>
public sealed class AppServer : IAsyncLifetime
{
    private Process? _proc;
    private string _dbFile = "";
    private IPlaywright? _pw;
    public IBrowser Browser { get; private set; } = null!;
    public string BaseUrl { get; private set; } = "";

    public async Task InitializeAsync()
    {
        var webDir = FindWebProjectDir();
        var dll = Directory.GetFiles(Path.Combine(webDir, "bin"), "EOCDispatcherPortal.Web.dll", SearchOption.AllDirectories)
            .OrderByDescending(File.GetLastWriteTimeUtc).First();
        var port = FreePort();
        BaseUrl = $"http://127.0.0.1:{port}";
        _dbFile = Path.Combine(Path.GetTempPath(), $"eoc-e2e-{Guid.NewGuid():N}.db");

        var psi = new ProcessStartInfo("dotnet", $"\"{dll}\" --urls {BaseUrl}")
        {
            WorkingDirectory = webDir, UseShellExecute = false, RedirectStandardOutput = true, RedirectStandardError = true,
        };
        psi.Environment["ASPNETCORE_ENVIRONMENT"] = "Development";
        psi.Environment["Eoc__DatabasePath"] = _dbFile;
        psi.Environment["Serilog__WriteTo__1__Args__path"] = Path.Combine(Path.GetTempPath(), "eoc-e2e-.log");
        _proc = Process.Start(psi)!;
        _proc.OutputDataReceived += (_, _) => { }; _proc.ErrorDataReceived += (_, _) => { };
        _proc.BeginOutputReadLine(); _proc.BeginErrorReadLine();

        using var http = new HttpClient();
        for (var i = 0; i < 60; i++)
        {
            try { if ((await http.GetAsync(BaseUrl + "/health")).IsSuccessStatusCode) break; } catch (HttpRequestException) { }
            if (_proc.HasExited) throw new InvalidOperationException("The web app exited while starting.");
            await Task.Delay(500);
        }

        _pw = await Playwright.CreateAsync();
        // Uses the Microsoft Edge that comes with Windows, so no browser download is needed (the EOC PCs may be offline).
        var channel = Environment.GetEnvironmentVariable("E2E_BROWSER_CHANNEL") ?? "msedge";
        Browser = await _pw.Chromium.LaunchAsync(new BrowserTypeLaunchOptions { Headless = true, Channel = channel });
    }

    public async Task DisposeAsync()
    {
        if (Browser is not null) await Browser.CloseAsync();
        _pw?.Dispose();
        if (_proc is { HasExited: false }) { _proc.Kill(entireProcessTree: true); await _proc.WaitForExitAsync(); }
        foreach (var f in new[] { _dbFile, _dbFile + "-shm", _dbFile + "-wal" })
            try { File.Delete(f); } catch (IOException) { }
    }

    public async Task<IPage> NewDispatcherPageAsync(string name = "Pat Lee", int seat = 2, params int[] zones)
    {
        var ctx = await Browser.NewContextAsync(new BrowserNewContextOptions { ViewportSize = new ViewportSize { Width = 1100, Height = 800 } });
        var page = await ctx.NewPageAsync();
        await page.GotoAsync(BaseUrl + "/Dispatch/Setup");
        await page.FillAsync("#Name", name);
        await page.SelectOptionAsync("#Seat", seat.ToString());
        if (zones.Length > 0)
        {
            var wanted = zones.ToList();
            foreach (var box in await page.Locator("#zones input").AllAsync()) await box.SetCheckedAsync(wanted.Contains(int.Parse((await box.GetAttributeAsync("value"))!)));
        }
        await page.ClickAsync("button[type=submit]");
        await page.WaitForURLAsync(BaseUrl + "/");
        return page;
    }

    private static int FreePort()
    {
        var l = new TcpListener(IPAddress.Loopback, 0);
        l.Start();
        var p = ((IPEndPoint)l.LocalEndpoint).Port;
        l.Stop();
        return p;
    }

    private static string FindWebProjectDir()
    {
        for (var d = new DirectoryInfo(AppContext.BaseDirectory); d is not null; d = d.Parent)
        {
            var candidate = Path.Combine(d.FullName, "EOCDispatcherPortal.Web");
            if (File.Exists(Path.Combine(candidate, "EOCDispatcherPortal.Web.csproj"))) return candidate;
        }
        throw new DirectoryNotFoundException("Could not find the EOCDispatcherPortal.Web folder.");
    }
}
