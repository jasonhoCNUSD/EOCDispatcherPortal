using EOCDispatcherPortal.Web.Data;
using EOCDispatcherPortal.Web.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;

namespace EOCDispatcherPortal.Web.Pages.Dashboard;

/// <summary>Pop-out window: every school that has reported, with its latest status. Most severe first, then newest.</summary>
public class HeardModel(DashboardService dashboard) : PageModel
{
    public Incident? Incident { get; private set; }
    public List<DashboardRow> Rows { get; private set; } = [];

    public async Task OnGetAsync() => await LoadAsync();

    public async Task<IActionResult> OnGetContentAsync()
    {
        await LoadAsync();
        return Partial("_HeardList", this);
    }

    private async Task LoadAsync()
    {
        var data = await dashboard.LoadAsync();
        Incident = data.Incident;
        Rows = data.Rows.OrderByDescending(r => r.StatusRank).ThenByDescending(r => r.Latest.SubmittedUtc).ToList();
    }
}
