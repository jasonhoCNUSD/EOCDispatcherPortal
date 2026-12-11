# The test report: what it is and how it fits in

This guide is for anyone working on the project, **including people who don't write code**. It explains
what the test report is for, when you see it, and how to read it. You don't need to read it to do your
job: the report explains itself at the top ("How to read this report"). Read this when you want the
whole picture.

## The one-sentence version

Before anything goes to production, the test report proves two things:

1. **Nothing that already worked has broken.**
2. **Nothing unintended has slipped in.**

It does that by running every automated check and comparing the results with the **last saved release
record**, the set of checks and results that were committed when the last release was cut.

## Where the report fits in the framework

```
 Set up your computer  ->  Ask Claude Code for a change  ->  Share it (pull request)  ->  Release
        |                          |                               |                       |
   BASELINE report          AFTER-CHANGE report              checks run again         report is SAVED
   "this code is what       "only what I asked for           before every push        as the new record
    was last released"       changed, nothing broke"                                   for next time
```

| When | What runs | What you learn |
|---|---|---|
| **Setup** (`Setup.ps1`, step 4) | The report, on the code you just downloaded | Your **baseline**: this computer's code matches the last release and every check passes |
| **Starting a change** (Claude Code starts a branch for a feature or fix) | The report again, if it hasn't just run | You are starting from a known good point |
| **After a change** (Claude Code says it is done) | The report | What is still the same, what changed, and whether it all passes |
| **Every push** | The tests (not the report) | A broken change cannot be pushed |
| **Release** (`-Release <tag> -Archive`) | The report, saved into `_framework/test-reports/history/` | The new record that the next change is compared against |

The report is the one place a non-developer can see, in plain English, whether a change did what was asked
and nothing else.

## Where the baseline comes from

Every report is compared with the **newest saved report in `_framework/test-reports/history/`**. That folder
is committed to the repository, and a new report is saved there each time a release is cut. So:

- A fresh copy of the project, with nothing changed, **should match that record exactly**: every
  feature unchanged, every check passing. That is what "the fresh code is what is in production" looks like.
- After a change, the same comparison shows exactly what is different from the last release.

The report's top line says which saved record it compared against (its release label, date and commit).

## Official or unofficial? The label at the top of every report

Right under the title, every report says what kind of run it is, so nobody mistakes an everyday check for a release record:

| Label | What it means |
|---|---|
| **OFFICIAL RELEASE RECORD** | A final release (`v1.2.0`) run on a clean copy of the code with every change committed, and saved to `history/`. It describes exactly one commit. |
| **OFFICIAL RELEASE CANDIDATE RECORD** | The same for a release candidate (`v1.2.0-rc1`), which is what `New-Release.ps1 -Step Prepare` produces. The final release ships the exact code its candidate tested. |
| **UNOFFICIAL RUN - all committed changes** | An everyday check (your baseline, or after a change). Nothing is uncommitted, so it describes exactly the commit and branch shown, and how many commits it is past the last release tag. It is not a release record. |
| **UNOFFICIAL RUN - includes uncommitted changes** | Some files differ from the last commit. The report lists them. It cannot be traced to one commit, so it can never be an official record. Commit or discard the changes and run again. |
| **UNOFFICIAL RUN - could not check the code** | Git could not be read, so nothing can be said about which commit this is. |

Merging relies on this: `Merge-PullRequest.ps1` reads a small note the report leaves on this PC and refuses to merge unless the newest run tested exactly the commit being merged, with nothing uncommitted and every check passing. So **run the report after your final commit**, not before.

The same label is saved with the run, and `_framework/test-reports/history/index.md` has a **Run type** column, so the history reads as a record of which runs were official releases and which were not. Reports saved before this existed show "before run types were recorded".
## Reading the report

The report is a single web page (`_framework/test-reports/latest.html`, which opens in your browser when it
finishes). Top to bottom:

