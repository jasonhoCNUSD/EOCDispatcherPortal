using EOCDispatcherPortal.Web.Data;
using Microsoft.AspNetCore.Mvc.RazorPages;
using Microsoft.EntityFrameworkCore;

namespace EOCDispatcherPortal.Web.Pages.Admin;

public class AuditModel(EocDbContext db) : PageModel
{
    public const int Limit = 300;
    public List<AuditEntry> Entries { get; private set; } = [];

    public async Task OnGetAsync() =>
        Entries = await db.Audit.OrderByDescending(a => a.AtUtc).ThenByDescending(a => a.Id).Take(Limit).ToListAsync();
}
