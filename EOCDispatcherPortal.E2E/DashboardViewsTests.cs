using Microsoft.Playwright;

namespace EOCDispatcherPortal.E2E;

/// <summary>Tabs, compact and detailed views, full screen and the pop-out windows on the dashboard.</summary>
public class DashboardViewsTests(AppServer app) : IClassFixture<AppServer>
{
    private static ILocatorAssertions Expect(ILocator l) => Assertions.Expect(l);

    private async Task ReportAsync(IPage form, string school, params (string Field, string Value)[] answers)
    {
        await form.GotoAsync(app.BaseUrl + "/");
        await form.SelectOptionAsync("#SiteId", new SelectOptionValue { Label = school });
        foreach (var (field, value) in answers)
            await form.Locator($"input[name='Input.{field}'][value='{value}']").Locator("xpath=..").ClickAsync();
        await form.ClickAsync("button[type=submit]");
        await Expect(form.Locator(".notice-ok")).ToContainTextAsync(school);
    }

    private static async Task AssignAsync(IPage dash, string school, string team)
    {
        var row = dash.Locator(".site-row", new() { HasText = school });
        await row.Locator(".row-summary").ClickAsync();
        await row.Locator("[data-action=triage]").ClickAsync();
        await row.Locator("select[name=assignedTo]").SelectOptionAsync(team);
        await row.Locator("[data-action=save-triage]").ClickAsync();
        await Expect(dash.Locator(".site-row", new() { HasText = school }).Locator(".row-summary .assign")).ToContainTextAsync(team);
    }

    private async Task<IPage> OpenDashboardAsync(string query = "")
    {
        var page = await (await app.Browser.NewContextAsync(new BrowserNewContextOptions { ViewportSize = new ViewportSize { Width = 1280, Height = 800 } })).NewPageAsync();
        await page.GotoAsync(app.BaseUrl + "/Dashboard" + query);
        await Expect(page.Locator("#conn")).ToHaveTextAsync("live");
        return page;
    }

    [Fact(DisplayName = "Dashboard tabs: clicking a team tab filters the list without reloading the page")]
    public async Task Tabs_FilterInPlace()
    {
        var form = await app.NewDispatcherPageAsync("Tab Tester", 2, 2);
        await ReportAsync(form, "Chavez", ("MajorInjuries", "true"));
        await ReportAsync(form, "CNS");
        await ReportAsync(form, "Jefferson");

        var dash = await OpenDashboardAsync();
        await AssignAsync(dash, "Chavez", "Operations");
        await AssignAsync(dash, "CNS", "Finance");
        await Shots.CaptureAsync(dash, this, "Tabs along the top show All, Unassigned and each team, with counts and a red number for urgent or immediate sites.");
        await Expect(dash.Locator(".tab", new() { HasText = "Operations" }).Locator(".tab-alert")).ToHaveTextAsync("1");

        await dash.EvaluateAsync("window.__stillHere = true");
        // (Other tests in this class report other schools into the same incident, so look at named schools, not totals.)
        ILocator Row(string name) => dash.Locator(".site-row", new() { HasText = name });
        await dash.Locator(".tab", new() { HasText = "Operations" }).ClickAsync();
        await Expect(Row("Chavez")).ToBeVisibleAsync();
        await Expect(Row("CNS")).ToHaveCountAsync(0);
        await Expect(Row("Jefferson")).ToHaveCountAsync(0);
        await Shots.CaptureAsync(dash, this, "The Operations tab is selected and shows only the school assigned to Operations.");
        Assert.True(await dash.EvaluateAsync<bool>("window.__stillHere === true"), "The page should not have reloaded.");
        Assert.Contains("Team=Operations", dash.Url);

        await dash.Locator(".tab", new() { HasText = "Unassigned" }).ClickAsync();
        await Expect(Row("Jefferson")).ToBeVisibleAsync();
        await Expect(Row("Chavez")).ToHaveCountAsync(0);
        await Expect(Row("CNS")).ToHaveCountAsync(0);

        await dash.Locator(".tab", new() { HasText = "All" }).ClickAsync();
        await Expect(Row("Chavez")).ToBeVisibleAsync();
        await Expect(Row("CNS")).ToBeVisibleAsync();
        await Expect(Row("Jefferson")).ToBeVisibleAsync();
    }

