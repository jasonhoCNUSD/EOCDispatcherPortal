# Advanced: every script, and what the wizards run for you

Most people only need the five wizards (the README). This page is for running **one piece** by hand, for
automation, and for understanding what a wizard does underneath. `<App>` is the project's name.

## What each wizard runs

| Wizard | Runs, in order | Run a piece alone when |
|---|---|---|
| **1-Setup-Computer** (project-template) | `templates\scripts\bootstrap-machine.ps1 -SkipLocalSettings` | You only want the tools reinstalled |
| **2-Start-Project** (project-template) | `New-DotNetProjectScaffold.ps1` (new) or `gh repo clone` (existing), then `Setup.ps1` (`bootstrap-machine`, `setup-secrets`, `Update-Database`, `verify-setup -Report`, run the site), then `New-FeatureBranch.ps1` | You changed a secret (`setup-secrets.ps1`) or need only the database (`Update-Database.ps1`) |
| **3-Test-Project** | `Test-AppSettings.ps1`, `New-TestReport.ps1`, plus housekeeping checks | You want one test layer: `dotnet test <App>.UnitTests` |
| **4-Package-Project** | `Test-AppSettings.ps1 -Environment`, `3-Test-Project`, `gh pr create`, `Merge-PullRequest.ps1`, `New-Release.ps1 -Step Prepare/Ship/Close`, `_framework\deploy\New-ReleasePackage.ps1` | You script a release, or run a single release step |
| **5-Finish-Project** | git and `gh` checks, `Test-PromptLogs.ps1` | You only want the prompt-log check |

On the server, `Install-Release.ps1` (and its `Run-Check.bat` / `Run-Install.bat` shortcuts) is separate and self-contained: it is
the one thing a Staging or Production server runs, from inside the unzipped package.

Every script has built-in help: `Get-Help .\_framework\scripts\New-Release.ps1 -Full`.

## Framework settings

`project-template\framework-settings.json` holds the GitHub account (`githubOwner`) and the working folder (`workFolder`) the
wizards use. When projects move to a new account or organization, change it there.

## The individual commands, by moment
## 1. Once per computer: which kind of machine is it?

Three kinds of machine exist, and they need very different things. Set up only the kind you have.

| Machine | Its job | Needs | Does **not** need |
|---|---|---|---|
| **Developer PC** | Write, **build** and test the app | Git, the GitHub CLI (`gh`), the .NET SDK, VS Code with Claude Code, GitHub access | |
| **Test / build server** | **Builds** the release package from source, tries it out, runs the browser checks | Everything a developer PC has, plus IIS, the Hosting Bundle and Playwright browsers | |
| **Staging and Production server** | Only **runs** the app, from a release package | Windows Server, IIS, an Administrator account, and the zip. The Hosting Bundle installer is inside the zip | **No** Git, GitHub, .NET SDK, VS Code, Claude Code, winget or internet access. Nothing is compiled or downloaded there |

Sections 2 to 8 below are for the first two kinds. **Staging and Production only ever use section 9.**

**Developer PC**

