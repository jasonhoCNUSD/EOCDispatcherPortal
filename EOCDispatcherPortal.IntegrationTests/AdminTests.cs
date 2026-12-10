using System.Net;
using Microsoft.EntityFrameworkCore;

namespace EOCDispatcherPortal.IntegrationTests;

public class AdminTests : IDisposable
{
    private readonly EocApp _app = new();
    public void Dispose() => _app.Dispose();

    private const int Chavez = 13, Cns = 14;

    private async Task<HttpClient> AdminAsync(string name = "Alex Admin")
    {
        var c = _app.NewBrowser();
        var token = await EocApp.TokenAsync(c, "/Admin/Enter");
        var r = await c.PostAsync("/Admin/Enter", new FormUrlEncodedContent(new Dictionary<string, string> { ["Name"] = name, ["__RequestVerificationToken"] = token }));
        Assert.Equal(HttpStatusCode.Redirect, r.StatusCode);
        return c;
    }

    private static async Task<HttpResponseMessage> PostAsync(HttpClient c, string pageUrl, string handler, Dictionary<string, string> form)
    {
        var token = await EocApp.TokenAsync(c, pageUrl);
        form["__RequestVerificationToken"] = token;
        return await c.PostAsync($"{pageUrl}?handler={handler}", new FormUrlEncodedContent(form));
    }

