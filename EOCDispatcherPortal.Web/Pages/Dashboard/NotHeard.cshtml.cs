using EOCDispatcherPortal.Web.Data;
using EOCDispatcherPortal.Web.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;

namespace EOCDispatcherPortal.Web.Pages.Dashboard;

/// <summary>Pop-out window: every school that has not reported in the current incident, grouped by zone.</summary>
public class NotHeardModel(DashboardService dashboard) : PageModel
{
    public Incident? Incident { get; private set; }
    public List<Site> Sites { get; private set; } = [];

    public async Task OnGetAsync() => await LoadAsync();

    public async Task<IActionResult> OnGetContentAsync()
    {
        await LoadAsync();
        return Partial("_NotHeardList", this);
    }

    private async Task LoadAsync()
    {
        var data = await dashboard.LoadAsync();
        Incident = data.Incident;
        Sites = data.NotHeardFrom;
    }
}
