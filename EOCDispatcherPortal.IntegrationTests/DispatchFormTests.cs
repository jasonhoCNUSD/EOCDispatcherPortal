using System.Net;
using Microsoft.EntityFrameworkCore;

namespace EOCDispatcherPortal.IntegrationTests;

public class DispatchFormTests : IDisposable
{
    private readonly EocApp _app = new();
    public void Dispose() => _app.Dispose();

    // Site ids in the starting list: Zone 1 = 1-12, Zone 2 = 13-23 (13 Chavez, 14 CNS), Zone 3 = 24-36, Zone 4 = 37-46, Zone 5 = 47-58.
    private const int Chavez = 13, Cns = 14, Adams = 24;

    [Fact(DisplayName = "Health: the anonymous health page answers")]
    public async Task Health_Ok()
    {
        var r = await _app.NewBrowser().GetAsync("/health");
        Assert.Equal(HttpStatusCode.OK, r.StatusCode);
    }

    [Fact(DisplayName = "Dispatcher setup: a dispatcher who has not set up is sent to the setup page")]
    public async Task NoSetup_RedirectsToSetup()
    {
        var r = await _app.NewBrowser().GetAsync("/");
        Assert.Equal(HttpStatusCode.Redirect, r.StatusCode);
        Assert.Contains("/Dispatch/Setup", r.Headers.Location!.ToString());
    }

    [Fact(DisplayName = "Dispatcher setup: the setup page offers Dispatchers 1 to 5 and Zones 1 to 5, each once")]
    public async Task Setup_ListsFiveSeatsAndZones()
    {
        var html = await _app.NewBrowser().GetStringAsync("/Dispatch/Setup");
        Assert.Equal(5, System.Text.RegularExpressions.Regex.Matches(html, "type=\"checkbox\" name=\"Zones\"").Count);
        Assert.Equal(5, System.Text.RegularExpressions.Regex.Matches(html, @"<option value=""[0-9]""[^>]*>Dispatcher").Count);
    }

