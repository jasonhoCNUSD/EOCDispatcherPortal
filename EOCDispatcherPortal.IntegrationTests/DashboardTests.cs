using System.Net;
using System.Text.RegularExpressions;

namespace EOCDispatcherPortal.IntegrationTests;

public class DashboardTests : IDisposable
{
    private readonly EocApp _app = new();
    public void Dispose() => _app.Dispose();

    private const int Chavez = 13, Cns = 14, CoronaHigh = 15;

    private async Task<HttpClient> DispatcherAsync()
    {
        var c = _app.NewBrowser();
        await EocApp.SetupAsync(c, "Pat Lee", 2, 2);
        return c;
    }

    private static string[] Order(string html) => Regex.Matches(html, "<h3>([^<]+)</h3>").Select(m => m.Groups[1].Value).ToArray();

    // A fresh browser per call, so its cookie jar does not replace the watchlist cookie sent by hand.
    private async Task<string> GetWithWatchAsync(HttpClient _, string url, string watch)
    {
        var c = _app.NewBrowser();
        var req = new HttpRequestMessage(HttpMethod.Get, url);
        req.Headers.Add("Cookie", "eoc_watch=" + Uri.EscapeDataString(watch));   // the page's script writes it the same way
        return await (await c.SendAsync(req)).Content.ReadAsStringAsync();
    }

    [Fact(DisplayName = "Dashboard watchlist: the Watchlist tab shows only the sites this browser is watching, and the eye shows which are watched")]
    public async Task Watchlist_ShowsOnlyWatchedSites()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        await EocApp.SubmitAsync(c, ("SiteId", Cns.ToString()));
        await EocApp.SubmitAsync(c, ("SiteId", CoronaHigh.ToString()));

        var html = await GetWithWatchAsync(c, "/Dashboard?Team=_watch", $"{Cns},{CoronaHigh}");
        Assert.Equal(["CNS", "Corona High"], Order(html).OrderBy(x => x));
        Assert.Contains(">Watchlist<", html);

