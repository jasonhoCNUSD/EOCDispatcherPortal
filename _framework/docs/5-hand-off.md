# Step 5: Leave it ready for the next person

Run this when you stop working, for the day or for good. The next person (or you, in a month) should be able to pick the project up
without asking you anything.

## Do this

```powershell
.\_framework\scripts\5-Finish-Project.ps1
```

It checks, in plain English, that:

- nothing exists only on your computer (no unsaved changes, nothing unpushed)
- your work is in `main`, or parked on GitHub in an open pull request
- the prompt log holds no passwords or keys
- the release note (`E2E-COVERAGE.md`) and the test-environment plan are up to date
- no leftover `release/` or `hotfix/` branch holds work that `main` does not have
- **the instructions still match the code.** It gives you one sentence to ask Claude Code, then asks you to confirm:

  > Check README.md, CLAUDE.md and _framework/docs against the code as it is now, and fix anything out of date or missing.

Review what Claude changes, and commit it like any other change.

## What "done" looks like

| Result | Meaning |
|---|---|
| **CLEAN SLATE** | Everything is in `main`. The next person starts from `main` |
| **PARKED** | The work is safely on GitHub in a pull request. The next person can pick it up, but the project is not closed out until it is merged ([Step 4](4-package-and-release.md), choice 4, or merge the pull request) |
| **NOT READY YET** | It lists exactly what is left. Do those and run it again |

The next person simply runs `.\2-Start-Project.ps1` and picks the project ([Step 2](2-start-project.md)).

## Framework out of date?

If you have not touched a project for a few weeks, bring the shared scripts and rules up to date first: in Claude Code, type
`/framework-sync`. It shows a report before changing anything and keeps your own content.

**Previous:** [Step 4](4-package-and-release.md).
