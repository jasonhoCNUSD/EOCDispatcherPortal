using EOCDispatcherPortal.Web.Data;
using EOCDispatcherPortal.Web.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;
using Microsoft.EntityFrameworkCore;

namespace EOCDispatcherPortal.Web.Pages;

/// <summary>The checklist on its own, for the pop-out window. The ticks and notes live in the browser, not here.</summary>
public class ChecklistModel(EocDbContext db) : PageModel
{
    public List<Site> Sites { get; private set; } = [];

    public async Task<IActionResult> OnGetAsync()
    {
        var me = DispatcherSession.Read(Request);
        if (me is null) return RedirectToPage("/Dispatch/Setup");
        Sites = await db.Sites.Where(s => s.IsActive && me.Zones.Contains(s.Zone))
            .OrderBy(s => s.Zone).ThenBy(s => s.Name).ToListAsync();
        return Page();
    }
}
