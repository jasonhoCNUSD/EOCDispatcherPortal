using EOCDispatcherPortal.Web.Data;
using Microsoft.Extensions.Options;

namespace EOCDispatcherPortal.Web.Services;

/// <summary>Works out a site's triage status from its latest report, using Eoc:StatusRules.</summary>
public class StatusEvaluator(IOptions<EocOptions> options)
{
    private EocOptions O => options.Value;

    /// <summary>0 = least severe. Unknown names rank below everything.</summary>
    public int Rank(string status) => Math.Max(Array.FindIndex(O.Statuses, s => s.Equals(status, StringComparison.OrdinalIgnoreCase)), 0);

    public string Evaluate(StatusEntry entry)
    {
        var best = O.DefaultStatus;
        foreach (var rule in O.StatusRules)
        {
            if (rule.When.Length == 0 || !rule.When.All(c => Matches(entry, c))) continue;
            if (Rank(rule.Status) > Rank(best)) best = rule.Status;
        }
        return best;
    }

    private static bool Matches(StatusEntry e, StatusCondition c)
    {
        var actual = Value(e, c.Field);
        if (c.Is == "*") return !string.IsNullOrWhiteSpace(actual);
        return string.Equals(actual ?? "", c.Is, StringComparison.OrdinalIgnoreCase);
    }

    private static string? YesNo(bool? b) => b is null ? null : b.Value ? "Yes" : "No";

    private static string? Value(StatusEntry e, string field) => field.ToLowerInvariant() switch
    {
        "majorinjuries" => YesNo(e.MajorInjuries),
        "trapped" => YesNo(e.Trapped),
        "canremainonsite" => YesNo(e.CanRemainOnSite),
        "majorpropertydamage" => YesNo(e.MajorPropertyDamage),
        "injurydetails" => e.InjuryDetails,
        "trappedlocation" => e.TrappedLocation,
        "evacuationlocation" => e.EvacuationLocation,
        "dispatchnotes" => e.DispatchNotes,
        "unmetneeds" => e.UnmetNeeds,
        "peopleonsite" => e.PeopleOnSite,
        _ => null,
    };
}
