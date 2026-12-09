using Microsoft.Playwright;

namespace EOCDispatcherPortal.E2E;

public class AdminTests(AppServer app) : IClassFixture<AppServer>
{
    private async Task<IPage> EnterAdminAsync(string name, string startPath = "/Admin")
    {
        var ctx = await app.Browser.NewContextAsync(new BrowserNewContextOptions { ViewportSize = new ViewportSize { Width = 1100, Height = 800 } });
        var page = await ctx.NewPageAsync();
        await page.GotoAsync(app.BaseUrl + startPath);
        await page.FillAsync("#Name", name);
        await page.ClickAsync("button[type=submit]");
        return page;
    }

    private static ILocatorAssertions Expect(ILocator l) => Assertions.Expect(l);

    [Fact(DisplayName = "Admin: the admin pages ask for a name first, and show it in the header afterwards")]
    public async Task Admin_AsksForName()
    {
        var ctx = await app.Browser.NewContextAsync();
        var page = await ctx.NewPageAsync();
        await page.GotoAsync(app.BaseUrl + "/Admin/Sites");
        await Shots.CaptureAsync(page, this, "Going straight to an admin address shows a prompt for your name instead of the page.");
        await Expect(page.Locator("#Name")).ToBeVisibleAsync();

        await page.FillAsync("#Name", "Riley Admin");
        await page.ClickAsync("button[type=submit]");
        await page.WaitForURLAsync("**/Admin/Sites");
        await Shots.CaptureAsync(page, this, "After typing a name you land on the page you asked for, with your name in the header.");
        await Expect(page.Locator(".who")).ToContainTextAsync("Riley Admin");
        await Expect(page.Locator("#menu-button")).ToHaveCountAsync(0);
    }

    [Fact(DisplayName = "Admin schools: a renamed and moved school shows up that way on a dispatcher's form")]
    public async Task Admin_RenameAndMoveSchool()
    {
        var admin = await EnterAdminAsync("Riley Admin", "/Admin/Sites");
        var row = admin.Locator("form.site-edit", new() { Has = admin.Locator("input[name=name][value='Garretson']") });
        await row.Locator("input[name=name]").FillAsync("Garretson Elementary");
        await row.Locator("select[name=zone]").SelectOptionAsync("4");
        await Shots.CaptureAsync(admin, this, "Garretson is renamed to Garretson Elementary and moved to Zone 4 in the school list.");
        await row.Locator("button").ClickAsync();
        await Expect(admin.Locator(".notice-ok")).ToContainTextAsync("Saved Garretson Elementary");

        var zone4 = await app.NewDispatcherPageAsync("Zone Four", 4, 4);
        var options = await zone4.Locator("#SiteId option").AllInnerTextsAsync();
        Assert.Contains("Garretson Elementary", options);
        var zone1 = await app.NewDispatcherPageAsync("Zone One", 1, 1);
        Assert.DoesNotContain("Garretson Elementary", await zone1.Locator("#SiteId option").AllInnerTextsAsync());

        await admin.GotoAsync(app.BaseUrl + "/Admin/Audit");
        await Shots.CaptureAsync(admin, this, "The audit trail shows who renamed and moved the school.");
        await Expect(admin.Locator(".audit-table")).ToContainTextAsync("Riley Admin");
        await Expect(admin.Locator(".audit-table")).ToContainTextAsync("moved from Zone 1 to Zone 4");
    }

    [Fact(DisplayName = "Admin incidents: Export / print opens a report of the incident that prints without the buttons")]
    public async Task Admin_ExportIncidentReport()
    {
        var dispatcher = await app.NewDispatcherPageAsync("Erin", 5, 5);
        await dispatcher.SelectOptionAsync("#SiteId", new SelectOptionValue { Label = "Harada" });
        await dispatcher.FillAsync("#DispatchNotes", "Gym roof leaking");
        await dispatcher.ClickAsync("button[type=submit]");
        await Expect(dispatcher.Locator(".notice-ok")).ToContainTextAsync("Harada");

        var admin = await EnterAdminAsync("Riley Admin", "/Admin/Incidents");
        var report = await admin.RunAndWaitForPopupAsync(() => admin.Locator(".incident-card").First.GetByText("Export / print").ClickAsync());
        await report.WaitForLoadStateAsync();
        await Expect(report.Locator(".report-site", new() { HasText = "Harada" })).ToContainTextAsync("Gym roof leaking");
        await Shots.CaptureAsync(report, this, "The incident report: zones in order, each school with every report oldest first, and a Print or save as PDF button.");
        await Expect(report.Locator(".report-toolbar")).ToBeVisibleAsync();

        await report.EmulateMediaAsync(new() { Media = Media.Print });
        await Expect(report.Locator(".report-toolbar")).ToBeHiddenAsync();
        var pdf = await report.PdfAsync(new() { Format = "Letter" });
        Assert.True(pdf.Length > 1000 && System.Text.Encoding.ASCII.GetString(pdf, 0, 4) == "%PDF", "A PDF should be produced from the report page.");
    }

    [Fact(DisplayName = "Admin incidents: closing an incident from the admin pages, then reopening it")]
    public async Task Admin_CloseAndReopenIncident()
    {
        var dispatcher = await app.NewDispatcherPageAsync("Dana", 5, 5);
        await dispatcher.SelectOptionAsync("#SiteId", new SelectOptionValue { Label = "Rondo" });
        await dispatcher.ClickAsync("button[type=submit]");
        await Expect(dispatcher.Locator(".notice-ok")).ToContainTextAsync("Rondo");

        var admin = await EnterAdminAsync("Riley Admin", "/Admin/Incidents");
        var card = admin.Locator(".incident-card").First;
        await card.Locator("input[name=name]").FillAsync("Windstorm - test");     // no date first: the page will not send it
        Assert.False(await card.Locator("input[name=name]").EvaluateAsync<bool>("e => e.checkValidity()"));
        await card.Locator("input[name=name]").FillAsync("2026-12-08 Windstorm - test");
        await card.Locator(".incident-rename button").ClickAsync();
        await Expect(admin.Locator(".notice-ok")).ToContainTextAsync("Renamed to 2026-12-08 Windstorm - test");

        await admin.Locator(".incident-card").First.Locator("button", new() { HasText = "Close incident" }).ClickAsync();
        await Shots.CaptureAsync(admin, this, "The incident has been renamed and closed; a Reopen button is now offered.");
        await Expect(admin.Locator(".incident-card").First).ToContainTextAsync("Closed");
        await admin.Locator(".incident-card").First.Locator("button", new() { HasText = "Reopen" }).ClickAsync();
        await Expect(admin.Locator(".incident-card").First).ToContainTextAsync("Open");
        await Expect(admin.Locator(".incident-card").First.Locator("button", new() { HasText = "Close incident" })).ToBeVisibleAsync();
    }
}