        var all = await GetWithWatchAsync(c, "/Dashboard", Cns.ToString());
        Assert.Equal(3, Order(all).Length);
        Assert.Single(Regex.Matches(all, "class=\"eye on\""));   // only CNS has a filled-in eye
    }

    [Fact(DisplayName = "Dashboard watchlist: an empty watchlist explains how to add a site, and the list filters and sorts like the other tabs")]
    public async Task Watchlist_EmptyAndFilters()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("MajorInjuries", "true"));
        await EocApp.SubmitAsync(c, ("SiteId", Cns.ToString()));

        var empty = await c.GetStringAsync("/Dashboard?Team=_watch");
        Assert.Contains("Your watchlist is empty", empty);
        Assert.Empty(Order(empty));

        var watched = $"{Chavez},{Cns}";
        Assert.Equal(["Chavez"], Order(await GetWithWatchAsync(c, "/Dashboard?Team=_watch&Status=Immediate", watched)));
        Assert.Equal(["Chavez", "CNS"], Order(await GetWithWatchAsync(c, "/Dashboard?Team=_watch&Sort=status", watched)));
        Assert.Contains("Clear watchlist", await GetWithWatchAsync(c, "/Dashboard?Team=_watch", watched));
    }

    [Fact(DisplayName = "Dashboard: shows one row per school with the latest report, and earlier reports behind a chevron")]
    public async Task OneRowPerSchool()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("DispatchNotes", "first call"));
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("DispatchNotes", "second call"));
        var html = System.Net.WebUtility.HtmlDecode(await c.GetStringAsync("/Dashboard"));
        Assert.Single(Order(html));
        Assert.Contains("+1", html);                       // the one-line summary says one earlier report exists
        Assert.Contains("Earlier (1)", html);              // and the drill-down offers it
        Assert.Contains("second call", html);
        Assert.Contains("first call", html);               // inside the hidden "earlier" section
        Assert.Contains("data-action=\"toggle\"", html);   // the row can be clicked open
    }

    [Fact(DisplayName = "Dashboard: the most recently reported school is at the top")]
    public async Task NewestOnTop()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        _app.Clock.Advance(TimeSpan.FromMinutes(5));
        await EocApp.SubmitAsync(c, ("SiteId", Cns.ToString()));
        Assert.Equal(["CNS", "Chavez"], Order(await c.GetStringAsync("/Dashboard")));
        Assert.Equal(["Chavez", "CNS"], Order(await c.GetStringAsync("/Dashboard?Dir=asc")));
    }

    [Fact(DisplayName = "Dashboard: schools that have not reported yet are listed separately")]
    public async Task NotHeardFrom()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        var html = await c.GetStringAsync("/Dashboard");
        Assert.Contains("Not heard from (<span id=\"cnt-notheard\">57</span>)", html);
        Assert.Contains("Heard from (<span id=\"cnt-heard\">1</span>)", html);
    }

    [Fact(DisplayName = "Status: major injuries show as Immediate even when other Urgent conditions are present")]
    public async Task Status_InjuriesImmediate()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("MajorInjuries", "true"), ("Trapped", "true"));
        Assert.Contains("st-immediate\">Immediate", await c.GetStringAsync("/Dashboard"));
    }

    [Fact(DisplayName = "Status: a later update that clears the problem lowers the status")]
    public async Task Status_FollowsLatestReport()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("Trapped", "true"));
        Assert.Contains("st-urgent\">Urgent", await c.GetStringAsync("/Dashboard"));
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("Trapped", "false"));
        Assert.Contains("st-noaction\">No Action", await c.GetStringAsync("/Dashboard"));
    }

    [Fact(DisplayName = "Dashboard filters: show only the statuses that were ticked")]
    public async Task Filter_ByStatus()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("MajorInjuries", "true"));
        await EocApp.SubmitAsync(c, ("SiteId", Cns.ToString()), ("Trapped", "true"));
        await EocApp.SubmitAsync(c, ("SiteId", CoronaHigh.ToString()));
        Assert.Equal(["Chavez"], Order(await c.GetStringAsync("/Dashboard?Status=Immediate")));
        Assert.Equal(2, Order(await c.GetStringAsync("/Dashboard?Status=Immediate&Status=Urgent")).Length);
        Assert.Equal(3, Order(await c.GetStringAsync("/Dashboard")).Length);
    }

    [Fact(DisplayName = "Dashboard sorting: by status puts the most severe first, and the order can be flipped")]
    public async Task Sort_ByStatus()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", CoronaHigh.ToString()));
        _app.Clock.Advance(TimeSpan.FromMinutes(1));
        await EocApp.SubmitAsync(c, ("SiteId", Cns.ToString()), ("Trapped", "true"));
        _app.Clock.Advance(TimeSpan.FromMinutes(1));
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("MajorInjuries", "true"));
        Assert.Equal(["Chavez", "CNS", "Corona High"], Order(await c.GetStringAsync("/Dashboard?Sort=status")));
        Assert.Equal(["Corona High", "CNS", "Chavez"], Order(await c.GetStringAsync("/Dashboard?Sort=status&Dir=asc")));
    }

    private async Task<HttpResponseMessage> TriageAsync(HttpClient c, int siteId, string team, string person, string notes)
    {
        var token = await EocApp.TokenAsync(c, "/Dashboard");
        var req = new HttpRequestMessage(HttpMethod.Post, "/Dashboard?handler=Triage")
        {
            Content = new FormUrlEncodedContent(new Dictionary<string, string> { ["siteId"] = siteId.ToString(), ["assignedTo"] = team, ["assignedIndividual"] = person, ["notes"] = notes }),
        };
        req.Headers.Add("RequestVerificationToken", token);
        return await c.SendAsync(req);
    }

    [Fact(DisplayName = "Triage: a team, a person and notes can be added to a school, and show on the dashboard")]
    public async Task Triage_SavesAndShows()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        Assert.Equal(HttpStatusCode.NoContent, (await TriageAsync(c, Chavez, "Logistics", "Sam Roe", "Send water")).StatusCode);
        var html = await c.GetStringAsync("/Dashboard");
        Assert.Contains("Logistics", html);
        Assert.Contains("Sam Roe", html);
        Assert.Contains("Send water", html);
    }

    [Fact(DisplayName = "Triage: a team that is not in the settings list is ignored")]
    public async Task Triage_UnknownTeamIgnored()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        await TriageAsync(c, Chavez, "Made Up Team", "", "");
        Assert.Null(_app.Query(db => db.Triage.Single().AssignedTo));
    }

    [Fact(DisplayName = "Dashboard filters: show only schools assigned to one team, or only unassigned ones")]
    public async Task Filter_ByTeam()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        await EocApp.SubmitAsync(c, ("SiteId", Cns.ToString()));
        await TriageAsync(c, Chavez, "Operations", "", "");
        Assert.Equal(["Chavez"], Order(await c.GetStringAsync("/Dashboard?Team=Operations")));
        Assert.Equal(["CNS"], Order(await c.GetStringAsync("/Dashboard?Team=_none")));
        Assert.Empty(Order(await c.GetStringAsync("/Dashboard?Team=Finance")));
    }

    [Fact(DisplayName = "Triage: adding triage notes never changes what the dispatcher reported")]
    public async Task Triage_DoesNotTouchReports()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("DispatchNotes", "original"));
        await TriageAsync(c, Chavez, "Planning", "A", "note");
        await TriageAsync(c, Chavez, "Finance", "B", "note 2");
        Assert.Equal("original", _app.Query(db => db.Entries.Single().DispatchNotes));
        Assert.Equal(1, _app.Query(db => db.Triage.Count()));
    }

    [Fact(DisplayName = "Header: the page header uses the white CNUSD logo, which is served by the app")]
    public async Task Header_UsesWhiteLogo()
    {
        var c = await DispatcherAsync();
        // The app adds a fingerprint to static file names (cnusd-logo-white.<hash>.png), so read the address from the page.
        var logoSrc = new System.Text.RegularExpressions.Regex("<img src=\"([^\"]*cnusd-logo-white[^\"]*)\"");
        var form = logoSrc.Match(await c.GetStringAsync("/"));
        var dashboard = logoSrc.Match(await c.GetStringAsync("/Dashboard"));
        Assert.True(form.Success, "The form's header should show the white logo.");
        Assert.True(dashboard.Success, "The dashboard's header should show the white logo.");
        var logo = await c.GetAsync(form.Groups[1].Value);
        Assert.Equal(HttpStatusCode.OK, logo.StatusCode);
        Assert.Equal("image/png", logo.Content.Headers.ContentType?.MediaType);
    }

    [Fact(DisplayName = "Dashboard tabs: All, Unassigned and one tab per team, each with its count")]
    public async Task Tabs_ShowCounts()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("MajorInjuries", "true"));
        await EocApp.SubmitAsync(c, ("SiteId", Cns.ToString()));
        await EocApp.SubmitAsync(c, ("SiteId", CoronaHigh.ToString()), ("Trapped", "true"));
        await TriageAsync(c, Chavez, "Operations", "", "");
        await TriageAsync(c, CoronaHigh, "Operations", "", "");

        var html = await c.GetStringAsync("/Dashboard");
        var tabs = Regex.Matches(html, "<label class=\"tab[^\"]*\">.*?</label>", RegexOptions.Singleline).Select(m => Regex.Replace(m.Value, "<[^>]+>", " ")).Select(t => Regex.Replace(t, "\\s+", " ").Trim()).ToArray();
        Assert.Equal(["All 3 2", "Watchlist 0", "Unassigned 1", "Operations 2 2", "Planning 0", "Logistics 0", "Finance 0"], tabs);
        // The last number is the count of Urgent and Immediate schools in that tab: one Immediate (injuries) and one Urgent (trapped).
    }

    [Fact(DisplayName = "Dashboard tabs: choosing a team tab shows only that team's schools, and the tab is marked selected")]
    public async Task Tab_FiltersToTeam()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        await EocApp.SubmitAsync(c, ("SiteId", Cns.ToString()));
        await TriageAsync(c, Cns, "Finance", "", "");
        var html = await c.GetStringAsync("/Dashboard?Team=Finance");
        Assert.Equal(["CNS"], Order(html));
        Assert.Matches("class=\"tab active\">\\s*<input type=\"radio\" name=\"Team\" value=\"Finance\"", html);
    }

    [Fact(DisplayName = "Dashboard views: Compact is the default, Detailed can be chosen, and anything else falls back to Compact")]
    public async Task View_Modes()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        Assert.Contains("id=\"rows\" data-view=\"compact\"", await c.GetStringAsync("/Dashboard"));
        Assert.Contains("id=\"rows\" data-view=\"detail\"", await c.GetStringAsync("/Dashboard?View=detail"));
        Assert.Contains("id=\"rows\" data-view=\"compact\"", await c.GetStringAsync("/Dashboard?View=nonsense"));
    }

    [Fact(DisplayName = "Dashboard compact rows: each row's one-line summary shows status, site, assignment and warning flags")]
    public async Task Summary_ShowsKeyFacts()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("MajorInjuries", "true"), ("Trapped", "true"));
        await TriageAsync(c, Chavez, "Logistics", "Sam Roe", "");
        var html = await c.GetStringAsync("/Dashboard");
        var summary = System.Net.WebUtility.HtmlDecode(Regex.Match(html, "<div class=\"row-summary\".*?</div>", RegexOptions.Singleline).Value);
        Assert.Contains("Immediate", summary);
        Assert.Contains("Chavez", summary);
        Assert.Contains("Logistics · Sam Roe", summary);
        Assert.Contains("Injuries", summary);
        Assert.Contains("Trapped", summary);
    }

    [Fact(DisplayName = "Dashboard: the toolbar offers the two pop-out windows and a full-screen button")]
    public async Task Toolbar_Controls()
    {
        var c = await DispatcherAsync();
        var html = await c.GetStringAsync("/Dashboard");
        Assert.Contains("href=\"/Dashboard/NotHeard\"", html);
        Assert.Contains("href=\"/Dashboard/Heard\"", html);
        Assert.Contains("id=\"fs-button\"", html);
    }

    [Fact(DisplayName = "Not-heard-from window: lists only the schools that have not reported, grouped by zone")]
    public async Task NotHeard_Window()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        var html = await c.GetStringAsync("/Dashboard/NotHeard");
        Assert.Contains("Not heard from yet", html);
        Assert.Contains("<span class=\"tab-count\">57</span>", html);
        Assert.Contains("<li>Auburndale</li>", html);
        Assert.DoesNotContain("<li>Chavez</li>", html);
        Assert.Contains("Zone 1", html);
        Assert.Contains("Zone 5", html);
        Assert.DoesNotContain("href=\"/\"", html);
        Assert.DoesNotContain("menu-button", html);
    }

    [Fact(DisplayName = "Heard-from window: lists each reporting school with its latest status, most severe first")]
    public async Task Heard_Window()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", CoronaHigh.ToString()));
        _app.Clock.Advance(TimeSpan.FromMinutes(1));
        await EocApp.SubmitAsync(c, ("SiteId", Cns.ToString()), ("Trapped", "true"));
        _app.Clock.Advance(TimeSpan.FromMinutes(1));
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()), ("MajorInjuries", "true"), ("DispatchNotes", "Two students hurt"));
        await TriageAsync(c, Cns, "Planning", "", "");

        var html = await c.GetStringAsync("/Dashboard/Heard");
        Assert.Equal(["Chavez", "CNS", "Corona High"], Order(html));
        Assert.Contains("Two students hurt", html);
        Assert.Contains("Planning", html);
        Assert.DoesNotContain("href=\"/\"", html);
    }

    [Fact(DisplayName = "Pop-out windows: both can refresh just their list, for the live update")]
    public async Task Popouts_ContentHandlers()
    {
        var c = await DispatcherAsync();
        await EocApp.SubmitAsync(c, ("SiteId", Chavez.ToString()));
        var notHeard = await c.GetStringAsync("/Dashboard/NotHeard?handler=Content");
        var heard = await c.GetStringAsync("/Dashboard/Heard?handler=Content");
        Assert.DoesNotContain("<html", notHeard);
        Assert.DoesNotContain("<html", heard);
        Assert.Contains("Auburndale", notHeard);
        Assert.Contains("Chavez", heard);
    }

    [Fact(DisplayName = "Navigation: the form has a menu that leads to the dashboard, and no top navigation links")]
    public async Task Form_HasMenuToDashboard()
    {
        var c = await DispatcherAsync();
        var html = await c.GetStringAsync("/");
        Assert.Contains("id=\"menu-button\"", html);
        Assert.Contains("href=\"/Dashboard\"", html);
        Assert.DoesNotContain("module-nav", html);
    }

    [Fact(DisplayName = "Navigation: the dashboard page has no menu and no link to the dispatch form")]
    public async Task Dashboard_HasNoWayToTheForm()
    {
        var c = await DispatcherAsync();
        var html = await c.GetStringAsync("/Dashboard");
        Assert.DoesNotContain("menu-button", html);
        Assert.DoesNotContain("href=\"/\"", html);
        Assert.DoesNotContain("Dispatch Form", html);
    }

    [Fact(DisplayName = "Dashboard: the live-update page script and SignalR hub are served")]
    public async Task Live_Wiring()
    {
        var c = await DispatcherAsync();
        Assert.Equal(HttpStatusCode.OK, (await c.GetAsync("/lib/signalr/signalr.min.js")).StatusCode);
        Assert.Equal(HttpStatusCode.OK, (await c.GetAsync("/js/dashboard.js")).StatusCode);
        var neg = await c.PostAsync("/hubs/dashboard/negotiate?negotiateVersion=1", null);
        Assert.Equal(HttpStatusCode.OK, neg.StatusCode);
    }
}
