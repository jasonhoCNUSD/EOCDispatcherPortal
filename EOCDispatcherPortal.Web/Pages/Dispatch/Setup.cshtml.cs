using EOCDispatcherPortal.Web.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;
using Microsoft.Extensions.Options;

namespace EOCDispatcherPortal.Web.Pages.Dispatch;

public class SetupModel(IOptions<EocOptions> options, IncidentService incidents) : PageModel
{
    [BindProperty] public string Name { get; set; } = "";
    [BindProperty] public int Seat { get; set; }
    [BindProperty] public List<int> Zones { get; set; } = [];

    public int[] AllZones => options.Value.Zones;
    public bool NewIncident { get; private set; }
    public string? Error { get; private set; }

    public void OnGet(string? incident)
    {
        NewIncident = incident == "new";
        var s = DispatcherSession.Read(Request);
        Name = s?.Name ?? "";
        Seat = s?.Seat ?? AllZones.First();
        Zones = s?.Zones ?? [Seat];
    }

    public async Task<IActionResult> OnPostAsync()
    {
        Name = (Name ?? "").Trim();
        Zones = Zones.Where(AllZones.Contains).Distinct().ToList();
        if (Name.Length == 0 || !AllZones.Contains(Seat))
        {
            Error = Name.Length == 0 ? "Please type your full name." : "Please choose your dispatcher number.";
            if (!AllZones.Contains(Seat)) Seat = AllZones.First();
            if (Zones.Count == 0) Zones = [Seat];
            return Page();
        }
        if (Zones.Count == 0) Zones = [Seat];

        new DispatcherSession
        {
            Name = Name,
            Seat = Seat,
            Zones = Zones,
            ConfirmedIncidentId = (await incidents.GetCurrentAsync())?.Id,
        }.Write(Response);
        return RedirectToPage("/Index");
    }
}
