# Getting started on EOCDispatcherPortal

For anyone picking up this project for the first time — whether or not you've touched it (or
GitHub, or this codebase) before. This assumes nothing about your machine.

**This guide is for a developer PC** (or the Test/build server), the machines that compile the code.
A Staging or Production server never follows it: those need no Git, GitHub, .NET SDK or VS Code, only
the release package and `_framework\deploy\INSTALL-RUNBOOK.md`.

There are two kinds of steps below: things a **script does for you**, and things **only a human
can do** (granting access, looking up a password). They're called out explicitly so you always
know which is which.

If you get stuck on something not covered here, that's a gap in this guide — fix the guide, not
just your machine, so the next person doesn't hit the same wall. (This mirrors the org-wide
`ENVIRONMENT-SETUP.md` in the `.github` repo — that file covers the GitHub-account-and-first-login
mechanics in more depth; this one is EOCDispatcherPortal-specific and scripted where that one is
manual.)

## The quick way: one script

With Git installed and the repo cloned (Steps 0 to 2 below), one command does everything else and ends
with the site running in your browser:

```powershell
.\_framework\scripts\Setup.ps1
```

It runs `bootstrap-machine.ps1`, `setup-secrets.ps1`, `Update-Database.ps1` and `verify-setup.ps1` in
order, creates your development database if it doesn't exist, then starts the site and checks it answers. Its test
step also writes and opens your **baseline test report**: the proof that the code you downloaded is what was last
released and that every check passes (how to read it: `_framework/docs/TEST-REPORT-GUIDE.md`).
It stops at the first failure and names the step, and is safe to re-run. Options: `-SkipTests` (build
only), `-NoRun` (don't start the site), `-Stop` (check the site, then stop it).

The rest of this guide is the same thing one step at a time, for anyone who wants to run a single step or
needs to see what failed.

## The whole thing in order

Every command, in the order to run it, for a developer PC. Each is explained in the step named beside it.
Run them in the VS Code terminal, or in PowerShell for the first two.

```powershell
# Step 1 — blank machine only (skip if `git --version` already works)
winget install --id Git.Git -e --source winget --accept-package-agreements --accept-source-agreements
#   ...close PowerShell, open a new window, then:
git config --global http.sslBackend schannel

# Step 2 — get the code
New-Item -ItemType Directory -Path "C:\CNUSDCode" -Force
cd C:\CNUSDCode
git clone https://github.com/jasonhoCNUSD/EOCDispatcherPortal.git
git clone https://github.com/jasonhoCNUSD/project-template.git
git clone https://github.com/jasonhoCNUSD/.github.git
cd EOCDispatcherPortal

# Step 3 — install the tools and enter this PC's own settings
.\_framework\scripts\bootstrap-machine.ps1

# Step 4 — prove it works
.\_framework\scripts\verify-setup.ps1

# Step 5 — only to run the app for real
.\_framework\scripts\setup-secrets.ps1        # skip if bootstrap already asked
dotnet run --project EOCDispatcherPortal.Web
```

If a step fails, see **If something goes wrong** at the bottom.

## Step 0 — human action: get access

1. **GitHub account.** If you don't have one, create a free account at
   [github.com/signup](https://github.com/signup).
2. **Get added as a collaborator.** Send your GitHub username to whoever owns this repo and ask
   to be added (repo → Settings → Collaborators and teams → Add people). Nothing below will work
   until this is done.
3. **Access to the framework repos.** The same collaborator request covers `project-template` and
   `.github` (Step 2 clones them), unless they are public.
4. **IT Password Safe access.** You'll need this later (Step 5) to actually run the app
   against real external systems — not needed to clone, build, or validate the test suite. Ask
   whoever administers the password safe for access to this project's entries if you don't have
   it yet.

Nobody can script either of these — they're deliberate human gates, not oversights.

## Before the first feature: the test-environment plan

`_framework/docs/TEST-ENVIRONMENT.md` records how testing avoids harming real data. Ask Claude Code: *"Interview me to
complete _framework/docs/TEST-ENVIRONMENT.md."* The test report warns until it says `STATUS: COMPLETE`.

## Step 1 — install Git (blank machine only)

`_framework\scripts\bootstrap-machine.ps1` lives **inside this repo**, so on a blank machine you can't run it
until you've cloned the repo, and you can't clone without Git. Break the loop by installing Git by
hand, once. If `git --version` already prints a version, skip to Step 2.

Open PowerShell (Start menu, type "PowerShell") and run:

```powershell
winget install --id Git.Git -e --source winget --accept-package-agreements --accept-source-agreements
```

Then **close that window and open a new one** (so `git` is on your PATH) and run:

```powershell
git config --global http.sslBackend schannel
```

The second command is the CNUSD network fix: without it, cloning fails with
`SSL certificate problem: self-signed certificate in certificate chain`.

If Windows says "running scripts is disabled on this system" when you reach Step 3, run this once
and try again:

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

## Step 2 — clone the repos

Every project clones into the standard working folder `C:\CNUSDCode` — a fixed, predictable,
no-spaces path. Don't clone into a OneDrive-synced folder or any path with spaces.

You need **three** repos, side by side in that folder:

| Repo | Why | Needed to |
|---|---|---|
| `EOCDispatcherPortal` (this project) | The code, and the scripts you run next | Everything |
| `project-template` | The shared scripts and commands that `/framework-sync` and `Update-ProjectTools.ps1` bring into this project | Update shared scripts; run `/framework-sync` |
| `.github` | The org-wide rules (`POLICY.md`), `ENVIRONMENT-SETUP.md` and the workflow guides Claude Code and `CLAUDE.md` point to | Read the rules; run `/framework-sync` |

You can build, test and open a PR with only the first, but `/framework-sync` and the rules that
`CLAUDE.md` links to expect the other two at exactly these paths, so clone all three now:

```powershell
New-Item -ItemType Directory -Path "C:\CNUSDCode" -Force
cd C:\CNUSDCode
git clone https://github.com/jasonhoCNUSD/EOCDispatcherPortal.git
git clone https://github.com/jasonhoCNUSD/project-template.git
git clone https://github.com/jasonhoCNUSD/.github.git
cd EOCDispatcherPortal
```

The first `git clone` is this project; if the address ever changes (the repo moves to another
account), the green **Code** button on its GitHub page shows the current one. The result should be
`C:\CNUSDCode\EOCDispatcherPortal`, `C:\CNUSDCode\project-template` and `C:\CNUSDCode\.github`. If you already
have the latter two, run `git pull` in each instead.

The first clone or push from this machine pops a browser window for you to sign in to GitHub and
click **Authorize Git Credential Manager** — expected, see `ENVIRONMENT-SETUP.md` (in the `.github`
repo, section 8) for exactly what that flow is. You must already have been added as a collaborator
(Step 0), or the clone is refused.

## Step 3 — scripted: set up your machine

From inside the project folder:

```powershell
.\_framework\scripts\bootstrap-machine.ps1
```

This installs Git (if still missing), the GitHub CLI (`gh`), the .NET SDK, VS Code, and the VS Code extensions this project
uses (Claude Code, C# Dev Kit, GitHub Pull Requests), signs you in to the GitHub CLI (a browser window opens once; if
you skip it, everything else still works and you can run `gh auth login` later), sets your Git identity, applies the CNUSD
network fix, makes sure `project-template` and `.github` are cloned next to this project, then, as its
last act, runs `_framework\scripts\setup-secrets.ps1`, which asks for this PC's own settings (such as which SQL
Server you develop against) and any secrets. That is the same script Step 5 names, so you normally
answer those questions here, once. Safe to re-run — it skips anything already installed.

**If this is a brand-new VS Code install**, close and reopen your terminal once, then re-run the
script so the `code` command (used to install extensions) is on your PATH. After that, open the
`C:\CNUSDCode\EOCDispatcherPortal` folder in VS Code (**File, Open Folder...**) and sign in to the
Claude Code extension when it asks.

## Step 4 — scripted: verify everything works

```powershell
.\_framework\scripts\verify-setup.ps1
```

This restores, builds, and runs all three test layers (unit → integration → E2E), then prints a
pass/fail summary. A clean run here is your proof that the machine is set up correctly and nothing
is broken, before you've touched a single credential.

```
========================================
 Validation summary
========================================
  [PASS]  Restore
  [PASS]  Build
  [PASS]  Unit tests
  [PASS]  Integration tests
  [PASS]  E2E tests
========================================
```

If anything shows `[FAIL]`, fix that before going further — don't proceed on a red run. (This script
also switches on the check that runs before every push, `git config core.hooksPath _framework/githooks`.)