| Run | What it does | Details |
|---|---|---|
| Follow the guide | Sets up Git, your GitHub sign-in and VS Code | [ENVIRONMENT-SETUP.md](https://github.com/jasonhoCNUSD/.github/blob/main/ENVIRONMENT-SETUP.md) |
| `_framework\scripts\bootstrap-machine.ps1` | Installs the GitHub CLI (and signs you in), the .NET SDK and VS Code extensions, and fills in this PC's own settings. Safe to run again. | `_framework/docs/TROUBLESHOOTING.md` |

**Test / build server**

| Run | What it does | Details |
|---|---|---|
| `Initialize-IisBuildServer.ps1` (from `project-template\server`, copied to `C:\CNUSDCode\ServerSetup`, run in Windows PowerShell as Administrator) | Installs IIS, the Hosting Bundle, the .NET SDK, Git, the EF tools and Playwright browsers. Safe to run again. | [POLICY.md](https://github.com/jasonhoCNUSD/.github/blob/main/POLICY.md) section 8 |

**Staging and Production server**

Nothing to install ahead of time. The server team provides Windows Server, IIS and an Administrator
account. The installer inside the release package adds the rest from the package itself. Go to
[section 9](#9-installing-on-a-server-test-staging-production).

## 2. Starting a brand-new app

Only once per app, from the `project-template` folder.

| Run | What it does | Details |
|---|---|---|
| `.\New-DotNetProjectScaffold.ps1 -ProjectName <App>` | Builds the whole project (app, tests, scripts, release tooling) wired to the rules, and publishes it to GitHub | [Start a new project](https://github.com/jasonhoCNUSD/.github/blob/main/docs/01-start-a-new-project.md) |
| Fill in `_framework/docs/FIRST-PROMPT.md`, then give it to Claude | Describes what to build in the shape Claude needs | `_framework/docs/FIRST-PROMPT.md` |
| Tell Claude: *"Interview me to complete _framework/docs/TEST-ENVIRONMENT.md."* | Records how testing avoids harming real data. Do this before building. | [Test environments](https://github.com/jasonhoCNUSD/.github/blob/main/docs/08-test-environments-and-production-safety.md) |

## 3. First time on an existing app, this computer

**The quick way:** after step 1, run `_framework\scripts\Setup.ps1`. It does steps 2, 3, 3b and 5 below in order, creates your
development database if it doesn't exist, and ends with the site running. The table is the same thing one step at a time.

| Order | Run | What it does |
|---|---|---|
| 0 | Blank machine only: `winget install --id Git.Git -e --source winget`, reopen the terminal, `git config --global http.sslBackend schannel` | Gets Git, so you can clone |
| 1 | `git clone <repo address>`, plus `project-template` and `.github`, into `C:\CNUSDCode` | Gets the code, the shared scripts and the rules |
| 2 | `_framework\scripts\bootstrap-machine.ps1` | Tools and this PC's settings (skip if done in step 1) |
| 3 | `_framework\scripts\setup-secrets.ps1` | Asks for this PC's own values and secrets (Enter keeps what is set). Secrets come from the IT Password Safe. Only needed to run the real app, not the tests. |
| 3b | `_framework\scripts\Update-Database.ps1` | Only if the app uses EF: creates your development database |
| 4 | `git config core.hooksPath _framework/githooks` | Turns on the check that runs before every push |
| 5 | `_framework\scripts\verify-setup.ps1` | Builds and runs all tests. A clean result proves this computer is set up correctly. Add `-Report` to run the tests through the test report instead (this is what `Setup.ps1` does, so you get your baseline report). How to read it: [TEST-REPORT-GUIDE.md](TEST-REPORT-GUIDE.md). |

Details: `_framework/docs/TROUBLESHOOTING.md`, [Get a project and credentials](https://github.com/jasonhoCNUSD/.github/blob/main/docs/02-get-a-project-and-credentials.md).

## 4. Before you change anything

Get a known-good starting point, so you can tell what *you* changed.

| Order | Run | What it does |
|---|---|---|
| 1 | `git switch main` then `git pull` | Starts from the latest code |
| 2 | `/framework-sync` (in Claude Code) | Checks whether the framework's shared scripts and rules have moved on. Reports first and changes nothing until you approve. Do it now if a framework update is due, not in the middle of a feature. |
| 3 | `_framework\scripts\New-FeatureBranch.ps1 -Description "<what you are doing>"` | A new branch named with the version it is aiming for (e.g. `feature/1.26-new-outage-status`), so `main` stays safe. Add `-Type fix` for bug fixes. Claude Code does this for you when you ask for a change. |
| 4 | `pwsh _framework/scripts/New-TestReport.ps1` | Runs every test layer and writes the plain-English report to `_framework\test-reports\latest.html`. It should be all green. This is your baseline. |

Details: [Check the baseline](https://github.com/jasonhoCNUSD/.github/blob/main/docs/03-check-the-baseline.md), [Branching](https://github.com/jasonhoCNUSD/.github/blob/main/docs/07-branching-and-history.md).

## 5. While you make the change

| When | Run | What it does |
|---|---|---|
| Describing the change | Plain English to Claude Code | Claude reads `CLAUDE.md` and `_framework/docs/TEST-ENVIRONMENT.md` first, and writes the code and its tests together. See [Make a change](https://github.com/jasonhoCNUSD/.github/blob/main/docs/04-make-a-change-with-claude-code.md). |
| Trying it by hand | `/run`, or `dotnet run --project <App>.Web` | Starts the app so you can look at it |
| After changing any setting | `_framework\scripts\Test-AppSettings.ps1` | Checks the settings files follow `_framework/docs/CONFIGURATION.md`. It also runs before every push. |
| Quick check of one layer | `dotnet test <App>.UnitTests` (or `.IntegrationTests`, `.E2E`) | Runs one layer of tests |
| Database change | `.\_framework\scripts\Update-Database.ps1` (add `-PendingOnly` to just list) | Creates or updates your development database from the EF migrations. Never aim it at Test, Staging or Production: the release package does that. |
| Optional extra review | `/code-review`, `/simplify`, `/security-review` | Claude reviews the change for bugs, cleanup and security |

## 6. After the change

| Order | Run | What it does |
|---|---|---|
| 1 | `pwsh _framework/scripts/New-TestReport.ps1` | Runs everything again and opens the report. Your feature should read **CHANGED** with **NEW** checks, and every other feature **UNCHANGED**. See [Read the report](https://github.com/jasonhoCNUSD/.github/blob/main/docs/05-read-the-report.md). |
| 2 | Check `_framework/docs/E2E-COVERAGE.md` | There should be one new plain-English line under `## Unreleased` for any visible behaviour that changed |
| 3 | `git add <files>` then `git commit -m "feat: <what>"` | Saves the change. Do this **before** the final test report, so the report describes exactly this commit. Start with `feat:`, `fix:`, `chore:`, `docs:`, `test:` or `refactor:`. |
| 3b | Skim `_framework/prompts/<today> - <session title>.md` | The prompt log is written by itself as you work and committed with your change. Read it once for anything private; the commit is stopped if a password or key is left in it. See `_framework/prompts/README.md`. |
| 4 | `git push` | Shares the branch. The pre-push check runs the settings check and all tests first. |
| 5 | `gh pr create --fill` (or ask Claude Code to open a pull request, or use the GitHub website) | Review it. Nobody pushes to `main` directly. If `gh` says you are not signed in, a person must run `gh auth login --hostname github.com --git-protocol https --web` once (a browser opens; Claude cannot do it). |
| 6 | Ask Claude Code to merge it (`_framework\scripts\Merge-PullRequest.ps1 -Number N -Approval "<your yes>"`) | Claude opens the pull request, stops, and asks "Shall I merge it?" (merging is always its own step). The script checks the pull request is ready, already contains the latest `main`, and that the newest test report ran every check on exactly this commit and passed (if not, it says what to do: bring `main` in, or run the report again), comments who authorized it (Windows user, GitHub account, time, your words) and merges with a merge commit. A bare `gh pr merge` is refused by the project settings. Run it yourself without `-Approval` and it asks for your yes at the keyboard. |

## 7. Preparing an environment (do this early)

| Run | What it does | Details |
|---|---|---|
| `/prepare-environment Staging` (later `/prepare-environment Production`) | Asks for each missing server, account and database value one question at a time, records what you know, and lists who to ask for the rest. It installs nothing and never asks for a password. | [From idea to production](https://github.com/jasonhoCNUSD/.github/blob/main/docs/09-from-idea-to-production.md) |

## 8. Building a release

From a clean `main`, on the one PC the project is developed on (the framework assumes one person, one PC, one change at a time). The script stops at the first problem and says what to do. The release pull request must be merged with **Create a merge commit**; Ship checks the repository allows it.

| Order | Run | What it does |
|---|---|---|
| 1 | `_framework\scripts\New-Release.ps1 -Version 0.1.0 -Step Prepare` | Cuts `release/0.1.0`, rolls the release notes, runs **all** tests, saves the passing report with the code and tags `v0.1.0-rc1`. Run it again after a fix for `rc2`. |
| 2 | On the Test server: `git switch --detach v0.1.0-rc1`, then `_framework\deploy\New-ReleasePackage.ps1` (or double-click `_framework\deploy\Run-Package.bat`) | Checks the settings, runs the unit and integration tests, and builds one zip under `C:\CNUSDCode\Releases\<App>\`. Try it on Test and Staging (section 9). |
| 3 | `_framework\scripts\New-Release.ps1 -Version 0.1.0 -Step Ship` | Only if the newest candidate passed and nothing changed since: tags `v0.1.0`, publishes a GitHub Release with the passing test report attached, opens the pull request back into `main`. Build the package from the `v0.1.0` tag and install it on Production. |
| 4 | Merge that pull request with **Create a merge commit**, then `_framework\scripts\New-Release.ps1 -Version 0.1.0 -Step Close` | Confirms `main` has everything, deletes the release branch, prints **CLEAN SLATE**. |

Details: [Commit, review, release](https://github.com/jasonhoCNUSD/.github/blob/main/docs/06-release.md), `_framework\deploy\APP-MANIFEST.md`.

## 9. Installing on a server (Test, Staging, Production)

Run from inside the unzipped package, in PowerShell **as Administrator**. The **same zip** goes to every
environment. Staging is run by someone other than the person who built it.

| Order | Run | What it does |
|---|---|---|
| 1 | `.\Install-Release.ps1 -Environment <Test\|Staging\|Production> -CheckOnly` (or right-click `Run-Check.bat`, Run as administrator) | Changes nothing. Lists what is missing, and who to ask for each item. Repeat until nothing is red. |
| 2 | `.\Install-Release.ps1 -Environment <...>` (or `Run-Install.bat`) | Installs step by step, asking before each change. Success reads `Result: installed and responding`. |
| 3 | `dotnet test <App>.E2E` (Test server only) | Runs the browser checks against the installed app |
| If it goes wrong | `.\Install-Release.ps1 -Environment <...> -Rollback` | Puts the previous version back. The database is **not** rolled back. |

Details: `_framework\deploy\INSTALL-RUNBOOK.md` (also inside every package).

## 10. Keeping up with the framework

When the shared scripts or rules in `project-template` or `.github` have changed.

| Run | What it does |
|---|---|
| `/framework-sync` | Compares this project with the framework. Phase 1 is a report only; it changes nothing until you approve. Then it updates shared files and merges new rules into the project's own files without overwriting its content. |
| `.\Update-ProjectTools.ps1 -Project C:\CNUSDCode\<App>` (run from `project-template`; add `-Apply` to copy) | Just the shared scripts, without the audit. Review `git diff`, then commit as `chore: update project-template tools`. |

Never edit a shared script inside a project. A fix belongs in `project-template`.

## 11. Demos and undoing things with git

| Want to | Run |
|---|---|
| Mark the current state permanently | `git tag -a <name> -m "<note>"` |
| Start a throwaway branch from that state | `git switch -c feature/demo-run-1 <name>` |
| Throw the demo away and go back | `git switch <another-branch>` then `git branch -D feature/demo-run-1` |
| See what changed | `git status`, `git diff`, `git log --oneline` |
| Back up a tag or branch to GitHub | `git push origin <name>` |

## Reading order for the guidance files

1. This sheet.
2. [`.github` README](https://github.com/jasonhoCNUSD/.github#readme): the guides in order.
3. [From idea to production](https://github.com/jasonhoCNUSD/.github/blob/main/docs/09-from-idea-to-production.md): the whole journey on one page.
4. [POLICY.md](https://github.com/jasonhoCNUSD/.github/blob/main/POLICY.md): the rules and the reasons.
5. In the project: `CLAUDE.md` (what Claude follows), `_framework/docs/CONFIGURATION.md`, `_framework/docs/TEST-ENVIRONMENT.md`, `_framework/docs/E2E-COVERAGE.md`, `_framework\deploy\APP-MANIFEST.md`, `_framework\deploy\INSTALL-RUNBOOK.md`.

## How the framework assumes you work

The framework is deliberately simple, and that only holds if work happens in one way. **It assumes one person (with Claude Code)
works on the project at a time, on one PC.** There is never a second copy of the project being changed on another machine, and never
two changes in progress that touch the same files. If you need that, ask first: it needs rules this framework does not have.

- **One piece of work at a time.** Finish a change (merged pull request) before starting the next. The scripts warn when unfinished
  branches sit on GitHub, and stop if `main` on this PC holds commits GitHub does not have.
- **Always start from the latest `main`.** The scripts pull before they branch.
- **Everything reaches `main` by pull request**, never by pushing to it.
- **The release pull request must use "Create a merge commit"**, not squash or rebase, or the release tag stops being part of
  `main`'s history. `New-Release.ps1 -Step Ship` checks this and stops with the fix.
- **One PC for a release.** Run all release steps from the same clone. Building the package can happen on the Test server: it fetches the tag.