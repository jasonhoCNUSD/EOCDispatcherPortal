using EOCDispatcherPortal.Web.Data;

namespace EOCDispatcherPortal.Web.Services;

/// <summary>The rule for when a report joins the current incident and when it starts a new one.</summary>
public static class IncidentPolicy
{
    /// <summary>True when new reports should join this incident: it is open and something was reported within the gap.</summary>
    public static bool IsActive(Incident? latest, DateTime nowUtc, int newIncidentAfterDays) =>
        latest is { ClosedUtc: null } && nowUtc - latest.LastEntryUtc <= TimeSpan.FromDays(newIncidentAfterDays);

    /// <summary>Default incident name: the local date, e.g. "12-8-2026". An admin renames it later.</summary>
    public static string DefaultName(DateTimeOffset localNow) => localNow.ToString("M-d-yyyy", System.Globalization.CultureInfo.InvariantCulture);

    /// <summary>"D1-Z4" = Dispatcher 1 reporting for a Zone 4 site.</summary>
    public static string Label(int seat, int siteZone) => $"D{seat}-Z{siteZone}";
}
