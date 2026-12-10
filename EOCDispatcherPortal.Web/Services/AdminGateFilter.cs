using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Filters;
using Microsoft.AspNetCore.Mvc.RazorPages;

namespace EOCDispatcherPortal.Web.Services;

/// <summary>
/// Applied to every page under /Admin. Anyone arriving without having typed their name is sent to the name prompt first.
/// The admin pages are not linked from anywhere; this prompt is what stops an accidental visit.
/// </summary>
public class AdminGateFilter : IAsyncPageFilter
{
    public Task OnPageHandlerSelectionAsync(PageHandlerSelectedContext context) => Task.CompletedTask;

    public async Task OnPageHandlerExecutionAsync(PageHandlerExecutingContext context, PageHandlerExecutionDelegate next)
    {
        var request = context.HttpContext.Request;
        var name = AdminSession.Read(request);
        var isEnterPage = string.Equals(context.ActionDescriptor.RelativePath, "/Pages/Admin/Enter.cshtml", StringComparison.OrdinalIgnoreCase);

        if (name is null && !isEnterPage)
        {
            context.Result = new RedirectToPageResult("/Admin/Enter", new { returnUrl = request.Path + request.QueryString });
            return;
        }
        if (context.HandlerInstance is PageModel page)
        {
            page.ViewData["HideMenu"] = true;
            if (name is not null) page.ViewData["AdminName"] = name;
        }
        await next();
    }
}