    private async Task<HttpClient> DispatcherAsync()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        return c;
    }

    [Fact(DisplayName = "Admin: arriving without a name goes to the name prompt first, then back to the page asked for")]
    public async Task NoName_GoesToPrompt()
    {
        var c = _app.NewBrowser();
        var r = await c.GetAsync("/Admin/Sites");
        Assert.Equal(HttpStatusCode.Redirect, r.StatusCode);
        Assert.Contains("/Admin/Enter", r.Headers.Location!.ToString());
        Assert.Contains("returnUrl", r.Headers.Location.ToString());

        var token = await EocApp.TokenAsync(c, "/Admin/Enter?returnUrl=%2FAdmin%2FSites");
        var enter = await c.PostAsync("/Admin/Enter", new FormUrlEncodedContent(new Dictionary<string, string> { ["Name"] = "Alex Admin", ["ReturnUrl"] = "/Admin/Sites", ["__RequestVerificationToken"] = token }));
        Assert.Equal("/Admin/Sites", enter.Headers.Location!.ToString());
        Assert.Equal(HttpStatusCode.OK, (await c.GetAsync("/Admin/Sites")).StatusCode);
    }

    [Fact(DisplayName = "Admin: the name prompt needs a name, and will not send a person to another website")]
    public async Task Prompt_NeedsName_AndStaysOnSite()
    {
        var c = _app.NewBrowser();
        var token = await EocApp.TokenAsync(c, "/Admin/Enter");
        var blank = await c.PostAsync("/Admin/Enter", new FormUrlEncodedContent(new Dictionary<string, string> { ["Name"] = "  ", ["__RequestVerificationToken"] = token }));
        Assert.Equal(HttpStatusCode.OK, blank.StatusCode);
        Assert.Equal(HttpStatusCode.Redirect, (await c.GetAsync("/Admin")).StatusCode);

        var away = await c.PostAsync("/Admin/Enter", new FormUrlEncodedContent(new Dictionary<string, string> { ["Name"] = "Alex", ["ReturnUrl"] = "https://example.com/", ["__RequestVerificationToken"] = token }));
        Assert.Equal("/Admin", away.Headers.Location!.ToString());
    }

    [Fact(DisplayName = "Admin: no public page links to the admin pages")]
    public async Task NoLinksToAdmin()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        foreach (var url in new[] { "/", "/Dashboard", "/Dispatch/Setup", "/Checklist" })
            Assert.DoesNotContain("/Admin", await c.GetStringAsync(url), StringComparison.OrdinalIgnoreCase);
    }

    [Fact(DisplayName = "Admin: entering the admin pages is written to the audit trail with the person's name")]
    public async Task Entering_IsAudited()
    {
        await AdminAsync("Alex Admin");
        var audit = _app.Query(db => db.Audit.ToList());
        Assert.Single(audit);
        Assert.Equal("Alex Admin", audit[0].Actor);
    }

    [Fact(DisplayName = "Admin schools: renaming a school changes it on the dispatch form and is audited")]
    public async Task Rename_Site()
    {
        var admin = await AdminAsync();
        var r = await PostAsync(admin, "/Admin/Sites", "Save", new() { ["id"] = Chavez.ToString(), ["name"] = "Cesar Chavez Elementary", ["zone"] = "2", ["active"] = "true" });
        Assert.Equal(HttpStatusCode.Redirect, r.StatusCode);

        var form = await DispatcherAsync();
        var html = await form.GetStringAsync("/");
        Assert.Contains("Cesar Chavez Elementary", html);
        Assert.DoesNotContain(">Chavez<", html);
        var line = _app.Query(db => db.Audit.Single(a => a.Action == "Changed a site"));
        Assert.Equal("Alex Admin", line.Actor);
        Assert.Contains("renamed \"Chavez\" to \"Cesar Chavez Elementary\"", line.Details);
    }

    [Fact(DisplayName = "Admin schools: moving a school to another zone changes which dispatchers see it")]
    public async Task Move_Site()
    {
        var admin = await AdminAsync();
        await PostAsync(admin, "/Admin/Sites", "Save", new() { ["id"] = Chavez.ToString(), ["name"] = "Chavez", ["zone"] = "3", ["active"] = "true" });
        var zone2 = await DispatcherAsync();
        Assert.DoesNotContain(">Chavez<", await zone2.GetStringAsync("/"));
        var zone3 = _app.NewBrowser();
        await EocApp.SetupAsync(zone3, "Sam Roe", 3, 3);
        Assert.Contains(">Chavez<", await zone3.GetStringAsync("/"));
        Assert.Contains("moved from Zone 2 to Zone 3", _app.Query(db => db.Audit.Single(a => a.Action == "Changed a site").Details));
    }

    [Fact(DisplayName = "Admin schools: a hidden school leaves the form but its reports stay on the dashboard")]
    public async Task Hide_Site_KeepsReports()
    {
        var d = await DispatcherAsync();
        await EocApp.SubmitAsync(d, ("SiteId", Chavez.ToString()), ("DispatchNotes", "kept"));
        var admin = await AdminAsync();
        await PostAsync(admin, "/Admin/Sites", "Save", new() { ["id"] = Chavez.ToString(), ["name"] = "Chavez", ["zone"] = "2" }); // checkbox left unticked
        Assert.DoesNotContain(">Chavez<", await d.GetStringAsync("/"));
        var dash = await d.GetStringAsync("/Dashboard");
        Assert.Contains("<h3>Chavez</h3>", dash);
        Assert.Contains("kept", dash);
        Assert.Contains("hidden from the form", _app.Query(db => db.Audit.Single(a => a.Action == "Changed a site").Details));
    }

    [Fact(DisplayName = "Admin schools: a new school can be added to a zone and then appears on the form")]
    public async Task Add_Site()
    {
        var admin = await AdminAsync();
        await PostAsync(admin, "/Admin/Sites", "Add", new() { ["name"] = "Temporary Shelter", ["zone"] = "2" });
        Assert.Contains("Temporary Shelter", await (await DispatcherAsync()).GetStringAsync("/"));
        Assert.Equal(59, _app.Query(db => db.Sites.Count()));
        Assert.Contains("\"Temporary Shelter\" in Zone 2", _app.Query(db => db.Audit.Single(a => a.Action == "Added a site").Details));
    }

    [Fact(DisplayName = "Admin schools: a duplicate name, a blank name or an unknown zone is refused")]
    public async Task Site_Validation()
    {
        var admin = await AdminAsync();
        await PostAsync(admin, "/Admin/Sites", "Add", new() { ["name"] = "chavez", ["zone"] = "2" });   // duplicate, ignoring case
        await PostAsync(admin, "/Admin/Sites", "Add", new() { ["name"] = "   ", ["zone"] = "2" });
        await PostAsync(admin, "/Admin/Sites", "Add", new() { ["name"] = "Zone Six School", ["zone"] = "6" });
        await PostAsync(admin, "/Admin/Sites", "Save", new() { ["id"] = Cns.ToString(), ["name"] = "Chavez", ["zone"] = "2", ["active"] = "true" }); // rename onto another site's name
        Assert.Equal(58, _app.Query(db => db.Sites.Count()));
        Assert.Equal("CNS", _app.Query(db => db.Sites.Single(s => s.Id == Cns).Name));
        Assert.DoesNotContain(_app.Query(db => db.Audit.Select(a => a.Action).ToList()), a => a == "Added a site" || a == "Changed a site");
    }

    [Fact(DisplayName = "Admin incidents: an incident can be renamed, and the new name shows on the dashboard")]
    public async Task Rename_Incident()
    {
        var d = await DispatcherAsync();
        await EocApp.SubmitAsync(d, ("SiteId", Chavez.ToString()));
        var id = _app.Query(db => db.Incidents.Single().Id);
        var admin = await AdminAsync();
        await PostAsync(admin, "/Admin/Incidents", "Rename", new() { ["id"] = id.ToString(), ["name"] = "2026-12-08 Corona Earthquake" });
        Assert.Contains("2026-12-08 Corona Earthquake", await d.GetStringAsync("/Dashboard"));
        Assert.Contains("\"2026-12-08 Incident\" to \"2026-12-08 Corona Earthquake\"", _app.Query(db => db.Audit.Single(a => a.Action == "Renamed an incident").Details));
    }

    [Theory(DisplayName = "Admin incidents: a name that does not start with a year-month-day date is refused and the old name stays")]
    [InlineData("Corona Earthquake")]
    [InlineData("12-8-2026 Corona Earthquake")]
    [InlineData("2026-12-8 Corona Earthquake")]
    [InlineData("2026-13-45 Corona Earthquake")]
    [InlineData("2026-12-08Corona Earthquake")]
    [InlineData("Corona Earthquake 2026-12-08")]
    public async Task Rename_Incident_RequiresDateFirst(string bad)
    {
        var d = await DispatcherAsync();
        await EocApp.SubmitAsync(d, ("SiteId", Chavez.ToString()));
        var id = _app.Query(db => db.Incidents.Single().Id);
        var admin = await AdminAsync();
        await PostAsync(admin, "/Admin/Incidents", "Rename", new() { ["id"] = id.ToString(), ["name"] = bad });
        Assert.Equal("2026-12-08 Incident", _app.Query(db => db.Incidents.Single().Name));
        Assert.Empty(_app.Query(db => db.Audit.Where(a => a.Action == "Renamed an incident").ToList()));
    }

    [Fact(DisplayName = "Admin incidents: the date alone, or a different date with any words after it, is accepted")]
    public async Task Rename_Incident_AcceptsDateFormats()
    {
        var d = await DispatcherAsync();
        await EocApp.SubmitAsync(d, ("SiteId", Chavez.ToString()));
        var id = _app.Query(db => db.Incidents.Single().Id);
        var admin = await AdminAsync();
        await PostAsync(admin, "/Admin/Incidents", "Rename", new() { ["id"] = id.ToString(), ["name"] = "2026-12-07" });
        Assert.Equal("2026-12-07", _app.Query(db => db.Incidents.Single().Name));
        await PostAsync(admin, "/Admin/Incidents", "Rename", new() { ["id"] = id.ToString(), ["name"] = "2026-12-07 Wilderness fire - Zone 3" });
        Assert.Equal("2026-12-07 Wilderness fire - Zone 3", _app.Query(db => db.Incidents.Single().Name));
    }

    [Fact(DisplayName = "Admin incidents: the printable report lists every report oldest first, grouped by zone and then by school name")]
    public async Task IncidentReport_OrderedByZoneSiteThenTime()
    {
        var zone2 = await DispatcherAsync();
        await EocApp.SubmitAsync(zone2, ("SiteId", Cns.ToString()), ("DispatchNotes", "cns call"));
        var zone1 = _app.NewBrowser();   // signs in after the incident has started, so there is no name to confirm again
        await EocApp.SetupAsync(zone1, "Sam Roe", 1, 1);
        _app.Clock.Advance(TimeSpan.FromMinutes(5));
        await EocApp.SubmitAsync(zone2, ("SiteId", Chavez.ToString()), ("DispatchNotes", "chavez first call"), ("Trapped", "true"));
        _app.Clock.Advance(TimeSpan.FromMinutes(5));
        await EocApp.SubmitAsync(zone1, ("SiteId", "4"), ("DispatchNotes", "garretson call"));
        _app.Clock.Advance(TimeSpan.FromMinutes(5));
        await EocApp.SubmitAsync(zone2, ("SiteId", Chavez.ToString()), ("DispatchNotes", "chavez second call"));
        var id = _app.Query(db => db.Incidents.Single().Id);

        var admin = await AdminAsync();
        var html = WebUtility.HtmlDecode(await admin.GetStringAsync($"/Admin/IncidentReport?id={id}"));

        int At(string s) { var i = html.IndexOf(s, StringComparison.Ordinal); Assert.True(i >= 0, $"'{s}' missing from the report"); return i; }
        Assert.True(At("garretson call") < At("chavez first call"));         // zone 1 comes before zone 2, though it reported later
        Assert.True(At("chavez first call") < At("chavez second call"));     // oldest report first
        Assert.True(At("chavez second call") < At("cns call"));              // Chavez before CNS, though CNS reported first
        Assert.Contains("2026-12-08 Incident", html);
        Assert.Contains("Not heard from", html);
        Assert.Contains("Anyone trapped", html);

        Assert.Equal(HttpStatusCode.NotFound, (await admin.GetAsync("/Admin/IncidentReport?id=9999")).StatusCode);
        Assert.Equal(HttpStatusCode.Redirect, (await _app.NewBrowser().GetAsync($"/Admin/IncidentReport?id={id}")).StatusCode); // needs the admin name first
    }

    [Fact(DisplayName = "Admin incidents: every incident has an Export / print link")]
    public async Task IncidentList_HasExportLink()
    {
        var d = await DispatcherAsync();
        await EocApp.SubmitAsync(d, ("SiteId", Chavez.ToString()));
        var id = _app.Query(db => db.Incidents.Single().Id);
        var admin = await AdminAsync();
        Assert.Contains($"/Admin/IncidentReport?id={id}", await admin.GetStringAsync("/Admin/Incidents"));
    }

    [Fact(DisplayName = "Admin incidents: closing an incident means the next report starts a new one")]
    public async Task Close_Incident()
    {
        var d = await DispatcherAsync();
        await EocApp.SubmitAsync(d, ("SiteId", Chavez.ToString()));
        var id = _app.Query(db => db.Incidents.Single().Id);
        var admin = await AdminAsync();
        await PostAsync(admin, "/Admin/Incidents", "Close", new() { ["id"] = id.ToString() });
        Assert.NotNull(_app.Query(db => db.Incidents.Single().ClosedUtc));

        await EocApp.SetupAsync(d, "Pat Lee", 2, 2);
        await EocApp.SubmitAsync(d, ("SiteId", Chavez.ToString()));
        Assert.Equal(2, _app.Query(db => db.Incidents.Count()));
        Assert.Contains("Closed an incident", _app.Query(db => db.Audit.Select(a => a.Action).ToList()));
    }

    [Fact(DisplayName = "Admin incidents: a closed incident can be reopened and takes new reports again, even days later")]
    public async Task Reopen_Incident()
    {
        var d = await DispatcherAsync();
        await EocApp.SubmitAsync(d, ("SiteId", Chavez.ToString()));
        var id = _app.Query(db => db.Incidents.Single().Id);
        var admin = await AdminAsync();
        await PostAsync(admin, "/Admin/Incidents", "Close", new() { ["id"] = id.ToString() });
        _app.Clock.Advance(TimeSpan.FromDays(5));
        await PostAsync(admin, "/Admin/Incidents", "Reopen", new() { ["id"] = id.ToString() });
        Assert.Null(_app.Query(db => db.Incidents.Single().ClosedUtc));

        await EocApp.SetupAsync(d, "Pat Lee", 2, 2);
        await EocApp.SubmitAsync(d, ("SiteId", Cns.ToString()));
        Assert.Single(_app.Query(db => db.Incidents.ToList()));
        Assert.Equal(2, _app.Query(db => db.Entries.Count(e => e.IncidentId == id)));
    }

    [Fact(DisplayName = "Admin incidents: an older incident cannot be reopened once a newer one has started")]
    public async Task Reopen_OnlyNewest()
    {
        var d = await DispatcherAsync();
        await EocApp.SubmitAsync(d, ("SiteId", Chavez.ToString()));
        var first = _app.Query(db => db.Incidents.Single().Id);
        var admin = await AdminAsync();
        await PostAsync(admin, "/Admin/Incidents", "Close", new() { ["id"] = first.ToString() });
        await EocApp.SetupAsync(d, "Pat Lee", 2, 2);
        await EocApp.SubmitAsync(d, ("SiteId", Chavez.ToString()));
        await PostAsync(admin, "/Admin/Incidents", "Reopen", new() { ["id"] = first.ToString() });
        Assert.NotNull(_app.Query(db => db.Incidents.Single(i => i.Id == first).ClosedUtc));
    }

    [Fact(DisplayName = "Admin: the audit trail page lists who did what, newest first")]
    public async Task Audit_Page()
    {
        var admin = await AdminAsync("Alex Admin");
        await PostAsync(admin, "/Admin/Sites", "Add", new() { ["name"] = "Temporary Shelter", ["zone"] = "1" });
        var html = await admin.GetStringAsync("/Admin/Audit");
        Assert.Contains("Alex Admin", html);
        Assert.Contains("Added a site", html);
        Assert.True(html.IndexOf("Added a site") < html.IndexOf("Entered the admin pages"), "Newest line should come first.");
    }

    [Fact(DisplayName = "Admin: leaving the admin pages is audited, and the name is asked for again next time")]
    public async Task Leave_Admin()
    {
        var admin = await AdminAsync();
        var r = await PostAsync(admin, "/Admin", "Leave", new());
        Assert.Equal(HttpStatusCode.Redirect, r.StatusCode);
        Assert.Contains("Left the admin pages", _app.Query(db => db.Audit.Select(a => a.Action).ToList()));
        Assert.Contains("/Admin/Enter", (await admin.GetAsync("/Admin")).Headers.Location!.ToString());
    }
}