    [Fact(DisplayName = "Checklist: the form includes a private checklist of the dispatcher's own schools")]
    public async Task Checklist_ListsOwnSchools()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        var html = await c.GetStringAsync("/");
        var panel = html[html.IndexOf("id=\"checklist\"")..];
        Assert.Contains("Chavez", panel);
        Assert.Equal(11, System.Text.RegularExpressions.Regex.Matches(panel, "data-site=\"[0-9]+\" />").Count);
        Assert.Equal(0, _app.Query(db => db.Entries.Count())); // nothing is saved by looking at it
    }

    [Fact(DisplayName = "Checklist: each school has its own note box, and there are general notes as well")]
    public async Task Checklist_HasNotePerSchool()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        var html = await c.GetStringAsync("/");
        Assert.Equal(11, System.Text.RegularExpressions.Regex.Matches(html, "class=\"school-note\"").Count);
        Assert.Contains("id=\"checklist-notes\"", html);
        Assert.Contains("id=\"checklist-popout\"", html);
    }

    [Fact(DisplayName = "Checklist: the pop-out window shows the dispatcher's schools without the report form")]
    public async Task Checklist_PopoutPage()
    {
        var c = _app.NewBrowser();
        var before = await c.GetAsync("/Checklist");
        Assert.Equal(HttpStatusCode.Redirect, before.StatusCode);
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        var html = await c.GetStringAsync("/Checklist");
        Assert.Contains("Chavez", html);
        Assert.DoesNotContain("Auburndale", html);
        Assert.DoesNotContain("report-form", html);
        Assert.DoesNotContain("id=\"checklist-popout\"", html);
    }

    [Fact(DisplayName = "Dispatcher setup: the form only lists schools from the zones the dispatcher chose")]
    public async Task Form_ListsOnlyChosenZones()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        var html = await c.GetStringAsync("/");
        Assert.Contains("Chavez", html);
        Assert.DoesNotContain("Auburndale", html);
        Assert.DoesNotContain("Adams", html);
    }

    [Fact(DisplayName = "Dispatcher setup: a dispatcher covering two zones sees schools from both")]
    public async Task Form_TwoZones()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 1, 1, 2);
        var html = await c.GetStringAsync("/");
        Assert.Contains("Auburndale", html);
        Assert.Contains("Chavez", html);
        Assert.DoesNotContain("Adams", html);
    }

    [Fact(DisplayName = "Dispatch form: the first report for a school is Initial, the next is Update")]
    public async Task ReportType_InitialThenUpdate()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        Assert.Equal(HttpStatusCode.Redirect, (await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()))).StatusCode);
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("DispatchNotes", "second call"));
        await EocApp.SubmitAsync(c, ("SiteId", Cns.ToString()));

        var types = _app.Query(db => db.Entries.OrderBy(e => e.Id).Select(e => new { e.SiteId, e.ReportType }).ToList());
        Assert.Equal([ReportType.Initial, ReportType.Update, ReportType.Initial], types.Select(t => t.ReportType));
    }

    [Fact(DisplayName = "Dispatch form: nothing is required except choosing a school")]
    public async Task OnlySchoolRequired()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        var ok = await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        Assert.Equal(HttpStatusCode.Redirect, ok.StatusCode);
        var none = await EocApp.SubmitAsync(c);
        Assert.Equal(HttpStatusCode.OK, none.StatusCode);
        Assert.Equal(1, _app.Query(db => db.Entries.Count()));
    }

    [Fact(DisplayName = "Dispatch form: a school outside the dispatcher's zones is refused")]
    public async Task SiteOutsideZones_Refused()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        var r = await EocApp.SubmitAsync(c, ("SiteId", Adams.ToString()));
        Assert.Equal(HttpStatusCode.OK, r.StatusCode);
        Assert.Equal(0, _app.Query(db => db.Entries.Count()));
    }

    [Fact(DisplayName = "Dispatch form: each report is labelled with the dispatcher and the school's zone, like D1-Z4")]
    public async Task Label_SeatAndZone()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 1, 1, 2);
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        Assert.Equal("D1-Z2", _app.Query(db => db.Entries.Single().DispatcherLabel));
        Assert.Equal("Pat Lee", _app.Query(db => db.Entries.Single().DispatcherName));
    }

    [Fact(DisplayName = "Dispatch form: follow-up answers are not saved when their question was not asked")]
    public async Task FollowUps_DroppedWhenNotAsked()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("MajorInjuries", "false"), ("InjuryDetails", "stale"), ("Trapped", "true"), ("TrappedLocation", "Gym"));
        var e = _app.Query(db => db.Entries.Single());
        Assert.Null(e.InjuryDetails);
        Assert.Equal("Gym", e.TrappedLocation);
    }

    [Fact(DisplayName = "Dispatch form: the form can be pre-filled from an earlier report for the school")]
    public async Task Latest_ReturnsEarlierAnswers()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("PeopleOnSite", "350"));
        var json = await c.GetStringAsync($"/?handler=Latest&siteId={Chavez}");
        Assert.Contains("\"reportType\":\"Update\"", json);
        Assert.Contains("\"peopleOnSite\":\"350\"", json);
        var fresh = await c.GetStringAsync($"/?handler=Latest&siteId={Cns}");
        Assert.Contains("\"reportType\":\"Initial\"", fresh);

        var id = _app.Query(db => db.Entries.Single().Id);
        Assert.Contains("350", await c.GetStringAsync($"/?from={id}"));
    }

    [Fact(DisplayName = "Incidents: reports on the same day land in one incident named with the date")]
    public async Task SameDay_OneIncident()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        _app.Clock.Advance(TimeSpan.FromHours(30));
        await EocApp.SubmitAsync(c, ("SiteId", Cns.ToString()));
        var incidents = _app.Query(db => db.Incidents.ToList());
        Assert.Single(incidents);
        Assert.Equal("2026-12-08 Incident", incidents[0].Name);
    }

    [Fact(DisplayName = "Incidents: more than 2 days of silence starts a new incident and closes the old one")]
    public async Task TwoDays_NewIncident()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        _app.Clock.Advance(TimeSpan.FromDays(2).Add(TimeSpan.FromMinutes(5)));
        await c.GetAsync("/");
        // The dispatcher's name is confirmed against the incident, so the new one is submitted after setup again.
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));

        var incidents = _app.Query(db => db.Incidents.OrderBy(i => i.Id).ToList());
        Assert.Equal(2, incidents.Count);
        Assert.NotNull(incidents[0].ClosedUtc);
        Assert.Null(incidents[1].ClosedUtc);
        Assert.Equal([ReportType.Initial, ReportType.Initial], _app.Query(db => db.Entries.OrderBy(e => e.Id).Select(e => e.ReportType).ToList()));
    }

    [Fact(DisplayName = "Incidents: an incident an admin closed is not joined, so the next report starts a new one")]
    public async Task ClosedIncident_NextReportStartsNew()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        using (var scope = _app.Services.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<EocDbContext>();
            (await db.Incidents.SingleAsync()).ClosedUtc = _app.Clock.GetUtcNow().UtcDateTime;
            await db.SaveChangesAsync();
        }
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        Assert.Equal(2, _app.Query(db => db.Incidents.Count()));
    }

    [Fact(DisplayName = "Dispatcher setup: a dispatcher is asked to confirm their name when a new incident begins")]
    public async Task NewIncident_AsksForName()
    {
        var first = _app.NewBrowser();
        var second = _app.NewBrowser();
        await EocApp.SetupAsync(first, "Pat Lee", 2, 2);
        await EocApp.SetupAsync(second, "Sam Roe", 3, 3);
        // Nothing active yet, so the second dispatcher is let in; then the first starts an incident.
        Assert.Equal(HttpStatusCode.OK, (await second.GetAsync("/")).StatusCode);
        await EocApp.SubmitAsync(first, ("SiteId", Chavez.ToString()));
        var r = await second.GetAsync("/");
        Assert.Equal(HttpStatusCode.Redirect, r.StatusCode);
        Assert.Contains("incident=new", r.Headers.Location!.ToString());
        // The dispatcher who started it is not asked again.
        Assert.Equal(HttpStatusCode.OK, (await first.GetAsync("/")).StatusCode);
    }
}
