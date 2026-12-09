using EOCDispatcherPortal.Web.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace EOCDispatcherPortal.Web.Services;

public class IncidentService(EocDbContext db, IOptions<EocOptions> options, TimeProvider time)
{
    private int Gap => options.Value.NewIncidentAfterDays;

    public Task<Incident?> GetLatestAsync() => db.Incidents.OrderByDescending(i => i.Id).FirstOrDefaultAsync();

    /// <summary>The incident new reports would join right now, or null if the next report would start a new one.</summary>
    public async Task<Incident?> GetCurrentAsync()
    {
        var latest = await GetLatestAsync();
        return IncidentPolicy.IsActive(latest, time.GetUtcNow().UtcDateTime, Gap) ? latest : null;
    }

    /// <summary>The current incident, starting a new one first if there isn't one.</summary>
    public async Task<Incident> GetOrStartAsync()
    {
        var latest = await GetLatestAsync();
        var now = time.GetUtcNow();
        if (IncidentPolicy.IsActive(latest, now.UtcDateTime, Gap)) return latest!;

        // An incident nobody closed that has gone quiet is closed automatically, as of its last report.
        if (latest is { ClosedUtc: null }) latest.ClosedUtc = IncidentPolicy.LastActivity(latest);

        var incident = new Incident
        {
            Name = IncidentPolicy.DefaultName(time.GetLocalNow()),
            StartedUtc = now.UtcDateTime,
            LastEntryUtc = now.UtcDateTime,
        };
        db.Incidents.Add(incident);
        await db.SaveChangesAsync();
        return incident;
    }
}
