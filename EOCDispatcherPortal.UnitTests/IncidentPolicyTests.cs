namespace EOCDispatcherPortal.UnitTests;

public class IncidentPolicyTests
{
    private static readonly DateTime Now = new(2026, 12, 8, 12, 0, 0, DateTimeKind.Utc);
    private static Incident Open(DateTime lastEntry) => new() { Name = "x", StartedUtc = lastEntry, LastEntryUtc = lastEntry };

    [Fact(DisplayName = "Incidents: with no incident yet, the first report starts a new one")]
    public void NoIncident_IsNotActive() => Assert.False(IncidentPolicy.IsActive(null, Now, 2));

    [Fact(DisplayName = "Incidents: a report an hour after the last one joins the same incident")]
    public void RecentEntry_JoinsIncident() => Assert.True(IncidentPolicy.IsActive(Open(Now.AddHours(-1)), Now, 2));

    [Fact(DisplayName = "Incidents: an incident that runs past 24 hours stays open if reports keep coming")]
    public void LongIncident_StaysOpen()
    {
        var incident = new Incident { Name = "x", StartedUtc = Now.AddDays(-5), LastEntryUtc = Now.AddHours(-3) };
        Assert.True(IncidentPolicy.IsActive(incident, Now, 2));
    }

    [Fact(DisplayName = "Incidents: more than 2 days of silence starts a new incident")]
    public void TwoDaysSilence_StartsNew() => Assert.False(IncidentPolicy.IsActive(Open(Now.AddDays(-2).AddMinutes(-1)), Now, 2));

    [Fact(DisplayName = "Incidents: exactly 2 days of silence still counts as the same incident")]
    public void ExactlyTwoDays_StillActive() => Assert.True(IncidentPolicy.IsActive(Open(Now.AddDays(-2)), Now, 2));

    [Fact(DisplayName = "Incidents: an incident an admin closed is never joined, even by a recent report")]
    public void ClosedIncident_IsNotActive()
    {
        var incident = Open(Now.AddMinutes(-5));
        incident.ClosedUtc = Now.AddMinutes(-1);
        Assert.False(IncidentPolicy.IsActive(incident, Now, 2));
    }

    [Fact(DisplayName = "Incidents: an incident reopened by an admin is active again even if its last report is old")]
    public void Reopened_IsActiveAgain()
    {
        var incident = Open(Now.AddDays(-9));
        incident.ReopenedUtc = Now.AddMinutes(-1);
        Assert.True(IncidentPolicy.IsActive(incident, Now, 2));
    }

    [Fact(DisplayName = "Incidents: an old reopening does not keep an incident alive past 2 days of silence")]
    public void OldReopening_DoesNotKeepItAlive()
    {
        var incident = Open(Now.AddDays(-9));
        incident.ReopenedUtc = Now.AddDays(-5);
        Assert.False(IncidentPolicy.IsActive(incident, Now, 2));
    }

    [Fact(DisplayName = "Incidents: the default name starts with the date so names sort in date order, like 2026-12-08 Incident")]
    public void DefaultName_IsDate() => Assert.Equal("2026-12-08 Incident", IncidentPolicy.DefaultName(new DateTimeOffset(2026, 12, 8, 9, 0, 0, TimeSpan.Zero)));

    [Fact(DisplayName = "Dispatcher label: Dispatcher 1 covering a Zone 4 site reads D1-Z4")]
    public void Label_Format() => Assert.Equal("D1-Z4", IncidentPolicy.Label(1, 4));
}
