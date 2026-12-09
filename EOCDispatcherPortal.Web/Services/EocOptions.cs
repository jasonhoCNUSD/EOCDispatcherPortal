namespace EOCDispatcherPortal.Web.Services;

/// <summary>The "Eoc" section of appsettings.json.</summary>
public class EocOptions
{
    public const string SectionName = "Eoc";

    /// <summary>Where the SQLite database file lives. Different per environment (see appsettings.<Environment>.json).</summary>
    public string DatabasePath { get; set; } = "";

    /// <summary>Zone numbers. Dispatcher N defaults to Zone N, so this is also the list of dispatcher seats. Add a number here to add a zone.</summary>
    public int[] Zones { get; set; } = [1, 2, 3, 4, 5];

    /// <summary>If nothing has been reported for more than this many days, the next report starts a new incident.</summary>
    public int NewIncidentAfterDays { get; set; } = 2;

    /// <summary>Teams a site can be assigned to on the dashboard.</summary>
    public string[] Teams { get; set; } = [];

    /// <summary>Status names from least to most severe. When several rules match, the most severe wins.</summary>
    public string[] Statuses { get; set; } = ["No Action"];

    /// <summary>Status shown when no rule matches.</summary>
    public string DefaultStatus { get; set; } = "No Action";

    /// <summary>Which answers set which status. A rule matches when ALL of its conditions are true.</summary>
    public StatusRule[] StatusRules { get; set; } = [];
}

public class StatusRule
{
    public string Status { get; set; } = "";
    public StatusCondition[] When { get; set; } = [];
}

public class StatusCondition
{
    /// <summary>A form field: MajorInjuries, Trapped, CanRemainOnSite, MajorPropertyDamage (answers Yes/No), or a text field such as UnmetNeeds.</summary>
    public string Field { get; set; } = "";
    /// <summary>"Yes", "No", or exact text (ignoring case). Use "*" to mean "anything was typed".</summary>
    public string Is { get; set; } = "";
}
