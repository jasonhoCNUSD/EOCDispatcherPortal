# EOCDispatcherPortal

_One or two sentences: what this app does and who uses it. (Replace this line.)_

Four things you will want to do, in the order you will want them:

1. [**Set up your computer and run the site**](#1-set-up-your-computer-and-run-the-site): one script.
2. [**Make a change with Claude Code**](#2-make-a-change-with-claude-code): describe it in plain English.
3. [**Read the test report**](#3-read-the-test-report): the proof that the code matches production before you start, and that only what you asked for changed afterwards.
4. [**Deploy to production**](#4-deploy-to-production): build one package, then install it on Test, Staging and Production.

Just created this project, with no app yet? Start at [Brand-new project](#brand-new-project-just-scaffolded) instead.

---

## 1. Set up your computer and run the site

**Before you start (a person has to do this):** have a GitHub account and ask the project owner to add you as a
collaborator on this repo **and on the two framework repos, `project-template` and `.github`**. Nothing below works
until that is done. (You don't clone the framework repos yourself: `Setup.ps1` does it for you, see step 1 below.)

Open **PowerShell** (Start menu, type "PowerShell") and paste these. They work on a blank machine and are safe
to repeat.

```powershell
# Only if `git --version` says "not recognized": install Git, then CLOSE this window and open a new one
winget install --id Git.Git -e --source winget --accept-package-agreements --accept-source-agreements

# CNUSD network fix, and allow the setup scripts to run (both once per computer)
git config --global http.sslBackend schannel
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned

# Get the code, then set everything up
New-Item -ItemType Directory -Path C:\CNUSDCode -Force | Out-Null
cd C:\CNUSDCode
git clone https://github.com/jasonhoCNUSD/EOCDispatcherPortal.git
cd EOCDispatcherPortal
.\_framework\scripts\Setup.ps1
```

The first `git clone` opens a browser window: sign in to GitHub and click **Authorize Git Credential Manager**.

`Setup.ps1` does the rest, and stops at the first thing that goes wrong, saying which step it was:

| Step | What it does |
|---|---|
| 1 | Installs Git, the GitHub CLI (`gh`, for opening pull requests from the terminal; it opens a browser once so you can sign in), the .NET SDK, VS Code and its extensions (including Claude Code), and clones the two shared framework repos, `project-template` (the scripts and shared files) and `.github` (the standards and guides), into `C:\CNUSDCode` next to this project. `/framework-sync` and the guides need them there. If a clone fails, it warns and prints the command to run once you have access. |
| 2 | Asks for this PC's own values (such as which SQL Server you develop against) and any secrets. Secrets come from the IT Password Safe; press Enter to skip any. |
| 3 | Creates your development database if it doesn't exist and applies its tables (does nothing if the app has no database) |
| 4 | Builds the app, runs all the tests and **opens your baseline test report**: the proof that the code you just downloaded is what was last released, and that every check still passes. [What to look for](#before-the-change-is-the-code-what-is-in-production) |
| 5 | Starts the site, checks that it answers, and opens it in your browser |

It is done when your browser shows the running site (and the baseline report is open in another tab). Press any key in the PowerShell window to stop the site. If
you close the window, or run the setup again later, nothing is lost: it skips whatever is already done.

Useful options: `.\_framework\scripts\Setup.ps1 -SkipTests` (faster, proves less), `-NoRun` (don't start the site),
`-Stop` (check the site answers, then stop it). `-SkipTests` also skips the baseline report, so you would have to run it
yourself before your first change.

To run the site again later: `dotnet run --project EOCDispatcherPortal.Web`. After a `git pull` that brings in new
database changes, run `.\_framework\scripts\Update-Database.ps1` first.

**Prefer to do it one step at a time, or something failed?** [_framework/docs/GETTING-STARTED.md](_framework/docs/GETTING-STARTED.md) explains
each script and ends with "If something goes wrong", including how to get the latest code or start again from
scratch.

**Under the hood:** [What each setup script does](_framework/docs/GETTING-STARTED.md) · [Getting a project and credentials](https://github.com/jasonhoCNUSD/.github/blob/main/docs/02-get-a-project-and-credentials.md)

---

## 2. Make a change with Claude Code

Every change is made on its own **branch**: a private copy of the code where you can work without touching the real thing. Only after someone reviews it does it join the approved code (`main`). Nobody works on `main` directly.

You don't need to run any commands for this. Tell Claude Code what you want and it does the branch and the checks for you.

1. **Ask for the change.** Open the folder in VS Code (`code .`), open the Claude Code panel, and describe the change in plain English: what you want, who uses it, and how you'll know it works. Claude starts a new branch, runs the test report as your **baseline**, and explains it to you. If the baseline isn't green, stop and tell the project owner: the app was already broken. [How to read it](#before-the-change-is-the-code-what-is-in-production).
2. **Answer its questions.** Claude may ask about other systems before it starts. That is a safety check working, so just answer plainly. A worked example is in [_framework/docs/FIRST-PROMPT.md](_framework/docs/FIRST-PROMPT.md).
3. **Try it.** Type `/run` in Claude Code to see the change working in the real app.
4. **Prove it.** Ask Claude to run the test report again, then read it as described in [section 3](#after-the-change-did-only-the-expected-things-change). Your feature should read CHANGED and everything else UNCHANGED.
5. **Share it.** Ask Claude to "open a pull request". Someone reviews it, and once they say yes, Claude merges it into `main`.

**Under the hood:** [What each step does, and the commands behind it](_framework/docs/CHEAT-SHEET.md) (sections 4 to 6) · [Make a change with Claude Code](https://github.com/jasonhoCNUSD/.github/blob/main/docs/04-make-a-change-with-claude-code.md)

### Where you are on the timeline

The names of branches and tags tell you where a piece of code sits between "idea" and "in production":

```text
 your branch       approved code      release branch       tags
 ───────────       ─────────────      ──────────────       ─────────────────────
 feature/1.26-  →  main          →    release/1.26.0   →   v1.26.0-rc1  (testing on Staging)
 new-status        (reviewed)         (frozen for          v1.26.0      (shipped to Production)
 "being built"                         testing)
```

| If you see... | It means |
|---|---|
| `feature/1.26-...` or `fix/1.25.1-...` | A change in progress. The number is the release it is **aiming for**, not a promise. A feature aims for the next minor number (1.25 to 1.26) and a fix for the next patch (1.25.0 to 1.25.1). |
| `main` | The approved code, always safe to release. A fresh copy of the project starts here. |
| `release/1.26.0` | A release being tested. Only fixes go in. |
| `v1.26.0-rc1` | A **release candidate**: a snapshot sent to Staging to rehearse. `rc2`, `rc3` follow if a fix is needed. |
| `v1.26.0` | The final release, exactly what runs in Production. |

**With a fresh copy of the code** you are on `main`. The baseline report compares you to the last release (the newest `v` tag): *all features UNCHANGED* means you have exactly what is in Production. If some read CHANGED, approved changes are waiting for the next release; the `## Unreleased` list in [_framework/docs/E2E-COVERAGE.md](_framework/docs/E2E-COVERAGE.md) says what.

**Under the hood:** [How version numbers and branches work](https://github.com/jasonhoCNUSD/.github/blob/main/docs/07-branching-and-history.md#how-version-numbers-work)

---

## 3. Read the test report

This is the safety check on Claude Code. Its job is to prove, before anything goes to production, that **nothing that
already worked has broken** and that **nothing unintended has slipped in**. It exists so that nobody has to read code
to know that a change did what was asked and nothing else.

`pwsh _framework/scripts/New-TestReport.ps1` runs every test and writes `_framework\test-reports\latest.html` (it opens in
your browser). The report compares the results with the **newest saved report in `_framework\test-reports\history\`**,
which is the one saved with the last release, so it always answers "how is this code different from what was last
released?" You read it twice for every change: once **before** (your baseline) and once **after**.

- **Setup already gave you your baseline.** `Setup.ps1` step 4 ran the report on the code you downloaded.
- **Every report explains itself:** it opens with a "How to read this report" box that changes with what it found.
- **New to it? Type `/test-report-tour` in Claude Code:** it walks you through your own report, one section at a
  time (Claude also offers it the first time you start a feature on a computer).
- **Want the whole picture** of how the report fits into the framework (setup, changes, pull requests, releases)?
  Read [_framework/docs/TEST-REPORT-GUIDE.md](_framework/docs/TEST-REPORT-GUIDE.md).

### Before the change: is the code what is in production?

You get this report from `Setup.ps1` the first time, and Claude runs it again when it starts a feature or a fix. Before
any edit, you want:
- A **green banner**, *ALL CHECKS PASSED*, and the line *"Every check from the previous run is still present and
  still passes."*
- **Every feature labelled UNCHANGED**, and the tiles showing **0 new, 0 removed, 0 failing now**. That means the
  tests on this machine give the same results as the last production release.
- The same headline numbers as last time (for example "106 checks, all passing"). Write them down for the next read.

If not, **stop and tell the project owner**; don't build on it:

| You see | It means |
|---|---|
| Red banner, failing checks | The app was already broken before your change |
| Yellow, "checks were removed" | This machine has fewer checks than the last release: run `git pull` |
| Features marked CHANGED or NEW with no change made | The code on `main` is not what was released (something merged since, or released code wasn't archived) |
| Yellow, "uncommitted changes" | You have unsaved edits: commit or discard them and run again |

### After the change: did only the expected things change?

Run it again when Claude says it is done. Read it top to bottom:
1. **The banner** must be green. Red means something fails: paste the failing line to Claude and ask it to
   explain and fix it **without weakening the check**.
2. **The tiles**: for a normal feature expect a few **new**, **0 removed**, **0 failing now**.
3. **"What changed since the last run"** lists the change in plain English. Read every NEW line: *does this
   describe what I asked for, and nothing more?* Anything you asked for that isn't listed was not tested; an extra
   behaviour you didn't ask for is a surprise feature. Either way, go back to Claude.
4. **Results by feature**: your feature reads **CHANGED** (with NEW tags) and every other feature **UNCHANGED**.
   That is your evidence the rest of the app was not touched. If a feature you didn't mean to change reads
   CHANGED, ask Claude why before going further.
5. **Screenshots** on the browser checks show what a user would see: look at the new ones.

Red flags: a feature you didn't touch is CHANGED or failing; checks **removed** or **reworded** that you didn't ask
for (deleting a test can hide a lost feature); your feature has no NEW checks; checks marked "(auto-worded)", which
lack a plain-English description.

When you cut a release, the report is saved (`-Archive`) and committed, and that saved report becomes the baseline for
the next change. Full guide: [read the report](https://github.com/jasonhoCNUSD/.github/blob/main/docs/05-read-the-report.md).

**Under the hood:** [How the report fits into setup, changes and releases](_framework/docs/TEST-REPORT-GUIDE.md)

---

## 4. Deploy to production

Every change reaches production the same way: **one package, built once, installed on each server in turn.**
Test, Staging and Production never build anything and never need Git or the .NET SDK.

1. **Merge the pull request** into `main` after review. Ask Claude Code to merge it: it explains what the change does and what was
   tested, asks you "Shall I merge it?", and only after your yes runs `Merge-PullRequest.ps1`. That script checks the pull request is
   ready and writes a comment on it recording who said yes (your signed-in Windows user, your GitHub account, the time and your words).
   If Claude Code is ever not allowed to run it, run `_framework\scripts\Merge-PullRequest.ps1 -Number N` yourself in a terminal instead: it shows the same
   checks, asks for your yes and records it the same way.
2. **Get ready early.** The first time for each server, type `/prepare-environment Staging` (later
   `/prepare-environment Production`) in Claude Code. It asks one question at a time and lists what other people
   must supply (server names, service accounts, database access). Do this early: those people take time.
3. **Cut a release candidate** (a developer PC or the Test server, on a clean `main`). One script does it, and it
   stops at the first failing check:
   ```powershell
   _framework\scripts\New-Release.ps1 -Version 1.0.0 -Step Prepare
   ```
   It makes the `release/1.0.0` branch, moves this release's lines in `E2E-COVERAGE.md` out of `Unreleased`, runs
   **all** the tests, saves the passing test report with the code, and tags `v1.0.0-rc1`. A fix found later goes
   into the release branch and `-Step Prepare` is run again for `rc2`.
   Then, **on the Test server**, build the package from that tag:
   ```powershell
   git switch --detach v1.0.0-rc1
   _framework\deploy\New-ReleasePackage.ps1                                   # or double-click _framework\deploy\Run-Package.bat
   ```
   This checks the settings, runs the tests, and builds one zip under `C:\CNUSDCode\Releases\EOCDispatcherPortal\`.
4. **Install on Test** and run the browser checks, then copy the **same zip** to **Staging** (someone other than
   the developer installs it there) and finally to **Production**. On each server, unzip, then run
   `_framework\deploy\Run-Install.bat` as Administrator. It asks only for the account the app runs as and any secrets, and
   applies the database changes.
5. **Make it official.** Once the release candidate is good on Staging:
   ```powershell
   _framework\scripts\New-Release.ps1 -Version 1.0.0 -Step Ship
   ```
   It only goes ahead if the newest candidate passed and nothing has changed since. It tags `v1.0.0` on exactly the
   tested code, publishes a GitHub Release with the **passing test report attached**, and opens a pull request that
   merges the release branch back into `main`. Build the package from the `v1.0.0` tag and install it on Production.
   If anything goes wrong, `Install-Release.ps1 -Rollback` returns to the previous release (the database stays as it is).
6. **Leave a clean slate.** Ask Claude Code to merge that pull request (the script always uses **Create a merge commit**, and for a release it
   also checks the official release and its passing test report exist), then run:
   ```powershell
   _framework\scripts\New-Release.ps1 -Version 1.0.0 -Step Close
   ```
   It checks the release is part of `main`, deletes the release branch and confirms no `release/` or `hotfix/` branch
   still holds work that `main` lacks. The next person starts from `main` with nothing left behind.

Full instructions for whoever installs: [_framework/deploy/INSTALL-RUNBOOK.md](_framework/deploy/INSTALL-RUNBOOK.md). The commands in
order: [_framework/docs/CHEAT-SHEET.md](_framework/docs/CHEAT-SHEET.md) sections 7 to 9. The whole path from idea to production:
[From idea to production](https://github.com/jasonhoCNUSD/.github/blob/main/docs/09-from-idea-to-production.md).

**Under the hood:** [How a release is built and installed](https://github.com/jasonhoCNUSD/.github/blob/main/docs/06-release.md)

---

## Brand-new project (just scaffolded)

You are here because `project-template`'s scaffold script just created this project: the code, tests, scripts
and rules are in place, but there is no app yet. (To scaffold another project, follow the
[project-template README](https://github.com/jasonhoCNUSD/project-template#readme).)

1. **Publish it to GitHub.** Open this folder in VS Code, then in its terminal:
   ```powershell
   git remote add origin https://github.com/jasonhoCNUSD/EOCDispatcherPortal.git
   git push -u origin main
   ```
   Then, on GitHub, protect `main` so every later change goes through a pull request (the project-template
   README, step 6, has the clicks).
2. **Set up this computer.** `.\_framework\scripts\Setup.ps1` (see [section 1](#1-set-up-your-computer-and-run-the-site)).
   There is no app to run yet, so use `-NoRun` if it can't start the site.
3. **Fill in the placeholders.** Ask Claude Code: *"Fill in the remaining [bracketed] placeholders in CLAUDE.md,
   and list the `__PLACEHOLDERS__` in _framework\deploy\app-manifest.json that I need to get from someone, and who to ask."*
4. **Record how testing avoids harming real data.** Ask Claude Code: *"Interview me to complete
   _framework/docs/TEST-ENVIRONMENT.md."* The test report warns until it says `STATUS: COMPLETE`.
5. **Give Claude Code its first prompt.** Fill in [_framework/docs/FIRST-PROMPT.md](_framework/docs/FIRST-PROMPT.md) and paste it into the Claude
   Code panel.
6. **Try what it built** (`dotnet run --project EOCDispatcherPortal.Web`; run `.\_framework\scripts\Update-Database.ps1` first if
   the app uses a database), then **save the first report**:
   `pwsh _framework/scripts/New-TestReport.ps1 -Release v0.1.0-rc1 -Archive`, and commit `_framework\test-reports\history\`.

From here the project is an existing app: every later change follows [section 2](#2-make-a-change-with-claude-code),
and releases follow [section 4](#4-deploy-to-production).

---

## One-time GitHub sign-in (needs a person)

Setup installs the GitHub CLI (`gh`), but **signing it in needs you**: it opens a web page where you approve the sign-in, and
nobody, including Claude Code, can do that part for you. It happens once per PC (Setup does it; if you skipped it, run it later).

1. Run `gh auth login --hostname github.com --git-protocol https --web --skip-ssh-key` in your own terminal.
2. It shows a one-time code such as `ABCD-1234` and opens github.com. Sign in with **your own** GitHub account, type the code, and
   click **Authorize**.
3. Check it: `gh auth status` should say "Logged in to github.com account <you>".

Your account must already have access to the project and to the two framework repositories (ask the repository owner to add you as
a collaborator). Without sign-in everything except opening and merging pull requests from the terminal still works, and you can
use the GitHub website for those. Merging records **your** Windows user and GitHub account on the pull request, so use your own account on your own PC.

## How the framework assumes you work

The framework is deliberately simple, and that only holds if work happens in one way. **It assumes one person (with
Claude Code) works on the project at a time, on one PC.** There is never a second copy of the project being changed on
another machine, and never two changes in progress that touch the same files. If you need that, ask first: it needs
rules this framework doesn't have.

What follows from it, and what the scripts check for you:

- **One piece of work at a time.** Finish a change (merged pull request) before starting the next. `New-FeatureBranch.ps1`
  and `New-Release.ps1` warn when unfinished branches are sitting on GitHub, and stop if `main` on this PC holds
  commits GitHub doesn't have. Both are signs that work happened somewhere else or skipped a pull request.
- **Always start from the latest `main`.** The scripts pull before they branch, so a change never starts on old code.
- **Everything reaches `main` by pull request**, never by pushing to it.
- **Merging pull requests.** A normal change can be merged any way the reviewer likes. The **release pull request**
  (release branch back into `main`) must use **Create a merge commit**, not squash and not rebase, otherwise the release
  tag stops being part of `main`'s history. `New-Release.ps1 -Step Ship` checks that the repository allows merge commits and
  that the merge back will not conflict with anything newer on `main`, and stops with the fix if not. If the repository
  owner has turned merge commits off (squash-only), turn **Allow merge commits** on under Settings > General > Pull Requests.
- **One PC for a release.** Run all three release steps from the same clone. Building the package can happen on
  the Test server: it just fetches the tag (`git fetch --tags`, then `git switch --detach v1.0.0`).

## Everything else

| I want to... | Read |
|---|---|
| Know what to run, and when | [_framework/docs/CHEAT-SHEET.md](_framework/docs/CHEAT-SHEET.md) |
| Set up this computer one step at a time, or fix a failed setup | [_framework/docs/GETTING-STARTED.md](_framework/docs/GETTING-STARTED.md) |
| Ask Claude Code to build or change something | [_framework/docs/FIRST-PROMPT.md](_framework/docs/FIRST-PROMPT.md), then [CLAUDE.md](CLAUDE.md) |
| See how testing avoids harming real data | [_framework/docs/TEST-ENVIRONMENT.md](_framework/docs/TEST-ENVIRONMENT.md) |
| Understand the test report and how it fits into setup, changes and releases | [_framework/docs/TEST-REPORT-GUIDE.md](_framework/docs/TEST-REPORT-GUIDE.md) |
| See what the browser tests prove, release by release | [_framework/docs/E2E-COVERAGE.md](_framework/docs/E2E-COVERAGE.md) |
| Understand a setting | [_framework/docs/CONFIGURATION.md](_framework/docs/CONFIGURATION.md) |
| Know what servers, accounts and databases the app needs | [_framework/deploy/APP-MANIFEST.md](_framework/deploy/APP-MANIFEST.md) |
| Install a release on a server | [_framework/deploy/INSTALL-RUNBOOK.md](_framework/deploy/INSTALL-RUNBOOK.md) |
| See past test reports | `_framework/test-reports/history/index.md` |

## Where things are

Three folders sit side by side in `C:\CNUSDCode`: this project, `project-template` (scripts and shared files) and
`.github` (standards and guides). `Setup.ps1` clones the last two for you.

The project itself (`EOCDispatcherPortal.*` folders and the `.slnx`) and the few files tools require at the root (`CLAUDE.md`,
`README.md`, `.claude/`, `.config/`, `global.json`, `.gitignore`, `.gitattributes`) are all you see at the top level.
Everything that supports the project, and is not the app, is in **`_framework/`**: `docs/` (guides and records),
`_framework/scripts/`, `_framework/githooks/`, `_framework/deploy/` (release packaging and install), `_framework/test-reports/`, and the report settings.

## The rules behind all of this

These live in the org-wide [`.github` repo](https://github.com/jasonhoCNUSD/.github#readme): its README lists
every guide in order, and [POLICY.md](https://github.com/jasonhoCNUSD/.github/blob/main/POLICY.md) holds the
standards. The scripts and shared files come from
[`project-template`](https://github.com/jasonhoCNUSD/project-template).