    [Fact(DisplayName = "Dashboard views: compact rows hide the details until clicked, and Detailed shows them all")]
    public async Task CompactAndDetailed()
    {
        var form = await app.NewDispatcherPageAsync("View Tester", 3, 3);
        await form.GotoAsync(app.BaseUrl + "/");
        await form.SelectOptionAsync("#SiteId", new SelectOptionValue { Label = "Coronita" });
        await form.FillAsync("#DispatchNotes", "Power is out in the gym");
        await form.ClickAsync("button[type=submit]");
        await Expect(form.Locator(".notice-ok")).ToBeVisibleAsync();

        var dash = await OpenDashboardAsync();
        var row = dash.Locator(".site-row", new() { HasText = "Coronita" });
        await Shots.CaptureAsync(dash, this, "The compact view: one line per school with its status and assignment, and no detail text.");
        await Expect(row.Locator(".row-summary")).ToBeVisibleAsync();
        await Expect(row.GetByText("Power is out in the gym")).ToBeHiddenAsync();

        await row.Locator(".row-summary").ClickAsync();
        await Shots.CaptureAsync(dash, this, "Clicking a line opens it to show the full report, triage and earlier reports.");
        await Expect(row.GetByText("Power is out in the gym")).ToBeVisibleAsync();
        await row.Locator(".row-summary").ClickAsync();
        await Expect(row.GetByText("Power is out in the gym")).ToBeHiddenAsync();

        await dash.Locator(".seg label", new() { HasText = "Detailed" }).ClickAsync();
        await Expect(row.GetByText("Power is out in the gym")).ToBeVisibleAsync();
        await dash.Locator(".seg label", new() { HasText = "Compact" }).ClickAsync();
        await Expect(row.GetByText("Power is out in the gym")).ToBeHiddenAsync();
    }

    [Fact(DisplayName = "Dashboard watchlist: clicking the eye adds a site to the Watchlist tab, and clicking it again removes it")]
    public async Task Watchlist_AddAndRemove()
    {
        var form = await app.NewDispatcherPageAsync("Watch Tester", 3, 3);
        await ReportAsync(form, "Eisenhower");
        await ReportAsync(form, "Anthony");

        var dash = await OpenDashboardAsync();
        ILocator Row(string name) => dash.Locator(".site-row", new() { HasText = name });
        await Shots.CaptureAsync(dash, this, "Each school line has a small eye icon at its right end.");
        await Row("Eisenhower").Locator(".eye").ClickAsync();
        await Expect(Row("Eisenhower").Locator(".eye.on")).ToBeVisibleAsync();

        await dash.Locator(".tab", new() { HasText = "Watchlist" }).ClickAsync();
        await Expect(Row("Eisenhower")).ToBeVisibleAsync();
        await Expect(Row("Anthony")).ToHaveCountAsync(0);
        await Shots.CaptureAsync(dash, this, "The Watchlist tab shows only the school that was watched.");

        await Row("Eisenhower").Locator(".eye").ClickAsync();            // remove it again, right from the watchlist
        await Expect(Row("Eisenhower")).ToHaveCountAsync(0);
        await Expect(dash.Locator(".card", new() { HasText = "Your watchlist is empty" })).ToBeVisibleAsync();
    }

    [Fact(DisplayName = "Dashboard full screen: hides the header so the list gets the whole screen, and can be exited")]
    public async Task FullScreen_HidesHeader()
    {
        var dash = await OpenDashboardAsync();
        await Expect(dash.Locator(".header")).ToBeVisibleAsync();
        await dash.ClickAsync("#fs-button");
        await Shots.CaptureAsync(dash, this, "Full screen: the header and footer are gone; the tabs, filters and list fill the screen.");
        await Expect(dash.Locator(".header")).ToBeHiddenAsync();
        await Expect(dash.Locator(".footer")).ToBeHiddenAsync();
        await Expect(dash.Locator(".tabs")).ToBeVisibleAsync();
        await Expect(dash.Locator("#fs-button")).ToHaveTextAsync("Exit full screen");

        await dash.ClickAsync("#fs-button");
        await Expect(dash.Locator(".header")).ToBeVisibleAsync();
        await Expect(dash.Locator("#fs-button")).ToHaveTextAsync("Full screen");
    }