| Part | What it tells you |
|---|---|
| **How to read this report** | A short note that changes with what the run found: baseline, changed, failing, or first run |
| **Banner** | Green = every check passed. Yellow = passed, but something needs a look (a check was removed, or the safety plan is incomplete). Red = something fails |
| **Tiles** | Headline numbers: checks run, passed, failed, **unchanged and still passing**, **new**, **removed** |
| **What changed since the last run** | Every difference from the last release, in plain English |
| **Results by feature** | Each feature of the app, marked UNCHANGED, CHANGED, NEW or FAILING, with every check under it (browser checks have screenshots) |
| **Safety checks** | Whether the test-environment plan is on file (which real systems the app touches and how testing avoids harming them) |

### Scenario 1: the baseline (you have not changed anything)

You should see a **green banner**, **every feature UNCHANGED**, and **0 new, 0 removed, 0 failing**. That tells you:

- the code on this computer is what was last checked in and released;
- every check that ran then runs now, and still passes;
- you are starting from a known good point.

**If it is not like that,** stop and tell the project owner. Either the app was already broken, or the
code here is not what was released.

| You see | It probably means |
|---|---|
| Red banner, failing checks | The app was already broken before your change |
| "Checks were removed" | This computer has fewer checks than the last release: run `git pull` |
| Features marked CHANGED or NEW when you changed nothing | The code on `main` is not what was released (something merged since, or a release wasn't saved) |
| "UNOFFICIAL RUN - includes uncommitted changes" | You have unsaved edits (the report lists the files): commit or discard them and run again |
| "No earlier run to compare against" | No release has been saved yet, so there is nothing to compare with (normal for a brand-new project) |

### Scenario 2: after you ask Claude Code for a change

Run the report again when Claude says it is done (Claude does this for you and reads it back). Read it in
this order:

1. **Banner green?** If red, something fails: paste the failing line into Claude Code and ask it to explain and fix it **without weakening the check**.
2. **What is still the same:** the "unchanged and still passing" tile counts everything that works exactly as at the last release.
3. **What changed:** read every NEW line. Does it describe what you asked for, **and nothing more**? Anything you asked for that is not listed was not tested. An extra behaviour you did not ask for is a surprise feature.
4. **Results by feature:** your feature reads CHANGED (with NEW checks). **Every other feature should read UNCHANGED.** That is your evidence the rest of the app was not touched.
5. **Screenshots** on the browser checks show what a user would see: look at the new ones. Click a screenshot to enlarge it (click anywhere, or press Esc, to close it).

### When to investigate (use Claude Code)

Investigate before you go any further if you see any of these:

- a feature you did not touch reads CHANGED or has failing checks;
- checks **removed** or **reworded** that you did not ask for (deleting a check can hide a lost feature);
- a check that **passed before and fails now**;
- your feature has **no new checks** (nothing proves the new behaviour works);
- a new check for behaviour you never asked for.

Copy the line into Claude Code and ask: *"Why did this change?"* Do not move on until every difference makes sense.

## Running it yourself

```powershell
pwsh _framework/scripts/New-TestReport.ps1
```

It takes a few minutes, writes `_framework/test-reports/latest.html` and opens it. In Claude Code you can type
`/test-report-tour` for a guided walk through your own report.

For a release candidate or release, from a clean working tree:

```powershell
pwsh _framework/scripts/New-TestReport.ps1 -Release v1.2.0-rc1 -Archive
```

then commit `_framework/test-reports/history/`. That saved report becomes the baseline for the next change.

## What the report cannot tell you

It proves the automated checks pass and shows how they differ from the last release. It does **not** prove
things the tests simulate, such as a real SQL Server connection, a real sign-in, or a real directory. Those
are listed in the report's notes and checked when a release is installed on Test and Staging. A green
report is necessary for a release, not the only thing a release needs.

## More

- [Check the baseline](https://github.com/jasonhoCNUSD/.github/blob/main/docs/03-check-the-baseline.md) and [Read the report](https://github.com/jasonhoCNUSD/.github/blob/main/docs/05-read-the-report.md) in the `.github` repo
- The standards behind it: `POLICY.md` sections 4 to 6 in the `.github` repo
- Which behaviours the browser tests prove, release by release: [E2E-COVERAGE.md](E2E-COVERAGE.md)
- What the app's tests are kept away from: [TEST-ENVIRONMENT.md](TEST-ENVIRONMENT.md)
