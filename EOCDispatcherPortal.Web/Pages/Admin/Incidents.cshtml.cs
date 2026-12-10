using EOCDispatcherPortal.Web.Data;
using EOCDispatcherPortal.Web.Hubs;
using EOCDispatcherPortal.Web.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace EOCDispatcherPortal.Web.Pages.Admin;

public record IncidentRow(Incident Incident, int Reports, bool IsLatest, string State);

public class IncidentsModel(EocDbContext db, AuditService audit, IHubContext<DashboardHub> hub, IOptions<EocOptions> options, TimeProvider time) : PageModel
{
    public List<IncidentRow> Rows { get; private set; } = [];
    public int GapDays => options.Value.NewIncidentAfterDays;
    [TempData] public string? Message { get; set; }
    [TempData] public string? Error { get; set; }

    private string Actor => AdminSession.Read(Request)!;

    public async Task OnGetAsync()
    {
        var incidents = await db.Incidents.OrderByDescending(i => i.Id).ToListAsync();
        var counts = await db.Entries.GroupBy(e => e.IncidentId).Select(g => new { g.Key, N = g.Count() }).ToDictionaryAsync(x => x.Key, x => x.N);
        var now = time.GetUtcNow().UtcDateTime;
        Rows = incidents.Select((i, n) => new IncidentRow(i, counts.GetValueOrDefault(i.Id), n == 0,
            i.ClosedUtc is not null ? "Closed"
            : IncidentPolicy.IsActive(i, now, options.Value.NewIncidentAfterDays) ? "Open"
            : "Open, but quiet (the next report starts a new incident)")).ToList();
    }

    public async Task<IActionResult> OnPostRenameAsync(int id, string? name)
    {
        var incident = await db.Incidents.FindAsync(id);
        if (incident is null) return NotFound();
        name = (name ?? "").Trim();
        if (name.Length == 0) { Error = "Please type a name for the incident."; return RedirectToPage(); }
        if (name.Length > 200) name = name[..200].TrimEnd();
        if (!IncidentPolicy.IsValidName(name))
        {
            Error = "The name must start with the date as year-month-day, like 2026-12-08, followed by whatever you like (for example 2026-12-08 Corona Wilderness Fire).";
            return RedirectToPage();
        }
        if (name == incident.Name) { Message = "Nothing to change."; return RedirectToPage(); }

        audit.Add(Actor, "Renamed an incident", $"\"{incident.Name}\" to \"{name}\"");
        incident.Name = name;
        await db.SaveChangesAsync();
        await hub.Clients.All.SendAsync("IncidentChanged");
        Message = $"Renamed to {name}.";
        return RedirectToPage();
    }

    public async Task<IActionResult> OnPostCloseAsync(int id)
    {
        var incident = await db.Incidents.FindAsync(id);
        if (incident is null) return NotFound();
        if (incident.ClosedUtc is not null) { Message = "That incident is already closed."; return RedirectToPage(); }

        incident.ClosedUtc = time.GetUtcNow().UtcDateTime;
        audit.Add(Actor, "Closed an incident", $"\"{incident.Name}\". The next report starts a new incident.");
        await db.SaveChangesAsync();
        await hub.Clients.All.SendAsync("IncidentChanged");
        Message = $"Closed {incident.Name}. The next report starts a new incident.";
        return RedirectToPage();
    }

    public async Task<IActionResult> OnPostReopenAsync(int id)
    {
        var incident = await db.Incidents.FindAsync(id);
        if (incident is null) return NotFound();
        if (incident.ClosedUtc is null) { Message = "That incident is already open."; return RedirectToPage(); }
        if (id != await db.Incidents.MaxAsync(i => i.Id))
        {
            Error = "A newer incident has started, so this one cannot be reopened.";
            return RedirectToPage();
        }

        incident.ClosedUtc = null;
        incident.ReopenedUtc = time.GetUtcNow().UtcDateTime;
        audit.Add(Actor, "Reopened an incident", $"\"{incident.Name}\"");
        await db.SaveChangesAsync();
        await hub.Clients.All.SendAsync("IncidentChanged");
        Message = $"Reopened {incident.Name}. New reports will join it.";
        return RedirectToPage();
    }
}
