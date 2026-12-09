using EOCDispatcherPortal.Web.Data;
using EOCDispatcherPortal.Web.Hubs;
using EOCDispatcherPortal.Web.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace EOCDispatcherPortal.Web.Pages;

public class DashboardModel(
    DashboardService dashboard, EocDbContext db, IncidentService incidents,
    IOptions<EocOptions> options, IHubContext<DashboardHub> hub, TimeProvider time) : PageModel
{
    public const string Unassigned = "_none";

    /// <summary>The tab: empty = All, "_none" = Unassigned, otherwise a team name.</summary>
    [BindProperty(SupportsGet = true)] public string? Team { get; set; }
    /// <summary>Statuses to show; none ticked = show all.</summary>
    [BindProperty(SupportsGet = true)] public List<string> Status { get; set; } = [];
    /// <summary>"time" or "status".</summary>
    [BindProperty(SupportsGet = true)] public string Sort { get; set; } = "time";
    /// <summary>"desc" (newest / most severe first) or "asc".</summary>
    [BindProperty(SupportsGet = true)] public string Dir { get; set; } = "desc";
    /// <summary>"compact" (one line per school, click to open) or "detail" (everything shown).</summary>
    [BindProperty(SupportsGet = true)] public string View { get; set; } = "compact";

    public Incident? Incident { get; private set; }
    public bool IncidentIsCurrent { get; private set; }
    public List<DashboardRow> Rows { get; private set; } = [];
    public List<DashboardRow> AllRows { get; private set; } = [];
    public List<Site> NotHeardFrom { get; private set; } = [];
    private int _attentionRank;

    public string[] Teams => options.Value.Teams;
    public string[] Statuses => options.Value.Statuses;

    /// <summary>The personal watchlist tab. Each browser keeps its own list of site ids in the <see cref="WatchCookie"/> cookie.</summary>
    public const string WatchTab = "_watch";
    public const string WatchCookie = "eoc_watch";

    private HashSet<int>? _watched;
    /// <summary>The sites this browser is watching (never sent anywhere else; not shared with other dispatchers).</summary>
    public HashSet<int> Watched => _watched ??= ParseWatch(Request.Cookies[WatchCookie]);

    public static HashSet<int> ParseWatch(string? cookie) =>
        (cookie ?? "").Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Select(p => int.TryParse(p, out var n) ? n : 0).Where(n => n > 0).ToHashSet();

    /// <summary>Sites on the watchlist that have no report in this incident yet.</summary>
    public IEnumerable<Site> WatchedNotHeard => NotHeardFrom.Where(s => Watched.Contains(s.Id));

    /// <summary>The tabs, in order: value, label.</summary>
    public IEnumerable<(string Value, string Label)> Tabs =>
        new[] { ("", "All"), (WatchTab, "Watchlist"), (Unassigned, "Unassigned") }.Concat(Teams.Select(t => (t, t)));

    private IEnumerable<DashboardRow> InTab(string? team) =>
        string.IsNullOrEmpty(team) ? AllRows
        : team == WatchTab ? AllRows.Where(r => Watched.Contains(r.Site.Id))
        : team == Unassigned ? AllRows.Where(r => r.Triage?.AssignedTo is null)
        : AllRows.Where(r => r.Triage?.AssignedTo == team);

    public int CountInTab(string team) => InTab(team).Count();
    public int AttentionInTab(string team) => InTab(team).Count(r => r.StatusRank >= _attentionRank);

    public async Task OnGetAsync() => await LoadAsync();

    /// <summary>Just the tabs and list, for the live refresh.</summary>
    public async Task<IActionResult> OnGetRowsAsync()
    {
        await LoadAsync();
        return Partial("_Rows", this);
    }

    public async Task<IActionResult> OnPostTriageAsync(int siteId, string? assignedTo, string? assignedIndividual, string? notes)
    {
        var incident = await incidents.GetLatestAsync();
        if (incident is null || !await db.Sites.AnyAsync(s => s.Id == siteId)) return NotFound();

        static string? Clean(string? s, int max) { s = s?.Trim(); return string.IsNullOrEmpty(s) ? null : s.Length > max ? s[..max] : s; }
        var team = Teams.FirstOrDefault(t => t.Equals(assignedTo?.Trim(), StringComparison.OrdinalIgnoreCase));

        var t = await db.Triage.FirstOrDefaultAsync(x => x.IncidentId == incident.Id && x.SiteId == siteId);
        if (t is null) db.Triage.Add(t = new SiteTriage { IncidentId = incident.Id, SiteId = siteId });
        t.AssignedTo = team;
        t.AssignedIndividual = Clean(assignedIndividual, 100);
        t.Notes = Clean(notes, 4000);
        t.UpdatedUtc = time.GetUtcNow().UtcDateTime;
        await db.SaveChangesAsync();

        await hub.Clients.All.SendAsync("TriageChanged", siteId);
        return new NoContentResult();
    }

    private async Task LoadAsync()
    {
        if (View != "detail") View = "compact";
        var data = await dashboard.LoadAsync();
        Incident = data.Incident;
        IncidentIsCurrent = data.IncidentIsCurrent;
        AllRows = data.Rows;
        NotHeardFrom = data.NotHeardFrom;
        _attentionRank = data.AttentionRank;

        IEnumerable<DashboardRow> q = InTab(Team);
        if (Status.Count > 0)
            q = q.Where(r => Status.Contains(r.Status, StringComparer.OrdinalIgnoreCase));

        var asc = Dir == "asc";
        Rows = Sort == "status"
            ? (asc ? q.OrderBy(r => r.StatusRank).ThenBy(r => r.Latest.SubmittedUtc) : q.OrderByDescending(r => r.StatusRank).ThenByDescending(r => r.Latest.SubmittedUtc)).ToList()
            : (asc ? q.OrderBy(r => r.Latest.SubmittedUtc) : q.OrderByDescending(r => r.Latest.SubmittedUtc)).ToList();
    }

    public static string StatusClass(string status) => "st-" + new string(status.ToLowerInvariant().Where(char.IsLetterOrDigit).ToArray());
    public static string Local(DateTime utc) => DateTime.SpecifyKind(utc, DateTimeKind.Utc).ToLocalTime().ToString("M/d h:mm tt");
    /// <summary>Time only for today, date and time for earlier days: short enough for a one-line row.</summary>
    public static string Short(DateTime utc)
    {
        var l = DateTime.SpecifyKind(utc, DateTimeKind.Utc).ToLocalTime();
        return l.Date == DateTime.Now.Date ? l.ToString("h:mm tt") : l.ToString("M/d h:mm tt");
    }
}
