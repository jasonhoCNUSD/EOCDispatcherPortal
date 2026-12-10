using EOCDispatcherPortal.Web.Data;
using EOCDispatcherPortal.Web.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace EOCDispatcherPortal.Web.Pages.Admin;

/// <summary>One report in the printout, with the status it worked out to when it was filed.</summary>
public record ReportLine(StatusEntry Entry, string Status);

/// <summary>Everything that happened at one site during the incident, oldest report first.</summary>
public record ReportSite(int SiteId, string Name, int Zone, List<ReportLine> Lines, SiteTriage? Triage, string FinalStatus);

public record ReportZone(int Zone, List<ReportSite> Sites);

/// <summary>
/// A printable record of one incident: every report, oldest first, grouped by zone and then by site name. The page is
/// plain HTML with print styles, so the browser's Print dialog ("Save as PDF") makes the PDF and nothing extra has to be
/// installed on the offline server.
/// </summary>
public class IncidentReportModel(EocDbContext db, StatusEvaluator evaluator, IOptions<EocOptions> options) : PageModel
{
    public Incident Incident { get; private set; } = null!;
    public List<ReportZone> Zones { get; private set; } = [];
    /// <summary>Active sites with no report in this incident, in zone then name order.</summary>
    public List<Site> NotHeardFrom { get; private set; } = [];
    public int ReportCount { get; private set; }
    public string[] Statuses => options.Value.Statuses;

    /// <summary>How many sites ended the incident at each status, most severe first.</summary>
    public IEnumerable<(string Status, int Count)> FinalCounts =>
        Statuses.Reverse().Select(s => (s, Zones.SelectMany(z => z.Sites).Count(x => x.FinalStatus == s)));

    public async Task<IActionResult> OnGetAsync(int id)
    {
        var incident = await db.Incidents.FindAsync(id);
        if (incident is null) return NotFound();
        Incident = incident;

        var entries = await db.Entries.Where(e => e.IncidentId == id)
            .OrderBy(e => e.SubmittedUtc).ThenBy(e => e.Id).ToListAsync();
        var triage = (await db.Triage.Where(t => t.IncidentId == id).ToListAsync()).ToDictionary(t => t.SiteId);
        ReportCount = entries.Count;

        var sites = entries.GroupBy(e => e.SiteId).Select(g =>
        {
            var lines = g.Select(e => new ReportLine(e, evaluator.Evaluate(e))).ToList();
            var last = g.Last(); // the name and zone as of the newest report
            return new ReportSite(g.Key, last.SiteName, last.Zone, lines, triage.GetValueOrDefault(g.Key), lines[^1].Status);
        });

        Zones = sites.GroupBy(s => s.Zone).OrderBy(g => g.Key)
            .Select(g => new ReportZone(g.Key, g.OrderBy(s => s.Name, StringComparer.CurrentCultureIgnoreCase).ToList())).ToList();

        var heard = entries.Select(e => e.SiteId).ToHashSet();
        NotHeardFrom = (await db.Sites.Where(s => s.IsActive && !heard.Contains(s.Id)).ToListAsync())
            .OrderBy(s => s.Zone).ThenBy(s => s.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
        return Page();
    }

    public static string Local(DateTime utc) => DateTime.SpecifyKind(utc, DateTimeKind.Utc).ToLocalTime().ToString("ddd M/d h:mm tt");
    public static string LocalFull(DateTime utc) => DateTime.SpecifyKind(utc, DateTimeKind.Utc).ToLocalTime().ToString("dddd, MMMM d, yyyy h:mm tt");

    /// <summary>The answers worth printing for a report: only the ones the dispatcher actually gave.</summary>
    public static IEnumerable<(string Label, string Value)> Details(StatusEntry e)
    {
        static string YN(bool b) => b ? "Yes" : "No";
        if (e.PeopleOnSite is not null) yield return ("People on site", e.PeopleOnSite);
        if (e.MajorInjuries is { } mi) yield return ("Major injuries", YN(mi) + (e.InjuryDetails is null ? "" : " — " + e.InjuryDetails));
        if (e.Trapped is { } tr) yield return ("Anyone trapped", YN(tr) + (e.TrappedLocation is null ? "" : " — " + e.TrappedLocation));
        if (e.CanRemainOnSite is { } cr) yield return ("Can safely remain on site", YN(cr) + (e.EvacuationLocation is null ? "" : " — evacuating to " + e.EvacuationLocation));
        if (e.MajorPropertyDamage is { } pd) yield return ("Major property damage", YN(pd));
        if (e.DispatchNotes is not null) yield return ("Update", e.DispatchNotes);
        if (e.UnmetNeeds is not null) yield return ("Needs", e.UnmetNeeds);
    }
}
