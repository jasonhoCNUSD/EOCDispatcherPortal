using EOCDispatcherPortal.Web.Data;
using EOCDispatcherPortal.Web.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;
using Microsoft.EntityFrameworkCore;

namespace EOCDispatcherPortal.Web.Pages;

/// <summary>What the checklist panel needs: the dispatcher's schools, the school just saved (to tick it), and whether it is the pop-out window.</summary>
public record ChecklistPanel(List<Site> Sites, int? SavedSiteId, bool Popup);

public class IndexModel(EocDbContext db, IncidentService incidents, EntryService entries) : PageModel
{
    [BindProperty] public EntryForm Input { get; set; } = new();

    public DispatcherSession Me { get; private set; } = null!;
    public List<Site> Sites { get; private set; } = [];
    public string? Saved { get; private set; }
    /// <summary>The site just saved, so the checklist can tick it.</summary>
    public int? SavedSiteId { get; private set; }
    public string? PrefilledFrom { get; private set; }

    /// <summary>Sends the dispatcher to setup if they have not done it (or must confirm their name for a new incident).</summary>
    private async Task<IActionResult?> EnsureDispatcherAsync()
    {
        var me = DispatcherSession.Read(Request);
        if (me is null) return RedirectToPage("/Dispatch/Setup");
        var current = await incidents.GetCurrentAsync();
        if (current is not null && me.ConfirmedIncidentId != current.Id)
            return RedirectToPage("/Dispatch/Setup", new { incident = "new" });
        Me = me;
        Sites = await db.Sites.Where(s => s.IsActive && me.Zones.Contains(s.Zone))
            .OrderBy(s => s.Zone).ThenBy(s => s.Name).ToListAsync();
        return null;
    }

    public async Task<IActionResult> OnGetAsync(int? from)
    {
        if (await EnsureDispatcherAsync() is { } redirect) return redirect;
        Saved = TempData["Saved"] as string;
        SavedSiteId = TempData["SavedSiteId"] as int?;

        // "Update from this entry": start a new report with the answers of an earlier one in the current incident.
        if (from is int id && await incidents.GetCurrentAsync() is { } current)
        {
            var e = await db.Entries.FirstOrDefaultAsync(x => x.Id == id && x.IncidentId == current.Id);
            if (e is not null)
            {
                Input = ToForm(e);
                PrefilledFrom = $"{e.SiteName} ({e.SubmittedUtc.ToLocalTime():h:mm tt})";
            }
        }
        return Page();
    }

    public async Task<IActionResult> OnPostAsync()
    {
        if (await EnsureDispatcherAsync() is { } redirect) return redirect;
        if (Input.SiteId is null || !Sites.Any(s => s.Id == Input.SiteId))
        {
            ModelState.AddModelError("Input.SiteId", "Please choose a school or site.");
            return Page();
        }

        var entry = await entries.SaveAsync(Input, Me);
        if (entry is null)
        {
            ModelState.AddModelError("Input.SiteId", "Please choose a school or site.");
            return Page();
        }

        Me.ConfirmedIncidentId = entry.IncidentId;
        Me.Write(Response);
        TempData["Saved"] = $"Saved: {entry.SiteName} ({entry.ReportType}).";
        TempData["SavedSiteId"] = entry.SiteId;
        return RedirectToPage();
    }

    /// <summary>Used by the form: what would this site's next report be, and what did the last one say?</summary>
    public async Task<IActionResult> OnGetLatestAsync(int siteId)
    {
        var type = await entries.NextReportTypeAsync(siteId);
        var current = await incidents.GetCurrentAsync();
        StatusEntry? last = current is null ? null : await db.Entries
            .Where(e => e.IncidentId == current.Id && e.SiteId == siteId)
            .OrderByDescending(e => e.Id).FirstOrDefaultAsync();
        return new JsonResult(new { reportType = type.ToString(), last = last is null ? null : ToForm(last) });
    }

    private static EntryForm ToForm(StatusEntry e) => new()
    {
        SiteId = e.SiteId,
        PeopleOnSite = e.PeopleOnSite,
        MajorInjuries = e.MajorInjuries,
        InjuryDetails = e.InjuryDetails,
        Trapped = e.Trapped,
        TrappedLocation = e.TrappedLocation,
        CanRemainOnSite = e.CanRemainOnSite,
        EvacuationLocation = e.EvacuationLocation,
        MajorPropertyDamage = e.MajorPropertyDamage,
        DispatchNotes = e.DispatchNotes,
        UnmetNeeds = e.UnmetNeeds,
    };
}