## Step 5 — human + scripted: only if you need to run the live app

Steps 1–4 are enough to build a feature, write/run tests, and open a PR (the tests use fakes, so
they need no database). You only need this step if you want to `dotnet run` the app against real
external systems (e.g. to click through it yourself).

1. **Human:** open the IT Password Safe, find this project's entries.
2. **Scripted, only if Step 3 didn't already ask, or you skipped a question or need to change an answer:**
   ```powershell
   .\_framework\scripts\setup-secrets.ps1
   ```
   `bootstrap-machine.ps1` (Step 3) runs this same script as its last act, so most people have already
   answered. It asks for each secret the app needs, one at a time (`_framework\scripts\Test-AppSettings.ps1`
   prints the full list), and for any value that is yours alone, such as which SQL Server you develop
   against. Paste each secret from the IT Password Safe (hidden as you type); it's stored in your own
   `dotnet user-secrets`, never in a committed file. Press Enter on any prompt to skip it for now.
   It then checks that your Windows login can reach each database.
1. Run the app:
   ```powershell
   dotnet run --project EOCDispatcherPortal.Web
   ```

## If something goes wrong

Start with two questions: *am I in the project folder?* (`cd C:\CNUSDCode\EOCDispatcherPortal`) and *am I on the
right branch?* (`git branch --show-current`; ask your team which branch holds the work you need).

