using EOCDispatcherPortal.Web.Data;
using Microsoft.EntityFrameworkCore;

namespace EOCDispatcherPortal.Web.Services;

/// <summary>One school's latest report plus what the triage team has added.</summary>
public record DashboardRow(Site Site, StatusEntry Latest, List<StatusEntry> Earlier, string Status, int StatusRank, SiteTriage? Triage);

/// <param name="Incident">The current incident, or the most recent one when nothing is active.</param>
/// <param name="IncidentIsCurrent">False when the incident shown is closed or has gone quiet.</param>
/// <param name="Rows">Every school that has reported in this incident. Unfiltered.</param>
/// <param name="NotHeardFrom">Active schools with no report in this incident.</param>
/// <param name="AttentionRank">Statuses at or above this rank (Urgent and Immediate) need attention.</param>
public record DashboardData(Incident? Incident, bool IncidentIsCurrent, List<DashboardRow> Rows, List<Site> NotHeardFrom, int AttentionRank);

/// <summary>Loads what the dashboard and its pop-out windows show.</summary>
public class DashboardService(EocDbContext db, IncidentService incidents, StatusEvaluator evaluator)
{
    public async Task<DashboardData> LoadAsync()
    {
        var attention = evaluator.Rank("Urgent");
        var incident = await incidents.GetCurrentAsync();
        var current = incident is not null;
        incident ??= await incidents.GetLatestAsync();
        if (incident is null) return new DashboardData(null, false, [], await ActiveSitesAsync(), attention);

        var entries = await db.Entries.Where(e => e.IncidentId == incident.Id)
            .OrderByDescending(e => e.SubmittedUtc).ThenByDescending(e => e.Id).ToListAsync();
        var triage = await db.Triage.Where(t => t.IncidentId == incident.Id).ToDictionaryAsync(t => t.SiteId);
        var sites = await db.Sites.ToDictionaryAsync(s => s.Id);

        var rows = entries.GroupBy(e => e.SiteId).Select(g =>
        {
            var latest = g.First();
            var status = evaluator.Evaluate(latest);
            return new DashboardRow(sites[g.Key], latest, g.Skip(1).ToList(), status, evaluator.Rank(status), triage.GetValueOrDefault(g.Key));
        }).ToList();

        var reported = rows.Select(r => r.Site.Id).ToHashSet();
        var notHeard = (await ActiveSitesAsync()).Where(s => !reported.Contains(s.Id)).ToList();
        return new DashboardData(incident, current, rows, notHeard, attention);
    }

    private Task<List<Site>> ActiveSitesAsync() =>
        db.Sites.Where(s => s.IsActive).OrderBy(s => s.Zone).ThenBy(s => s.Name).ToListAsync();
}
