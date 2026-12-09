using Microsoft.Playwright;

namespace EOCDispatcherPortal.E2E;

public class DispatchAndDashboardTests(AppServer app) : IClassFixture<AppServer>
{
    private static async Task PickSite(IPage page, string name) =>
        await page.SelectOptionAsync("#SiteId", new SelectOptionValue { Label = name });

    private static async Task Answer(IPage page, string field, string value) =>
        await page.Locator($"input[name='Input.{field}'][value='{value}']").Locator("xpath=..").ClickAsync();

    [Fact(DisplayName = "Dispatch form: follow-up questions appear only when the answer calls for them")]
    public async Task Branching_ShowsFollowUps()
    {
        var page = await app.NewDispatcherPageAsync(zones: [2]);
        await Shots.CaptureAsync(page, this, "The form starts with no follow-up questions showing.");
        Assert.False(await page.Locator("#InjuryDetails").IsVisibleAsync());
        Assert.False(await page.Locator("#TrappedLocation").IsVisibleAsync());
        Assert.False(await page.Locator("#EvacuationLocation").IsVisibleAsync());

        await Answer(page, "MajorInjuries", "true");
        await Answer(page, "Trapped", "true");
        await Answer(page, "CanRemainOnSite", "false");
        await Shots.CaptureAsync(page, this, "Answering Yes to injuries and trapped, and No to staying on site, reveals the three follow-up questions.");
        Assert.True(await page.Locator("#InjuryDetails").IsVisibleAsync());
        Assert.True(await page.Locator("#TrappedLocation").IsVisibleAsync());
        Assert.True(await page.Locator("#EvacuationLocation").IsVisibleAsync());

        await Answer(page, "MajorInjuries", "false");
        await Answer(page, "CanRemainOnSite", "true");
        await Shots.CaptureAsync(page, this, "Changing the answers back hides the injury and evacuation questions again.");
        Assert.False(await page.Locator("#InjuryDetails").IsVisibleAsync());
        Assert.False(await page.Locator("#EvacuationLocation").IsVisibleAsync());
        Assert.True(await page.Locator("#TrappedLocation").IsVisibleAsync());
    }

    [Fact(DisplayName = "Dispatch form: the school list only offers the dispatcher's zone")]
    public async Task SchoolList_OnlyOwnZone()
    {
        var page = await app.NewDispatcherPageAsync(zones: [4]);
        var options = await page.Locator("#SiteId option").AllInnerTextsAsync();
        await Shots.CaptureAsync(page, this, "Dispatcher 2 covering only Zone 4 sees Zone 4 schools.");
        Assert.Contains("Norco High", options);
        Assert.DoesNotContain("Chavez", options);
    }

    [Fact(DisplayName = "Dispatch form: choosing a school that already reported labels the report as an Update")]
    public async Task ReportType_ShownOnForm()
    {
        var page = await app.NewDispatcherPageAsync(zones: [3]);
        await PickSite(page, "Anthony");
        await Expect(page.Locator("#report-type")).ToHaveTextAsync("Initial");
        await page.ClickAsync("button[type=submit]");
        await Expect(page.Locator(".notice-ok")).ToContainTextAsync("Anthony (Initial)");

        await PickSite(page, "Anthony");
        await Expect(page.Locator("#report-type")).ToHaveTextAsync("Update");
        await Shots.CaptureAsync(page, this, "The second report for the same school is labelled Update, with a button to copy the last report.");
        await Expect(page.Locator("#copy-last")).ToBeVisibleAsync();
    }

    [Fact(DisplayName = "Dashboard: a submitted report appears with its status and the earlier report behind a chevron")]
    public async Task Dashboard_ShowsReportAndHistory()
    {
        var page = await app.NewDispatcherPageAsync(zones: [5]);
        await PickSite(page, "Eastvale");
        await Answer(page, "Trapped", "true");
        await page.FillAsync("#TrappedLocation", "Library");
        await page.ClickAsync("button[type=submit]");
        await PickSite(page, "Eastvale");
        await Answer(page, "MajorInjuries", "true");
        await page.FillAsync("#InjuryDetails", "Cut hand");
        await page.ClickAsync("button[type=submit]");

        await page.GotoAsync(app.BaseUrl + "/Dashboard");
        var row = page.Locator(".site-row", new() { HasText = "Eastvale" });
        await Shots.CaptureAsync(page, this, "Eastvale shows once as a single line, marked Immediate because of the injury, with 1 earlier report.");
        await Expect(row.Locator(".status-badge")).ToHaveTextAsync("Immediate");
        await Expect(row.Locator(".earlier")).ToBeHiddenAsync();
        await row.Locator(".row-summary").ClickAsync();                       // drill down
        await row.Locator("[data-action=history]").ClickAsync();              // then the earlier reports
        await Shots.CaptureAsync(page, this, "Opening the row and then Earlier shows the previous report for the school.");
        await Expect(row.Locator(".earlier")).ToContainTextAsync("Library");
    }

