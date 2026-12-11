# Step 3: Test and validate

Run this after you change anything, and again before you hand off. It proves your change works **and** that nothing that
worked before is now broken.

## Do this

In the project's terminal (VS Code opens it inside the project):

```powershell
.\_framework\scripts\3-Test-Project.ps1
```

It checks the settings files, runs every test, writes a plain-English report and opens it in your browser. Then it prints one
verdict:

- **SAFE:** all checks pass and nothing that worked before is broken. You are done with this step.
- **NOT YET:** it lists what to fix. Ask Claude Code to fix it (give it the report), then run the wizard again.

**Success:** a green `SAFE` line, and your new checks listed as `NEW` in the report.

## How to tell nothing broke

The report compares this run with the last saved release record. Look for three things:

| In the report | It means |
|---|---|
| Everything you did **not** change reads **UNCHANGED** and green | Nothing else moved |
| Your feature reads **CHANGED** and has **NEW** checks | Your change is covered by tests |
| Anything marked **WAS PASSING, NOW FAILS** | You broke something. Fix it before going on |

If you want a guided walk through the report, type `/test-report-tour` in Claude Code. The full guide is
[TEST-REPORT-GUIDE.md](TEST-REPORT-GUIDE.md).

## Good habits

- **Run it before the change too.** That run is your baseline; Step 2 already made one when you started.
- **Commit, then run it again for the record.** A run on unsaved code is marked **UNOFFICIAL**. That is fine while you work.
  The merge and release steps need an exact, committed run, and [Step 4](4-package-and-release.md) does that for you.
- **Add one plain-English line** under `## Unreleased` in `_framework\docs\E2E-COVERAGE.md` for anything a user can see. The
  wizard reminds you.
- **Finish the test-environment plan** (`_framework\docs\TEST-ENVIRONMENT.md`). Ask Claude Code: *"Interview me to complete
  _framework/docs/TEST-ENVIRONMENT.md."*

## If something goes wrong

| You see | Do this |
|---|---|
| A settings error in red | The wizard names the file and the rule. Ask Claude Code to fix it. Rules: [CONFIGURATION.md](CONFIGURATION.md) |
| `NOT YET` with failing checks | Ask Claude Code to fix them. Do not change a test to make it pass unless the behaviour was meant to change |
| Nothing ran / `0 checks` | Normal for a brand-new project. Ask Claude Code to write tests together with the code |

**Previous:** [Step 2](2-start-project.md). **Next:** [Step 4: package for Staging or Production](4-package-and-release.md), or, if you are only handing off, [Step 5](5-hand-off.md).
