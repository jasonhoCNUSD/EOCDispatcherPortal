namespace EOCDispatcherPortal.UnitTests;

public class EntryFormTests
{
    [Fact(DisplayName = "Dispatch form: injury details are dropped when there are no major injuries")]
    public void InjuryDetails_DroppedWhenNo()
    {
        var f = new EntryForm { MajorInjuries = false, InjuryDetails = "leftover" };
        f.Normalize();
        Assert.Null(f.InjuryDetails);
    }

    [Fact(DisplayName = "Dispatch form: injury details are kept when there are major injuries")]
    public void InjuryDetails_KeptWhenYes()
    {
        var f = new EntryForm { MajorInjuries = true, InjuryDetails = "  broken arm " };
        f.Normalize();
        Assert.Equal("broken arm", f.InjuryDetails);
    }

    [Fact(DisplayName = "Dispatch form: trapped location is dropped unless someone is trapped")]
    public void TrappedLocation_OnlyWhenYes()
    {
        var f = new EntryForm { Trapped = null, TrappedLocation = "gym" };
        f.Normalize();
        Assert.Null(f.TrappedLocation);
    }

    [Fact(DisplayName = "Dispatch form: evacuation location is kept only when the site cannot stay")]
    public void Evacuation_OnlyWhenCannotRemain()
    {
        var stay = new EntryForm { CanRemainOnSite = true, EvacuationLocation = "park" };
        stay.Normalize();
        Assert.Null(stay.EvacuationLocation);

        var leave = new EntryForm { CanRemainOnSite = false, EvacuationLocation = "park" };
        leave.Normalize();
        Assert.Equal("park", leave.EvacuationLocation);
    }

    [Fact(DisplayName = "Dispatch form: blank text answers are saved as empty, not as spaces")]
    public void BlankText_BecomesNull()
    {
        var f = new EntryForm { PeopleOnSite = "   ", DispatchNotes = "", UnmetNeeds = " " };
        f.Normalize();
        Assert.Null(f.PeopleOnSite); Assert.Null(f.DispatchNotes); Assert.Null(f.UnmetNeeds);
    }
}