    [Fact(DisplayName = "Dashboard: a report from another computer appears by itself when the page is at the top")]
    public async Task Dashboard_LiveUpdate()
    {
        var watcher = await app.NewDispatcherPageAsync("Watcher", 1, 1);
        await watcher.GotoAsync(app.BaseUrl + "/Dashboard");
        await Expect(watcher.Locator("#conn")).ToHaveTextAsync("live");

        var dispatcher = await app.NewDispatcherPageAsync("Dana", 1, 1);
        await PickSite(dispatcher, "Wilson");
        await Answer(dispatcher, "MajorPropertyDamage", "true");
        await dispatcher.ClickAsync("button[type=submit]");

        await Expect(watcher.Locator(".site-row", new() { HasText = "Wilson" })).ToBeVisibleAsync();
        await Shots.CaptureAsync(watcher, this, "Wilson appeared on the dashboard without anyone reloading the page.");
        await Expect(watcher.Locator(".site-row", new() { HasText = "Wilson" }).Locator(".status-badge")).ToHaveTextAsync("Urgent");
    }

    [Fact(DisplayName = "Dashboard: while someone is scrolled down, new reports wait behind a notice instead of moving the page")]
    public async Task Dashboard_ScrolledDown_ShowsNotice()
    {
        var dispatcher = await app.NewDispatcherPageAsync("Dana", 1, 1);
        foreach (var school in new[] { "Auburndale", "Centennial", "Corona Ranch", "Garretson", "Lincoln", "McKinley", "Orange El", "Parkridge" })
        {
            await PickSite(dispatcher, school);
            await dispatcher.FillAsync("#DispatchNotes", "Checking in. " + new string('x', 40));
            await dispatcher.ClickAsync("button[type=submit]");
            await Expect(dispatcher.Locator(".notice-ok")).ToContainTextAsync(school);
        }

        var watcher = await app.NewDispatcherPageAsync("Watcher", 1, 1);
        await watcher.SetViewportSizeAsync(1100, 500);
        await watcher.GotoAsync(app.BaseUrl + "/Dashboard?View=detail"); // the detailed view is tall enough to scroll
        await Expect(watcher.Locator("#conn")).ToHaveTextAsync("live");
        await watcher.EvaluateAsync("window.scrollTo(0, document.body.scrollHeight)");
        await Expect(watcher.Locator("#new-bar")).ToBeHiddenAsync();

        await PickSite(dispatcher, "Stallings");
        await dispatcher.ClickAsync("button[type=submit]");

        await Expect(watcher.Locator("#new-bar")).ToContainTextAsync("1 new submission received");
        await Shots.CaptureAsync(watcher, this, "A notice at the top says a new submission was received; the list has not jumped.");
        Assert.Equal(0, await watcher.Locator(".site-row", new() { HasText = "Stallings" }).CountAsync());

        await watcher.Locator("#new-bar").ClickAsync();
        await Expect(watcher.Locator(".site-row", new() { HasText = "Stallings" })).ToBeVisibleAsync();
        await Expect(watcher.Locator("#new-bar")).ToBeHiddenAsync();
        await Shots.CaptureAsync(watcher, this, "Clicking the notice brings in the new report at the top of the list.");
    }

    [Fact(DisplayName = "Dashboard filters: choosing a status shows only schools with that status")]
    public async Task Dashboard_StatusFilter()
    {
        var page = await app.NewDispatcherPageAsync("Filter Tester", 4, 4);
        await PickSite(page, "Highland");
        await Answer(page, "MajorInjuries", "true");
        await page.ClickAsync("button[type=submit]");
        await PickSite(page, "Todd");
        await page.ClickAsync("button[type=submit]");

        await page.GotoAsync(app.BaseUrl + "/Dashboard");
        await page.Locator("label.status-pick", new() { HasText = "Immediate" }).ClickAsync();
        await page.WaitForURLAsync("**/Dashboard?*");
        await Shots.CaptureAsync(page, this, "With Immediate ticked, only Highland is listed.");
        await Expect(page.Locator(".site-row", new() { HasText = "Highland" })).ToBeVisibleAsync();
        await Expect(page.Locator(".site-row", new() { HasText = "Todd" })).ToHaveCountAsync(0);   // No Action, filtered out
        Assert.Equal(0, await page.Locator(".site-row .status-badge:not(.st-immediate)").CountAsync());
    }

