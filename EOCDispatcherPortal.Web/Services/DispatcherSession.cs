using System.Net;
using System.Text.Json;

namespace EOCDispatcherPortal.Web.Services;

/// <summary>Who is dispatching on this browser: remembered in a cookie so they do not have to set up again.</summary>
public class DispatcherSession
{
    public string Name { get; set; } = "";
    public int Seat { get; set; }
    public List<int> Zones { get; set; } = [];
    /// <summary>The incident this dispatcher last confirmed their name for. A different incident asks again.</summary>
    public int? ConfirmedIncidentId { get; set; }

    public const string CookieName = "eoc_dispatcher";

    public static DispatcherSession? Read(HttpRequest request)
    {
        if (!request.Cookies.TryGetValue(CookieName, out var raw) || string.IsNullOrWhiteSpace(raw)) return null;
        try
        {
            var s = JsonSerializer.Deserialize<DispatcherSession>(WebUtility.UrlDecode(raw));
            return s is { Seat: > 0 } && !string.IsNullOrWhiteSpace(s.Name) && s.Zones.Count > 0 ? s : null;
        }
        catch (JsonException) { return null; }
    }

    public void Write(HttpResponse response) =>
        response.Cookies.Append(CookieName, WebUtility.UrlEncode(JsonSerializer.Serialize(this)), new CookieOptions
        {
            Expires = DateTimeOffset.UtcNow.AddDays(30),
            HttpOnly = true,
            IsEssential = true,
            SameSite = SameSiteMode.Lax,
        });
}