| What you see | What to do |
|---|---|
| `git is not recognized` | Close the window and open a new one (Git was just installed and the old window doesn't know). Still failing: redo Step 1. |
| `gh is not recognized`, or `gh` says you are not signed in | Close the window and open a new one (the GitHub CLI was just installed). Not installed: run `.\_framework\scripts\bootstrap-machine.ps1`. Not signed in: a person must run `gh auth login --hostname github.com --git-protocol https --web` in their own terminal (it shows a one-time code, opens github.com, and you approve it with your own GitHub account; Claude Code cannot do this part). Everything except opening pull requests from the terminal works without it. |
| `running scripts is disabled on this system` | `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`, then run the script again. |
| `SSL certificate problem: self-signed certificate in certificate chain` | `git config --global http.sslBackend schannel`, then retry (Step 1). |
| `Repository not found`, or `403` / `404` on a clone | You aren't a collaborator yet, or you're signed in to the wrong GitHub account. Ask the owner to add you (Step 0). To sign in as someone else, open Control Panel > Credential Manager > Windows Credentials, remove the `git:https://github.com` entry, then retry. |
| `dubious ownership in repository` | The folder was copied or made by another account. Re-download it (below), or run the `git config --global --add safe.directory ...` line Git prints. |
| `winget` not found | Install **App Installer** from the Microsoft Store, then run the script again. |
| `dotnet` or `code` not found right after an install | Close the terminal and open a new one. Then re-run `bootstrap-machine.ps1`. |
| `verify-setup.ps1` shows `[FAIL]` | Read the red lines above the summary. A failing **Restore** or **Build** is usually a missing .NET SDK (re-run `bootstrap-machine.ps1`) or a half-downloaded repo (re-download it, below). |

### Get the latest code

Everything in your folder matches GitHub exactly after this. **It discards any uncommitted change**, so
only use it if you have nothing to keep, or you've committed or stashed it first.

```powershell
cd C:\CNUSDCode\EOCDispatcherPortal
git fetch --all --prune
git switch <branch>                    # for example main
git reset --hard origin/<branch>       # make every tracked file match GitHub
git clean -fd                          # delete leftover untracked files
```

If you only want to bring in new work, with nothing to throw away, it's just `git pull`. To save your own
edits first: `git stash`, then `git pull`, then `git stash pop`.

Do the same in `C:\CNUSDCode\project-template` and `C:\CNUSDCode\.github` to refresh the shared scripts and rules.

### Start over: download the code again

If the folder is damaged, stuck, or you can't tell what state it's in, replace it with a fresh copy. Anything
you haven't pushed to GitHub is lost, so check first (`git status`, and `git log origin/<branch>..` lists commits
not pushed yet). Close VS Code first, so no file is locked.

```powershell
cd C:\CNUSDCode
Rename-Item EOCDispatcherPortal EOCDispatcherPortal-old        # keep the old folder until the new one works
git clone https://github.com/jasonhoCNUSD/EOCDispatcherPortal.git
cd EOCDispatcherPortal
git switch <branch>                    # if the work you need isn't on the default branch
.\_framework\scripts\bootstrap-machine.ps1
.\_framework\scripts\verify-setup.ps1
```

Your database settings and secrets live outside the folder (in your own `dotnet user-secrets`), so they
survive a re-clone; `bootstrap-machine.ps1` checks them and asks for anything missing. When the new
copy works, delete `EOCDispatcherPortal-old`. Never copy individual files from the old folder into the new one
to "fix" it: a half-copied folder is how branches and files end up mismatched.

## What to do next

Open the repo in VS Code, open the Claude Code panel, and describe the bug or feature you want.
Claude reads `CLAUDE.md` first — that's what lets it work correctly on a project it's never seen
before. See the `.github` repo's `POLICY.md` for how changes are expected to flow from there:
branching, tests in the same PR, `CLAUDE.md`/`_framework/docs/E2E-COVERAGE.md` updates, before something you and
Claude built together reaches production.