    [Fact(DisplayName = "Triage: assigning a school to a team from the dashboard, then filtering by that team")]
    public async Task Triage_AssignAndFilter()
    {
        var page = await app.NewDispatcherPageAsync("Triage Tester", 3, 3);
        await PickSite(page, "Pollard");
        await page.ClickAsync("button[type=submit]");

        await page.GotoAsync(app.BaseUrl + "/Dashboard");
        var row = page.Locator(".site-row", new() { HasText = "Pollard" });
        await row.Locator(".row-summary").ClickAsync();                       // open the one-line row first
        await row.Locator("[data-action=triage]").ClickAsync();
        await row.Locator("select[name=assignedTo]").SelectOptionAsync("Planning");
        await row.Locator("input[name=assignedIndividual]").FillAsync("Jo Park");
        await row.Locator("textarea[name=notes]").FillAsync("Needs a site visit");
        await Shots.CaptureAsync(page, this, "The triage panel for Pollard: team, person and notes filled in.");
        await row.Locator("[data-action=save-triage]").ClickAsync();
        await Expect(page.Locator(".site-row", new() { HasText = "Pollard" }).Locator(".row-summary .assign")).ToContainTextAsync("Planning · Jo Park");

        await page.GotoAsync(app.BaseUrl + "/Dashboard?Team=Planning");
        await Expect(page.Locator(".site-row", new() { HasText = "Pollard" })).ToBeVisibleAsync();
        await page.GotoAsync(app.BaseUrl + "/Dashboard?Team=Finance");
        await Expect(page.Locator(".site-row", new() { HasText = "Pollard" })).ToHaveCountAsync(0);
    }

    [Fact(DisplayName = "Checklist: the dispatcher's ticks and notes survive a refresh and an accidental close, and Clear list empties everything")]
    public async Task Checklist_SurvivesCloseAndClears()
    {
        var page = await app.NewDispatcherPageAsync("List Tester", 2, 2);
        await Expect(page.Locator("#checklist")).ToBeHiddenAsync();
        await page.ClickAsync("#checklist-toggle");
        await Expect(page.Locator("#checklist")).ToBeVisibleAsync();

        await page.Locator("#checklist label", new() { HasText = "Jefferson" }).ClickAsync();
        await page.FillAsync("#checklist-notes", "Call Raney back at 3");
        await Shots.CaptureAsync(page, this, "The checklist panel beside the form: Jefferson ticked and a reminder typed in the notes.");
        await Expect(page.Locator("#checklist-count")).ToHaveTextAsync("(1/11)");

        await page.ReloadAsync();
        await Shots.CaptureAsync(page, this, "After refreshing the page the panel is still open with the same tick and note.");
        await Expect(page.Locator("#checklist")).ToBeVisibleAsync();
        await Expect(page.Locator("#checklist input[data-site]:checked")).ToHaveCountAsync(1);
        await Expect(page.Locator("#checklist-notes")).ToHaveValueAsync("Call Raney back at 3");

        await page.ClickAsync("#checklist-toggle");
        await Expect(page.Locator("#checklist")).ToBeHiddenAsync();

        // Closing the tab by accident and coming back (same browser profile) finds everything still there.
        var context = page.Context;
        await page.CloseAsync();
        var back = await context.NewPageAsync();
        await back.GotoAsync(app.BaseUrl + "/");
        await Expect(back.Locator("#checklist")).ToBeHiddenAsync();
        await back.ClickAsync("#checklist-toggle");
        await Shots.CaptureAsync(back, this, "After closing the tab and reopening the form, the ticks and notes are still there.");
        await Expect(back.Locator("#checklist input[data-site]:checked")).ToHaveCountAsync(1);
        await Expect(back.Locator("#checklist-notes")).ToHaveValueAsync("Call Raney back at 3");

        // Clear list wipes the ticks and the notes.
        back.Dialog += (_, d) => d.AcceptAsync();
        await back.ClickAsync("#checklist-clear");
        await Expect(back.Locator("#checklist input[data-site]:checked")).ToHaveCountAsync(0);
        await Expect(back.Locator("#checklist-notes")).ToHaveValueAsync("");
        await back.ReloadAsync();
        await Expect(back.Locator("#checklist input[data-site]:checked")).ToHaveCountAsync(0);
        await Shots.CaptureAsync(back, this, "After Clear list the checklist is empty, and stays empty after a refresh.");
    }