    [Fact(DisplayName = "Dashboard: the tab and view last used are remembered when the dashboard is opened again")]
    public async Task RemembersLastView()
    {
        var dash = await OpenDashboardAsync();
        await dash.Locator(".tab", new() { HasText = "Logistics" }).ClickAsync();
        await dash.Locator(".seg label", new() { HasText = "Detailed" }).ClickAsync();
        await dash.WaitForURLAsync("**View=detail*");

        await dash.GotoAsync(app.BaseUrl + "/Dashboard");        // as if opened from the desktop shortcut
        await dash.WaitForURLAsync("**Team=Logistics*");
        await Expect(dash.Locator(".tab.active")).ToContainTextAsync("Logistics");
        await Expect(dash.Locator("#rows")).ToHaveAttributeAsync("data-view", "detail");
        await Shots.CaptureAsync(dash, this, "Reopening the dashboard goes back to the Logistics tab in the Detailed view.");
    }

    [Fact(DisplayName = "Dashboard: a new incident clears the status filters, and the incident name is shown as the title at the top")]
    public async Task NewIncident_ClearsStatusFilters()
    {
        var form = await app.NewDispatcherPageAsync("Incident Tester", 2, 2);
        await ReportAsync(form, "Chavez");

        var dash = await OpenDashboardAsync();
        await Expect(dash.Locator("h1.dash-title #inc-name")).ToContainTextAsync("Incident");
        await Shots.CaptureAsync(dash, this, "The incident name is the title at the top of the dashboard.");

        await dash.Locator(".status-pick", new() { HasText = "Urgent" }).ClickAsync();
        await dash.WaitForURLAsync("**Status=Urgent*");
        await Expect(dash.Locator("input[name=Status][value=Urgent]")).ToBeCheckedAsync();

        // Same incident: the filter is still there when the dashboard is opened again.
        await dash.GotoAsync(app.BaseUrl + "/Dashboard");
        await dash.WaitForURLAsync("**Status=Urgent*");

        // This computer last saw a different incident, as if a new one had started since.
        await dash.EvaluateAsync("localStorage.setItem('eoc-dash-incident-v1', '0')");
        await dash.GotoAsync(app.BaseUrl + "/Dashboard");
        await Expect(dash.Locator("input[name=Status][value=Urgent]")).Not.ToBeCheckedAsync();
        await Shots.CaptureAsync(dash, this, "After a new incident starts, the status filters are cleared so nothing new is hidden.");
        Assert.DoesNotContain("Status=", dash.Url);
    }

    [Fact(DisplayName = "Pop-out windows: Not heard from and Heard from open in their own windows and update by themselves")]
    public async Task Popouts_UpdateLive()
    {
        var dash = await OpenDashboardAsync();
        var notHeard = await dash.RunAndWaitForPopupAsync(() => dash.ClickAsync("#open-notheard"));
        await notHeard.WaitForLoadStateAsync();
        var heard = await dash.RunAndWaitForPopupAsync(() => dash.ClickAsync("#open-heard"));
        await heard.WaitForLoadStateAsync();
        await Shots.CaptureAsync(notHeard, this, "The Not heard from window lists every school that has not reported, grouped by zone.");
        await Expect(notHeard.Locator(".zone-block li", new() { HasText = "Harada" })).ToBeVisibleAsync();
        await Expect(heard.Locator(".site-row", new() { HasText = "Harada" })).ToHaveCountAsync(0);
        Assert.Equal(0, await notHeard.Locator("header, .header, .menu-button").CountAsync());

        var heardBefore = (await dash.Locator("#cnt-heard").TextContentAsync())!;
        var form = await app.NewDispatcherPageAsync("Pop Tester", 5, 5);
        await ReportAsync(form, "Harada", ("Trapped", "true"));

        await Expect(notHeard.Locator(".zone-block li", new() { HasText = "Harada" })).ToHaveCountAsync(0);
        await Expect(heard.Locator(".site-row", new() { HasText = "Harada" })).ToBeVisibleAsync();
        await Shots.CaptureAsync(heard, this, "Harada has moved from Not heard from to the Heard from window, showing its Urgent status.");
        await Expect(heard.Locator(".site-row", new() { HasText = "Harada" }).Locator(".status-badge")).ToHaveTextAsync("Urgent");

        // The counts on the dashboard buttons follow along too.
        // (Other tests report into the same incident, so compare with the count shown before Harada reported.)
        await Expect(dash.Locator("#cnt-heard")).Not.ToHaveTextAsync(heardBefore);
    }
}
