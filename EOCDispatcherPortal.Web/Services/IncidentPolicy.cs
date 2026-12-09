using EOCDispatcherPortal.Web.Data;

namespace EOCDispatcherPortal.Web.Services;

/// <summary>The rule for when a report joins the current incident and when it starts a new one.</summary>
public static class IncidentPolicy
{
    /// <summary>True when new reports should join this incident: it is open and something was reported within the gap.</summary>
    public static bool IsActive(Incident? latest, DateTime nowUtc, int newIncidentAfterDays) =>
        latest is { ClosedUtc: null } && nowUtc - LastActivity(latest) <= TimeSpan.FromDays(newIncidentAfterDays);

    /// <summary>The later of the last report and the moment an admin reopened the incident.</summary>
    public static DateTime LastActivity(Incident i) => i.ReopenedUtc is { } r && r > i.LastEntryUtc ? r : i.LastEntryUtc;

    /// <summary>An incident name must begin with a real date as yyyy-MM-dd, optionally followed by a space and anything else.</summary>
    public static bool IsValidName(string? name)
    {
        if (name is null || name.Length < 10) return false;
        if (name.Length > 10 && name[10] != ' ') return false;
        return DateOnly.TryParseExact(name[..10], "yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture,
            System.Globalization.DateTimeStyles.None, out _);
    }

    /// <summary>Default incident name: the local date first, then "Incident", e.g. "2026-12-08 Incident". The date leads and is
    /// zero-padded so a sorted list of names is in date order. An admin renames it later, keeping the date at the front
    /// (for example "2026-12-08 Corona Wilderness Fire").</summary>
    public static string DefaultName(DateTimeOffset localNow) => localNow.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture) + " Incident";

    /// <summary>"D1-Z4" = Dispatcher 1 reporting for a Zone 4 site.</summary>
    public static string Label(int seat, int siteZone) => $"D{seat}-Z{siteZone}";
}