    [Fact(DisplayName = "Checklist: each school has its own note, kept alongside the general notes")]
    public async Task Checklist_NotePerSchool()
    {
        var page = await app.NewDispatcherPageAsync("Note Tester", 1, 1);
        await page.ClickAsync("#checklist-toggle");
        await page.FillAsync("#checklist input.school-note[placeholder='Note for Lincoln']", "Principal out, call VP");
        await page.FillAsync("#checklist input.school-note[placeholder='Note for Wilson']", "Radio weak");
        await page.FillAsync("#checklist-notes", "Shift change at 6");
        await Shots.CaptureAsync(page, this, "Lincoln and Wilson each have their own note, and the general notes are at the bottom.");

        await page.ReloadAsync();
        await Expect(page.Locator("#checklist input.school-note[placeholder='Note for Lincoln']")).ToHaveValueAsync("Principal out, call VP");
        await Expect(page.Locator("#checklist input.school-note[placeholder='Note for Wilson']")).ToHaveValueAsync("Radio weak");
        await Expect(page.Locator("#checklist input.school-note[placeholder='Note for Garretson']")).ToHaveValueAsync("");
        await Expect(page.Locator("#checklist-notes")).ToHaveValueAsync("Shift change at 6");
    }

    [Fact(DisplayName = "Checklist: Pop out opens the checklist in its own window, and the two stay in step")]
    public async Task Checklist_PopOutStaysInSync()
    {
        var page = await app.NewDispatcherPageAsync("Popout Tester", 3, 3);
        await page.ClickAsync("#checklist-toggle");
        var popup = await page.RunAndWaitForPopupAsync(() => page.ClickAsync("#checklist-popout"));
        await popup.WaitForLoadStateAsync();
        await Shots.CaptureAsync(popup, this, "The checklist in its own small window, without the report form.");
        await Expect(page.Locator("#checklist")).ToBeHiddenAsync(); // the docked panel steps aside
        Assert.Equal(0, await popup.Locator("#report-form").CountAsync());

        await popup.Locator("#checklist label", new() { HasText = "Adams" }).ClickAsync();
        await popup.FillAsync("#checklist input.school-note[placeholder='Note for Adams']", "Waiting on a callback");
        await Expect(popup.Locator("#checklist input[data-site]:checked")).ToHaveCountAsync(1);

        // What was done in the pop-out window is there when the docked panel is opened again.
        await popup.CloseAsync();
        await page.ClickAsync("#checklist-toggle");
        await Expect(page.Locator("#checklist label", new() { HasText = "Adams" }).Locator("input")).ToBeCheckedAsync();
        await Expect(page.Locator("#checklist input.school-note[placeholder='Note for Adams']")).ToHaveValueAsync("Waiting on a callback");
    }

    [Fact(DisplayName = "Checklist: a school is ticked automatically once its report has been submitted")]
    public async Task Checklist_TicksSubmittedSchool()
    {
        var page = await app.NewDispatcherPageAsync("List Tester", 5, 5);
        await PickSite(page, "Roosevelt");
        await page.ClickAsync("button[type=submit]");
        await page.ClickAsync("#checklist-toggle");
        await Shots.CaptureAsync(page, this, "After submitting a report for Roosevelt, it is already ticked on the checklist.");
        await Expect(page.Locator("#checklist label", new() { HasText = "Roosevelt" }).Locator("input")).ToBeCheckedAsync();
        await Expect(page.Locator("#checklist-count")).ToHaveTextAsync("(1/12)");
    }

    [Fact(DisplayName = "Navigation: the menu icon on the form opens a menu with the Dashboard, and the dashboard has no way back")]
    public async Task Menu_LeadsToDashboard()
    {
        var page = await app.NewDispatcherPageAsync("Menu Tester", 1, 1);
        await Expect(page.Locator("#menu-panel")).ToBeHiddenAsync();
        await page.ClickAsync("#menu-button");
        await Shots.CaptureAsync(page, this, "The menu icon at the top right of the form is open, showing a Dashboard link.");
        await Expect(page.Locator("#menu-panel a")).ToHaveTextAsync("Dashboard");
        await page.Keyboard.PressAsync("Escape");
        await Expect(page.Locator("#menu-panel")).ToBeHiddenAsync();

        await page.ClickAsync("#menu-button");
        await page.ClickAsync("#menu-panel a");
        await page.WaitForURLAsync("**/Dashboard");
        await Shots.CaptureAsync(page, this, "The dashboard has no menu icon and no top navigation links.");
        await Expect(page.Locator("#menu-button")).ToHaveCountAsync(0);
        await Expect(page.Locator("nav")).ToHaveCountAsync(0);
    }

    private static ILocatorAssertions Expect(ILocator l) => Assertions.Expect(l);
}
