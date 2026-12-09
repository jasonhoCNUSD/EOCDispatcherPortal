using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Options;

namespace EOCDispatcherPortal.UnitTests;

/// <summary>Uses the real rules from the web app's appsettings.json, so these tests prove what the site will actually do.</summary>
public class StatusEvaluatorTests
{
    [Fact(DisplayName = "Settings: zones, teams and statuses from appsettings.json are each listed exactly once")]
    public void Settings_NoDuplicates()
    {
        var o = new ConfigurationBuilder().AddJsonFile("web-appsettings.json").Build().GetSection("Eoc").Get<EocOptions>()!;
        Assert.Equal([1, 2, 3, 4, 5], o.Zones);
        Assert.Equal(["Operations", "Planning", "Logistics", "Finance"], o.Teams);
        Assert.Equal(["No Action", "Delayed", "Urgent", "Immediate"], o.Statuses);
    }

    private static StatusEvaluator Evaluator()
    {
        var o = new ConfigurationBuilder().AddJsonFile("web-appsettings.json").Build().GetSection("Eoc").Get<EocOptions>()!;
        return new StatusEvaluator(Options.Create(o));
    }

    private static string Status(Action<StatusEntry> set)
    {
        var e = new StatusEntry();
        set(e);
        return Evaluator().Evaluate(e);
    }

    [Fact(DisplayName = "Status: a report with no problems is No Action")]
    public void Quiet_NoAction() => Assert.Equal("No Action", Status(e => { e.MajorInjuries = false; e.Trapped = false; e.CanRemainOnSite = true; e.MajorPropertyDamage = false; }));

    [Fact(DisplayName = "Status: a report with nothing filled in is No Action")]
    public void Blank_NoAction() => Assert.Equal("No Action", Status(_ => { }));

    [Fact(DisplayName = "Status: major injuries make a site Immediate")]
    public void Injuries_Immediate() => Assert.Equal("Immediate", Status(e => e.MajorInjuries = true));

    [Fact(DisplayName = "Status: someone trapped makes a site Urgent")]
    public void Trapped_Urgent() => Assert.Equal("Urgent", Status(e => e.Trapped = true));

    [Fact(DisplayName = "Status: not being able to stay on site makes a site Urgent")]
    public void CannotRemain_Urgent() => Assert.Equal("Urgent", Status(e => e.CanRemainOnSite = false));

    [Fact(DisplayName = "Status: major property damage makes a site Urgent")]
    public void Damage_Urgent() => Assert.Equal("Urgent", Status(e => e.MajorPropertyDamage = true));

    [Fact(DisplayName = "Status: major injuries win over every Urgent condition")]
    public void Injuries_BeatUrgent() =>
        Assert.Equal("Immediate", Status(e => { e.Trapped = true; e.CanRemainOnSite = false; e.MajorPropertyDamage = true; e.MajorInjuries = true; }));

    [Fact(DisplayName = "Status: several Urgent conditions together are still Urgent")]
    public void ManyUrgent_StillUrgent() => Assert.Equal("Urgent", Status(e => { e.Trapped = true; e.MajorPropertyDamage = true; }));

    [Fact(DisplayName = "Status: a rule only fires when all of its conditions are true")]
    public void Rule_RequiresAllConditions()
    {
        var o = new EocOptions
        {
            Statuses = ["No Action", "Urgent"],
            StatusRules = [new StatusRule { Status = "Urgent", When = [new StatusCondition { Field = "Trapped", Is = "Yes" }, new StatusCondition { Field = "MajorPropertyDamage", Is = "Yes" }] }],
        };
        var ev = new StatusEvaluator(Options.Create(o));
        Assert.Equal("No Action", ev.Evaluate(new StatusEntry { Trapped = true }));
        Assert.Equal("Urgent", ev.Evaluate(new StatusEntry { Trapped = true, MajorPropertyDamage = true }));
    }

    [Fact(DisplayName = "Status: a rule can look at typed text, such as any unmet needs")]
    public void Rule_CanCheckText()
    {
        var o = new EocOptions
        {
            Statuses = ["No Action", "Delayed"],
            StatusRules = [new StatusRule { Status = "Delayed", When = [new StatusCondition { Field = "UnmetNeeds", Is = "*" }] }],
        };
        var ev = new StatusEvaluator(Options.Create(o));
        Assert.Equal("No Action", ev.Evaluate(new StatusEntry()));
        Assert.Equal("Delayed", ev.Evaluate(new StatusEntry { UnmetNeeds = "Water" }));
    }
}
