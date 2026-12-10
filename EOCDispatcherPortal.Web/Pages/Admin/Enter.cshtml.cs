using EOCDispatcherPortal.Web.Data;
using EOCDispatcherPortal.Web.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;

namespace EOCDispatcherPortal.Web.Pages.Admin;

public class EnterModel(EocDbContext db, AuditService audit) : PageModel
{
    [BindProperty] public string Name { get; set; } = "";
    [BindProperty(SupportsGet = true)] public string? ReturnUrl { get; set; }
    public string? Error { get; private set; }

    public void OnGet() =>
        Name = AdminSession.Read(Request) ?? DispatcherSession.Read(Request)?.Name ?? "";

    public async Task<IActionResult> OnPostAsync()
    {
        Name = (Name ?? "").Trim();
        if (Name.Length == 0)
        {
            Error = "Please type your full name.";
            return Page();
        }
        if (Name.Length > 100) Name = Name[..100];

        AdminSession.Write(Response, Name);
        audit.Add(Name, "Entered the admin pages", "");
        await db.SaveChangesAsync();

        // Only ever go back to another admin page.
        var back = ReturnUrl is { } r && r.StartsWith("/Admin", StringComparison.OrdinalIgnoreCase) && !r.StartsWith("//") ? r : "/Admin";
        return LocalRedirect(back);
    }
}
