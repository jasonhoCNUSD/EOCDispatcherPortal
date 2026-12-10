namespace EOCDispatcherPortal.Web.Data;

/// <summary>A school or district site that dispatchers report on. Zone is 1-5 (see Eoc:Zones in appsettings.json).</summary>
public class Site
{
    public int Id { get; set; }
    public string Name { get; set; } = "";
    public int Zone { get; set; }
    public bool IsActive { get; set; } = true;
}

/// <summary>A group of reports for one emergency. Stays open until an admin closes it, or until nothing is reported for Eoc:NewIncidentAfterDays.</summary>
public class Incident
{
    public int Id { get; set; }
    public string Name { get; set; } = "";
    public DateTime StartedUtc { get; set; }
    public DateTime LastEntryUtc { get; set; }
    public DateTime? ClosedUtc { get; set; }
    /// <summary>Set when an admin reopens a closed incident, so it counts as active again from that moment.</summary>
    public DateTime? ReopenedUtc { get; set; }
}

public enum ReportType { Initial, Update }

/// <summary>One report from a dispatcher. Append-only: never edited or deleted (enforced by EocDbContext).</summary>
public class StatusEntry
{
    public int Id { get; set; }
    public int IncidentId { get; set; }
    public Incident? Incident { get; set; }
    public int SiteId { get; set; }
    public Site? Site { get; set; }

    /// <summary>Site name and zone as they were when this was reported (sites can be renamed or moved later).</summary>
    public string SiteName { get; set; } = "";
    public int Zone { get; set; }

    public DateTime SubmittedUtc { get; set; }
    public string DispatcherName { get; set; } = "";
    public int Seat { get; set; }
    /// <summary>Short seat label, e.g. "D1-Z4" = Dispatcher 1 reporting for a Zone 4 site.</summary>
    public string DispatcherLabel { get; set; } = "";

    public ReportType ReportType { get; set; }
    public string? PeopleOnSite { get; set; }
    public bool? MajorInjuries { get; set; }
    public string? InjuryDetails { get; set; }
    public bool? Trapped { get; set; }
    public string? TrappedLocation { get; set; }
    public bool? CanRemainOnSite { get; set; }
    public string? EvacuationLocation { get; set; }
    public bool? MajorPropertyDamage { get; set; }
    public string? DispatchNotes { get; set; }
    public string? UnmetNeeds { get; set; }
}

/// <summary>
/// What the triage team adds for one site in one incident. Unlike reports, this is editable.
/// </summary>
public class SiteTriage
{
    public int Id { get; set; }
    public int IncidentId { get; set; }
    public int SiteId { get; set; }
    /// <summary>A team from Eoc:Teams, or null when nobody is assigned yet.</summary>
    public string? AssignedTo { get; set; }
    public string? AssignedIndividual { get; set; }
    public string? Notes { get; set; }
    public DateTime UpdatedUtc { get; set; }
}

/// <summary>One line of the admin audit trail: who did what, and when. Append-only.</summary>
public class AuditEntry
{
    public int Id { get; set; }
    public DateTime AtUtc { get; set; }
    /// <summary>The name the person typed when they entered the admin pages.</summary>
    public string Actor { get; set; } = "";
    public string Action { get; set; } = "";
    public string Details { get; set; } = "";
}
