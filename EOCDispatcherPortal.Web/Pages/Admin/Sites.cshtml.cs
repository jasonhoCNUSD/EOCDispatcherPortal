using EOCDispatcherPortal.Web.Data;
using EOCDispatcherPortal.Web.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace EOCDispatcherPortal.Web.Pages.Admin;

public class SitesModel(EocDbContext db, AuditService audit, IOptions<EocOptions> options) : PageModel
{
    public List<Site> Sites { get; private set; } = [];
    public int[] Zones => options.Value.Zones;
    [TempData] public string? Message { get; set; }
    [TempData] public string? Error { get; set; }

    private string Actor => AdminSession.Read(Request)!;

    public async Task OnGetAsync() =>
        Sites = await db.Sites.OrderBy(s => s.Zone).ThenBy(s => s.Name).ToListAsync();

    /// <summary>Why this name or zone is not acceptable, or null when it is fine.</summary>
    private async Task<string?> CheckAsync(string name, int zone, int? ownId)
    {
        if (name.Length == 0) return "Please type a name.";
        if (name.Length > 100) return "That name is too long (100 characters at most).";
        if (!Zones.Contains(zone)) return "Please choose one of the zones.";
        var names = await db.Sites.Where(s => s.Id != ownId).Select(s => s.Name).ToListAsync();
        return names.Any(n => string.Equals(n, name, StringComparison.OrdinalIgnoreCase)) ? $"There is already a site called \"{name}\"." : null;
    }

    public async Task<IActionResult> OnPostAddAsync(string? name, int zone)
    {
        name = (name ?? "").Trim();
        if (await CheckAsync(name, zone, null) is { } problem) { Error = problem; return RedirectToPage(); }
        db.Sites.Add(new Site { Name = name, Zone = zone, IsActive = true });
        audit.Add(Actor, "Added a site", $"\"{name}\" in Zone {zone}");
        await db.SaveChangesAsync();
        Message = $"Added {name}.";
        return RedirectToPage();
    }

    public async Task<IActionResult> OnPostSaveAsync(int id, string? name, int zone, bool active)
    {
        var site = await db.Sites.FindAsync(id);
        if (site is null) return NotFound();
        name = (name ?? "").Trim();
        if (await CheckAsync(name, zone, id) is { } problem) { Error = problem; return RedirectToPage(); }

        var changes = new List<string>();
        if (site.Name != name) changes.Add($"renamed \"{site.Name}\" to \"{name}\"");
        if (site.Zone != zone) changes.Add($"moved from Zone {site.Zone} to Zone {zone}");
        if (site.IsActive != active) changes.Add(active ? "shown on the form again" : "hidden from the form");
        if (changes.Count == 0) { Message = "Nothing to change."; return RedirectToPage(); }

        audit.Add(Actor, "Changed a site", $"\"{site.Name}\": {string.Join("; ", changes)}");
        site.Name = name; site.Zone = zone; site.IsActive = active;
        await db.SaveChangesAsync();
        Message = $"Saved {name}.";
        return RedirectToPage();
    }
}
