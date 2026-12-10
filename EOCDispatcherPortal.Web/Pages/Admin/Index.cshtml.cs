using EOCDispatcherPortal.Web.Data;
using EOCDispatcherPortal.Web.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;
using Microsoft.EntityFrameworkCore;

namespace EOCDispatcherPortal.Web.Pages.Admin;

public class IndexModel(EocDbContext db, AuditService audit) : PageModel
{
    public int SiteCount { get; private set; }
    public int HiddenCount { get; private set; }
    public int IncidentCount { get; private set; }

    public async Task OnGetAsync()
    {
        SiteCount = await db.Sites.CountAsync(s => s.IsActive);
        HiddenCount = await db.Sites.CountAsync(s => !s.IsActive);
        IncidentCount = await db.Incidents.CountAsync();
    }

    public async Task<IActionResult> OnPostLeaveAsync()
    {
        if (AdminSession.Read(Request) is { } who)
        {
            audit.Add(who, "Left the admin pages", "");
            await db.SaveChangesAsync();
        }
        AdminSession.Clear(Response);
        return Redirect("/Dashboard");
    }
}
