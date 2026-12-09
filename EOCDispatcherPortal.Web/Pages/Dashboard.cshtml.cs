using EOCDispatcherPortal.Web.Data;
using EOCDispatcherPortal.Web.Hubs;
using EOCDispatcherPortal.Web.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace EOCDispatcherPortal.Web.Pages;

public record DashboardRow(Site Site, StatusEntry Latest, List<StatusEntry> Earlier, string Status, int StatusRank, SiteTriage? Triage);

public class DashboardModel(
    EocDbContext db, IncidentService incidents, StatusEvaluator evaluator,
    IOptions<EocOptions> options, IHubContext<DashboardHub> hub, TimeProvider time) : PageModel
{
    public const string Unassigned = "_none";

    /// <summary>Assigned To filter: empty = everyone, "_none" = unassigned, otherwise a team name.</summary>
    [BindProperty(SupportsGet = true)] public string? Team { get; set; }
    /// <summary>Statuses to show; none ticked = show all.</summary>
    [BindProperty(SupportsGet = true)] public List<string> Status { get; set; } = [];
    /// <summary>"time" or "status".</summary>
    [BindProperty(SupportsGet = true)] public string Sort { get; set; } = "time";
    /// <summary>"desc" (newest / most severe first) or "asc".</summary>
    [BindProperty(SupportsGet = true)] public string Dir { get; set; } = "desc";

    public Incident? Incident { get; private set; }
    public bool IncidentIsCurrent { get; private set; }
    public List<DashboardRow> Rows { get; private set; } = [];
    public List<DashboardRow> AllRows { get; private set; } = [];
    public List<Site> NotHeardFrom { get; private set; } = [];
    public string[] Teams => options.Value.Teams;
    public string[] Statuses => options.Value.Statuses;

    public async Task OnGetAsync() => await LoadAsync();

    /// <summary>Just the list, for the live refresh.</summary>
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
        // Show the current incident, or the most recent one (marked as closed) when nothing is active.
        Incident = await incidents.GetCurrentAsync();
        IncidentIsCurrent = Incident is not null;
        Incident ??= await incidents.GetLatestAsync();
        if (Incident is null) return;

        var entries = await db.Entries.Where(e => e.IncidentId == Incident.Id)
            .OrderByDescending(e => e.SubmittedUtc).ThenByDescending(e => e.Id).ToListAsync();
        var triage = await db.Triage.Where(t => t.IncidentId == Incident.Id).ToDictionaryAsync(t => t.SiteId);
        var sites = await db.Sites.ToDictionaryAsync(s => s.Id);

        AllRows = entries.GroupBy(e => e.SiteId).Select(g =>
        {
            var latest = g.First();
            var status = evaluator.Evaluate(latest);
            return new DashboardRow(sites[g.Key], latest, g.Skip(1).ToList(), status, evaluator.Rank(status), triage.GetValueOrDefault(g.Key));
        }).ToList();

        IEnumerable<DashboardRow> q = AllRows;
        if (!string.IsNullOrEmpty(Team))
            q = Team == Unassigned ? q.Where(r => r.Triage?.AssignedTo is null) : q.Where(r => r.Triage?.AssignedTo == Team);
        if (Status.Count > 0)
            q = q.Where(r => Status.Contains(r.Status, StringComparer.OrdinalIgnoreCase));

        var asc = Dir == "asc";
        Rows = Sort == "status"
            ? (asc ? q.OrderBy(r => r.StatusRank).ThenBy(r => r.Latest.SubmittedUtc) : q.OrderByDescending(r => r.StatusRank).ThenByDescending(r => r.Latest.SubmittedUtc)).ToList()
            : (asc ? q.OrderBy(r => r.Latest.SubmittedUtc) : q.OrderByDescending(r => r.Latest.SubmittedUtc)).ToList();

        var reported = AllRows.Select(r => r.Site.Id).ToHashSet();
        NotHeardFrom = await db.Sites.Where(s => s.IsActive).OrderBy(s => s.Zone).ThenBy(s => s.Name).ToListAsync();
        NotHeardFrom = NotHeardFrom.Where(s => !reported.Contains(s.Id)).ToList();
    }

    public static string StatusClass(string status) => "st-" + new string(status.ToLowerInvariant().Where(char.IsLetterOrDigit).ToArray());
    public static string Local(DateTime utc) => DateTime.SpecifyKind(utc, DateTimeKind.Utc).ToLocalTime().ToString("M/d h:mm tt");
}
