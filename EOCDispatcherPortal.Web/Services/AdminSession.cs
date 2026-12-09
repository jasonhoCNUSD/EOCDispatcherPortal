using System.Net;

namespace EOCDispatcherPortal.Web.Services;

/// <summary>
/// Who is using the admin pages. There is no password: the person types their name so the audit trail says who made each change.
/// This is a guard against jumping into the wrong area by accident, not security.
/// </summary>
public static class AdminSession
{
    public const string CookieName = "eoc_admin";

    public static string? Read(HttpRequest request) =>
        request.Cookies.TryGetValue(CookieName, out var raw) && !string.IsNullOrWhiteSpace(raw) ? WebUtility.UrlDecode(raw).Trim() : null;

    public static void Write(HttpResponse response, string name) =>
        response.Cookies.Append(CookieName, WebUtility.UrlEncode(name), new CookieOptions
        {
            Expires = DateTimeOffset.UtcNow.AddHours(12),
            HttpOnly = true,
            IsEssential = true,
            SameSite = SameSiteMode.Lax,
        });

    public static void Clear(HttpResponse response) => response.Cookies.Delete(CookieName);
}
