using EOCDispatcherPortal.Web.Data;
using EOCDispatcherPortal.Web.Hubs;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace EOCDispatcherPortal.Web.Services;

/// <summary>What a dispatcher types in. Nothing is required except choosing a site.</summary>
public class EntryForm
{
    public int? SiteId { get; set; }
    public string? PeopleOnSite { get; set; }
    public bool? MajorInjuries { get; set; }
    public string? InjuryDetails { get; set; }
    public bool? Trapped { get; set; }
    public string? TrappedLocation { get; set; }
    public bool? CanRemainOnSite { get; set; }
    public string? EvacuationLocation { get; set; }
    public bool? MajorPropertyDamage { get; set; }
    public string? DispatchNotes { get; set; }
    public string? UnmetNeeds { get; set; }

    private static string? Clean(string? s) => string.IsNullOrWhiteSpace(s) ? null : s.Trim();

    /// <summary>Trims text and drops follow-up answers whose question was not asked (the form hides them).</summary>
    public void Normalize()
    {
        PeopleOnSite = Clean(PeopleOnSite);
        DispatchNotes = Clean(DispatchNotes);
        UnmetNeeds = Clean(UnmetNeeds);
        InjuryDetails = MajorInjuries == true ? Clean(InjuryDetails) : null;
        TrappedLocation = Trapped == true ? Clean(TrappedLocation) : null;
        EvacuationLocation = CanRemainOnSite == false ? Clean(EvacuationLocation) : null;
    }
}

public class EntryService(EocDbContext db, IncidentService incidents, IHubContext<DashboardHub> hub, TimeProvider time)
{
    /// <summary>Appends a report. Returns null if the site does not exist.</summary>
    public async Task<StatusEntry?> SaveAsync(EntryForm form, DispatcherSession dispatcher)
    {
        form.Normalize();
        var site = form.SiteId is int id ? await db.Sites.FindAsync(id) : null;
        if (site is null) return null;

        var incident = await incidents.GetOrStartAsync();
        var hasEarlier = await db.Entries.AnyAsync(e => e.IncidentId == incident.Id && e.SiteId == site.Id);
        var now = time.GetUtcNow().UtcDateTime;

        var entry = new StatusEntry
        {
            IncidentId = incident.Id,
            SiteId = site.Id,
            SiteName = site.Name,
            Zone = site.Zone,
            SubmittedUtc = now,
            DispatcherName = dispatcher.Name,
            Seat = dispatcher.Seat,
            DispatcherLabel = IncidentPolicy.Label(dispatcher.Seat, site.Zone),
            ReportType = hasEarlier ? ReportType.Update : ReportType.Initial,
            PeopleOnSite = form.PeopleOnSite,
            MajorInjuries = form.MajorInjuries,
            InjuryDetails = form.InjuryDetails,
            Trapped = form.Trapped,
            TrappedLocation = form.TrappedLocation,
            CanRemainOnSite = form.CanRemainOnSite,
            EvacuationLocation = form.EvacuationLocation,
            MajorPropertyDamage = form.MajorPropertyDamage,
            DispatchNotes = form.DispatchNotes,
            UnmetNeeds = form.UnmetNeeds,
        };
        db.Entries.Add(entry);
        incident.LastEntryUtc = now;
        await db.SaveChangesAsync();

        await hub.Clients.All.SendAsync("EntryAdded", entry.Id);
        return entry;
    }

    /// <summary>Would a report for this site right now be an Initial or an Update?</summary>
    public async Task<ReportType> NextReportTypeAsync(int siteId)
    {
        var current = await incidents.GetCurrentAsync();
        if (current is null) return ReportType.Initial;
        return await db.Entries.AnyAsync(e => e.IncidentId == current.Id && e.SiteId == siteId) ? ReportType.Update : ReportType.Initial;
    }
}
