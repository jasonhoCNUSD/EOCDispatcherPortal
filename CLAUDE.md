<!--
Filled in automatically by New-DotNetProjectScaffold.ps1 for every EOCDispatcherPortal placeholder.
Review and fill in every remaining [bracketed] placeholder by hand — don't leave any as literal
text. This is the Claude-facing counterpart to the full policy in the `.github` repo's
`POLICY.md` (read that file for the reasoning behind each rule below; this snippet only states
the rules plus this project's specific facts).
-->

# EOCDispatcherPortal

A standalone Razor Pages web app for the CNUSD Emergency Operations Center (EOC). Radio dispatchers (five seats, Dispatcher 1-5, each normally covering Zone 1-5) take status reports from about 58 schools and sites over the radio and type them into a form. Reports are append-only and are grouped into incidents (a new incident starts when an admin closes the last one, or after more than 2 days with no reports). A live dashboard shows one row per site with its latest report (earlier reports one click away), an automatic status (No Action, Delayed, Urgent, Immediate) set by rules in `appsettings.json`, and editable triage fields (Assigned To, Assigned Individual, Notes). It has tabs (All, Watchlist, Unassigned, and one per team in `Eoc:Teams`, each with a count and a red number for Urgent/Immediate sites; the Watchlist is the sites a person marked with the eye icon on a row, kept per browser in the `eoc_watch` cookie that `dashboard.js` writes and `DashboardModel.Watched` reads, never stored on the server), a Compact view (one line per site: status, name, zone, assignment, warning flags, time; click to drill down) and a Detailed view, status filters and sorting, a Full screen mode for projectors (hides the header and footer; also the F key), and two pop-out windows: Not heard from and Heard from. The tab, filters and view are kept in the address and remembered per browser, and the dashboard changes in place (no page reload). There is no sign-in. It runs on a local IIS server (for example `http://do-eoc`) that must keep working with the internet down, so every script and style is served from the app itself (no CDN).

**How the code is laid out** (`EOCDispatcherPortal.Web`): `Data/` (EF Core entities, `EocDbContext`, the seeded school list, migrations), `Services/` (`DashboardService` loads what the dashboard and its pop-outs show, `IncidentPolicy` for the incident rules, `IncidentService`, `EntryService` for saving a report, `StatusEvaluator` for the status rules, `DispatcherSession` for the cookie), `Hubs/DashboardHub` (SignalR), `Pages/` (`Index` = the dispatcher form, `Dispatch/Setup` = name, seat and zones, `Dashboard` with `Dashboard/NotHeard` and `Dashboard/Heard` pop-out pages, `Admin/` = name prompt, schools & sites, incidents, audit trail, and `Admin/IncidentReport`, a printable record of one incident: reports oldest first, grouped by zone then school name, printed to PDF through the browser's Print dialog so no PDF library is needed), `wwwroot/js` (`form.js` branching, `checklist.js` the dispatcher's private checklist (ticks, a note per school, general notes) kept only in that browser's localStorage, never sent to the server, shared with the `/Checklist` pop-out window through the browser's storage event, `dashboard.js` tabs/views/full screen/live updates, `popout.js` live updates for the two pop-out windows) and `wwwroot/lib/signalr` (the SignalR browser client, copied in so it works offline).

**Settings in `appsettings.json` (section `Eoc`).** `DatabasePath` is the SQLite file, different per environment (kept under `Eoc`, not `ConnectionStrings`, because the shared settings checker applies SQL Server rules to `ConnectionStrings`). The rest are the same in every environment, so they live in the base file: `Zones` (add a number to add a zone; dispatcher N defaults to zone N), `NewIncidentAfterDays`, `Teams` (the Assigned To list), `Statuses` (least to most severe) and `StatusRules`. A status rule is a status plus conditions that must all be true; when several rules match, the most severe status wins (so major injuries = Immediate beats any Urgent). `Delayed` has no rule yet: the owner will supply it. The schools and which zone each is in are data (the `Sites` table), seeded by the first migration and edited on the admin Schools & sites page (sites are hidden, never deleted, because reports refer to them). An incident is named with the date first (`IncidentPolicy.DefaultName`, e.g. `2026-12-08 Incident`) so names sort in date order (renaming enforces this through `IncidentPolicy.IsValidName`: a real `yyyy-MM-dd` date first, anything after it), and the dashboard shows that name as its title; `dashboard.js` clears the saved status filters when it sees a different incident id than last time (the tab, sort and view carry over). An incident stays open until an admin closes it or nothing is reported for `NewIncidentAfterDays`; reopening sets `ReopenedUtc`, which counts as activity, and only the newest incident can be reopened.

**Navigation is deliberately one-way.** There is no top navigation bar. The form (`/`) is the easy page: its header has a menu icon that opens a link to the dashboard (`/Dashboard`, a stable URL for desktop shortcuts). The dashboard shows no menu and no link back to the form, so getting there takes typing the address (the per-row Update button, which opens the form pre-filled, is the one exception). The admin pages live at `/Admin` and no page or menu links to them (a test checks this); people have to know the address.

**Reports are append-only.** `EocDbContext` refuses to save a change to or deletion of a `StatusEntry`. Anything editable (assignment, notes) lives in `SiteTriage`, one row per site per incident.

## AI Development Standards

This project follows CNUSD's AI-Assisted Development Standards
(`POLICY.md` in the `.github` repo — https://github.com/jasonhoCNUSD/.github). Full reasoning
lives there — this section states the project-specific facts and the rules that apply to every
change here.

**Approved stack for this project:** ASP.NET Core Razor Pages UI (.NET 10), SignalR for live dashboard updates (browser client copied into `wwwroot/lib`), SQLite via EF Core (see the exception below), no sign-in, Serilog, PowerShell for deploy scripts.

**Approved Exceptions** (deviations from the standard stack — add a dated entry whenever one is
needed, don't deviate silently):
- 2026-12-08 (owner: Jason Ho): **SQLite instead of SQL Server.** The EOC server is a small local IIS box that must work offline and holds little data (about 100 incidents a year), so a single database file is simpler than running SQL Server. Consequences: (1) the app creates its data folder and **applies its own EF migrations on startup**, because the shared installer only knows how to run migrations against SQL Server; (2) `_framework/deploy/app-manifest.json` has no `databases` entry, and a `manualSteps` entry asks the installer to give the app's account write access to the data folder; (3) the database file is never copied between environments.
- 2026-12-08 (owner: Jason Ho): **No sign-in.** Anyone on the EOC network can open the form and dashboard; dispatchers type their name. This is deliberate (nothing may slow a dispatcher down in an emergency). Reports cannot be edited or deleted, which is what keeps this safe. The admin pages have no password either: `AdminGateFilter` makes anyone who arrives type their name first (kept in a 12-hour cookie), and every admin change is written to the append-only `AuditEntry` table with that name. This is a guard against jumping into the wrong area by accident, not security, and the owner accepts that.

**Branching:** `main` is always releasable, no direct pushes. `feature/*`/`fix/*` branch off
`main` via PR. `release/<version>` branches cut from `main` to stabilize a release; RC tags
(`vX.Y.Z-rcN`) on that branch get deployed to Staging for validation; the final `vX.Y.Z` tag is
what ships to Production. `hotfix/*` branches from a production tag for urgent fixes. Commit
messages use Conventional Commits (`feat:`, `fix:`, `chore:`, `docs:`, `test:`, `refactor:`).

**Start every piece of work on its own branch, automatically.** The person is not expected to know git. When
asked for a change and the repo is on `main`, don't ask about branching: pick 2-5 plain words from the request and
run `_framework\scripts\New-FeatureBranch.ps1 -Description "<words>"` (`-Type fix` for a bug, `chore`/`docs` for upkeep).
It pulls `main`, works out the next version from the latest release tag, and creates e.g.
`feature/1.26-new-outage-status` (a feature aims for the next minor version, a fix for the next patch). That
version is only a target: the real one is fixed when a release is tagged. For a `feature` or `fix` the script also runs the
baseline test report itself (give the command a 10 minute timeout); if it ends `BASELINE: NOT GREEN`, stop and tell
the person before changing anything. When the baseline is green, explain it to the person in plain English before
you start: the banner, the headline numbers, and whether every feature reads UNCHANGED (same as the last
release), and what you will check again afterwards. If the output has a `REPORT-TOUR:` line, offer them the guided
walk through the report (`/test-report-tour`) and wait for their answer. When the change is done, run `pwsh _framework/scripts/New-TestReport.ps1` again and tell
the person, in plain English, which features read CHANGED and which NEW checks appeared, and confirm every other
feature reads UNCHANGED (README section 3). **Never skip the baseline:** if you are already on a work branch (so the
script did not run it) and have not run the report in this session, run it before the first edit and treat it the same
way. The report exists to prove two things before anything reaches production: nothing that already worked has broken,
and nothing unintended has slipped in. So when you read the after-report back, say what is unchanged, what is new, and
flag anything that changed which the person did not ask for. The full explanation for people is
`_framework/docs/TEST-REPORT-GUIDE.md`. A hook (`.claude/hooks/require-work-branch.ps1`) blocks
edits while on `main` and `_framework/githooks/pre-commit` blocks commits there, so if you are blocked, this is the fix.

**Pull requests use the GitHub CLI.** Setup installs `gh` and signs the person in. When the person asks you to open a
pull request, push the branch and run `gh pr create` with a Conventional Commits title and a description saying what
changed, how it was tested and what was not tested. Merging is different, see the next paragraph. If `gh` is missing or not
signed in, tell the person to run `gh auth login` (or `_framework\scripts\bootstrap-machine.ps1`), and give them the
branch's GitHub compare link meanwhile.

**Merging a pull request needs a person's yes, and goes through one script.** Never run `gh pr merge` yourself (the settings
refuse it). When a pull request is ready, tell the person in plain English what it changes, what was tested and what was
not, and ask: "Shall I merge pull request N?" Only after a clear yes, run
`powershell -NoProfile -ExecutionPolicy Bypass -File _framework\scripts\Merge-PullRequest.ps1 -Number N -Approval "<their words, quoted>"`
(use exactly this form: the project settings allow it without a permission prompt). **Opening a pull request and merging
it are always separate steps:** open the pull request, then stop and ask. Never create a pull request and merge it in the same
command, never chain the merge with a commit, push or any other step, and never put anything in front of it. The person's yes
must be about that pull request, in their own words. **Run the test report after your final commit, on a clean tree** (a
report run before committing describes uncommitted files, not the commit that will be merged). The script checks the pull
request is open, not a draft, conflict-free, has no failing GitHub checks, **already contains the latest main** (otherwise
merge main into the branch, re-run the report, push), and that **the newest test report on this PC ran every check, all
passing, on exactly the pull request's latest commit with nothing uncommitted** (otherwise run the report again); for a
release it also has its published release with the passing test report; it then writes a comment on the pull request naming the signed-in Windows user, the GitHub
account, the time and the person's words, and merges with a merge commit. Never invent or paraphrase an approval, and
never treat "go ahead" about something else as approval to merge. If the script says NOT MERGED, tell the person why and
what to do; do not look for another way to merge. If Claude Code itself is refused permission to run the script, do not
try other commands: give the person this one line to run in their own terminal, where it shows the same checks and asks for
their yes (and records it the same way): `_framework\scripts\Merge-PullRequest.ps1 -Number N`.

**Releasing uses `_framework\scripts\New-Release.ps1`, in three steps** (`-Version X.Y.Z -Step Prepare`, then `Ship`,
then `Close`; explained in `README.md` section 4). When the person asks to release, run the next step they are on, read
its output to them in plain English, and stop where it stops. `Prepare` cuts `release/X.Y.Z`, rolls the
`E2E-COVERAGE.md` notes, runs all tests and tags `vX.Y.Z-rcN` with the archived report. `Ship` tags `vX.Y.Z`, publishes
the GitHub Release with the passing report attached and opens the pull request back into `main`. `Close` (after that
pull request is merged with a merge commit, by a person) deletes the branch and confirms nothing is left outside
`main`. This framework assumes one person works on the project at a time, on one PC, with one change in progress. If a script warns about unfinished branches on GitHub or unpushed commits on `main`, stop and tell the person in plain English; do not push around it, and never force-push or reset `main`. Never tag by hand, never skip a failing check, never merge the release pull request except through `Merge-PullRequest.ps1` after the person says yes, and never edit the
release branch except to fix what a release candidate found.

**New machine / new person setup is scripted** — see `_framework/docs/1-setup-computer.md` and `2-start-project.md` (five wizards, one per step: `1-Setup-Computer.ps1` and `2-Start-Project.ps1` in `C:\CNUSDCode\project-template`, then `3-Test-Project.ps1`, `4-Package-Project.ps1` and `5-Finish-Project.ps1` in `_framework/scripts/`), and
`_framework/scripts/` (`Setup.ps1`, `bootstrap-machine.ps1`, `setup-secrets.ps1`, `verify-setup.ps1`, `Test-AppSettings.ps1`, `New-TestReport.ps1`).

**Where files live.** Only the project itself and what tools require sit at the repo root: `CLAUDE.md`, `README.md`,
`.claude/`, `.config/`, `global.json`, the `.slnx`, `.gitignore`, `.gitattributes` and the `EOCDispatcherPortal.*` project folders.
Everything else that supports the project lives in one folder, `_framework/`: `docs/` (the guides, `_framework/docs/TEST-ENVIRONMENT.md`,
`_framework/docs/E2E-COVERAGE.md`), `_framework/scripts/`, `_framework/githooks/`, `_framework/deploy/`, `_framework/test-reports/`, `_framework/test-report.config.json` and `_framework/FRAMEWORK-VERSION`.
New supporting files go there, not at the root.

**Bootstrap:**
```
Build:              dotnet build EOCDispatcherPortal.slnx
Run locally:         dotnet run --project EOCDispatcherPortal.Web
Unit tests:          dotnet test EOCDispatcherPortal.UnitTests
Integration tests:   dotnet test EOCDispatcherPortal.IntegrationTests
E2E tests:           dotnet test EOCDispatcherPortal.E2E
All three + summary: _framework\scripts\verify-setup.ps1
Combined HTML report: pwsh _framework/scripts/New-TestReport.ps1   (add -Release <tag> -Archive for releases)
New PC, one step:    _framework\scripts\Setup.ps1               (tools, settings, database, build, tests, then runs the site)
New PC, by parts:    _framework\scripts\bootstrap-machine.ps1   (tools, then this PC's own values and secrets)
This PC's values:    _framework\scripts\setup-secrets.ps1       (re-asks __ASK_/__SECRET_ values; Enter keeps each)
Config check:        _framework\scripts\Test-AppSettings.ps1    (also runs before every push)
Dev database (EF):   dotnet tool restore; dotnet ef database update --project <DbContext project> --startup-project EOCDispatcherPortal.Web
Release package:     _framework\deploy\New-ReleasePackage.ps1   (on the Test server; _framework\deploy\APP-MANIFEST.md)
                     or double-click _framework\deploy\Run-Package.bat (optional shortcut for the same script)
```

**Tests follow code, same turn.** Any function/handler/behavior added, changed, or removed gets
its test(s) added/updated in the same change — across whichever of unit/integration/E2E layers
apply. Don't defer this to a follow-up.

**`CLAUDE.md` changes in the same PR as whatever it describes.** If this file would be wrong or
incomplete after your change, update it as part of the same change — not as a separate task, and
never leave it for "later."

**E2E coverage narrative.** This project keeps `_framework/docs/E2E-COVERAGE.md` at the repo root — a plain-English,
append-only log of what user-visible behavior the E2E suite proves, grouped by release, with an
`## Unreleased` section at the top. Any change that adds/modifies/removes an E2E-tested behavior
adds one plain-English line to `Unreleased` describing what changed (not test implementation
detail) — this is what lets a non-developer see "here's what was tested before, here's what's
different now" without reading test code.

**Planning gate: `_framework/docs/TEST-ENVIRONMENT.md` (hard requirement, `POLICY.md` §12).** At the start of
planning ANY change — new project or existing — read `_framework/docs/TEST-ENVIRONMENT.md`. If it is missing, still
`STATUS: DRAFT`, or does not cover a system or action the change touches, STOP: interview the owner
(per system: what it reads, what it changes, whether a non-production equivalent exists, what contains
the blast radius, how that was proved), write the answers into the file, get the owner's confirmation,
and only then plan. Never propose testing that uses a production credential on a developer machine or
in CI, and never ask for a secret value in chat. Record new risks under "Open risks" and in the PR.
Development and Test settings point only at the non-production equivalents recorded there: never
configure Test to change production data or access groups unless `_framework/docs/TEST-ENVIRONMENT.md` records it as
an owner-confirmed exception.

**Test report + plain-English test names.** Every `[Fact]`/`[Theory]` gets a `DisplayName` of the
form `"<Feature>: <user-recognisable behaviour>"` (no method names/jargon) - it is what a
non-developer reads in the report. Don't rename/move an existing test casually: its class+method is
the identity the report's diff matches on. Before changing anything, run `pwsh _framework/scripts/New-TestReport.ps1`
to confirm a green baseline; after, run it again - your feature should read CHANGED with NEW checks
and every other feature UNCHANGED. Browser (E2E) tests call `await Shots.CaptureAsync(page, this, "<plain-English
caption>")` at the moments a reader would want to see, just BEFORE the assertion for that moment; the report embeds
those screenshots under the check. For release candidates/releases run
`pwsh _framework/scripts/New-TestReport.ps1 -Release <tag> -Archive` from a clean tree and commit
`_framework/test-reports/history/` (see `POLICY.md` section 5 in the `.github` repo).

## Configuration, databases and deployment

**Configuration follows `_framework/docs/CONFIGURATION.md`** — read it before adding or changing any setting. Every
setting is one of three kinds:

- **Same everywhere:** its real value, in `appsettings.json`.
- **Different per environment, not secret:** `"__ENV__"` in `appsettings.json`, with the real value in
  each of `appsettings.Development.json`, `appsettings.Staging.json` and
  `appsettings.Production.json`.
- **Secret:** `"__SECRET_<NAME>__"` in `appsettings.json` (or, for a secret that exists in only some
  environments, in that environment's file), never a real value, named after what it
  belongs to: `__SECRET_<ACCOUNT>_PASSWORD__` for an account's password, `__SECRET_<SYSTEM>_<WHAT>__`
  otherwise. Same name = asked once.

A value that differs per developer (such as their SQL Server) is `__ASK_<NAME>__`, in
`appsettings.Development.json` only. New connections to outside systems copy the standard shapes in
`_framework/docs/CONFIGURATION.md` (SQL, a Windows resource, a third-party API, Entra ID); don't invent new ones.

**Every time you add or change a setting:** decide its kind, update every appsettings file it belongs
in within the same change, then run `_framework\scripts\Test-AppSettings.ps1` and fix every ERROR. **Never guess
a server name, OU path, account, or URL:** leave an unknown Test or Production value as `"__ENV__"`
in that environment's file and tell the user exactly which values they need to supply.

**Secrets inventory.** The secrets this app needs are its `__SECRET_` placeholders;
`_framework\scripts\Test-AppSettings.ps1` lists them with the settings that use each. Keep this table in step
with that list — **never values**. The IT Password Safe is the source of truth for every
environment's real values: developers enter them with `_framework\scripts\setup-secrets.ps1` (stored in
`dotnet user-secrets`), and servers get them when `Install-Release.ps1` asks (stored on that server's
IIS App Pool). Prefer designs that need no secret at all: SQL with Windows authentication, and the
app's own service account instead of a stored password wherever the resource allows it.

| Secret (placeholder name) | Purpose | Rotation owner |
|---|---|---|
| [e.g. AZUREAD_CLIENT_SECRET] | [OIDC sign-in] | [who] |

**Deployment facts live in `_framework/deploy/app-manifest.json`** (field reference: `_framework/deploy/APP-MANIFEST.md`):
the apps, the account each runs as per environment, and the databases each account may use. Update
it in the same change as code that adds a connection string the app's account needs access to (a
`databases` entry named exactly like the connection string, with its roles), adds EF migrations to a
database, or adds a deployable project. The scripts in `_framework/deploy/` and `_framework/scripts/` are shared copies
from `project-template`: **never write project-specific setup or deploy scripts, and never edit the
shared ones here** — if one needs a fix, tell the user it belongs in `project-template`.

**What must exist in Test and Production besides code.** If a feature needs anything that isn't code,
settings or table structure, STOP before building and ask the owner. That means lookup rows the app needs
to work (for example the values of a new Severity table), or something created in another system (an AD
group, a mailbox, a permission). Ask one item at a time, in plain English: *"The app needs <the thing> to
work. Do you want me to create it automatically when the app is installed, or will you create it yourself on
Production?"* Also ask whether the values will change later and who changes them (if staff will, build a small
admin page and script only the starting values), and whether they're the same in every environment (if not,
they're settings or a manual step, not data).
- **Scripted (recommend it; use it if the owner doesn't know):** put the rows in an EF migration that inserts
  only what is missing, with fixed explicit keys. Never edit a migration that has been released, and never
  overwrite rows people changed. Reference values only; never copy Production data. Nothing more is then needed
  on Production, and the release package carries it.
- **Manual:** add an entry to `manualSteps` in `_framework/deploy/app-manifest.json` (`id`, plain-English `text` saying
  exactly what to create and where, `environments`, `addedIn`). The installer shows it and won't finish until a
  person confirms it. Also say it in the release summary and the `_framework/docs/E2E-COVERAGE.md` line.
- **Either way,** list it in your final answer under the values the owner must fill in or do.

**HTTPS ends at the load balancer** (`POLICY.md` §8). This app, on every machine (dev PC, Test, Staging, Production), serves
plain HTTP only. Never add HTTPS redirection, HSTS, Kestrel or IIS certificates, or an https launch profile. Build
absolute URLs and cookies from the request, which honours `X-Forwarded-Proto` (the installer sets
`ASPNETCORE_FORWARDEDHEADERS_ENABLED`). If a feature needs the original https address, take it from the request,
never from a hard-coded `https://` setting.

**Databases** — SQL Server with Windows authentication only (no user name or password in any
connection string; the app connects as the account it runs as). Every database is one of two kinds:

- **Owned by this app:** created and changed only through EF Core migrations (`"migrations": true`,
  `efContext`, `startupApp` in the manifest). Adding EF for the first time, in one change: add
  `Microsoft.EntityFrameworkCore.SqlServer` and `Microsoft.EntityFrameworkCore.Design` (same
  version), run `dotnet tool install dotnet-ef --version <same major.minor>.*`, add the manifest
  entry, and put the database rows back into `_framework/docs/TROUBLESHOOTING.md`: copy each `{{#database}}` ...
  `{{/database}}` block from `C:\CNUSDCode\project-template\templates\TROUBLESHOOTING.md` into the same
  place (without the marker lines). A project without a database leaves those blocks out, so nobody
  is told to run `Update-Database.ps1` for a database that doesn't exist. Stored procedures and views go in migrations too (`migrationBuilder.Sql(...)`).
- **Owned by another system** (SIS, a vendor product, shared reporting): `"migrations": false`. This
  app never creates or changes it; each environment's connection string points at an existing copy.

Developer connection strings use `Server=__ASK_SQLSERVER__`, so each developer answers once. Use
migrations, never `EnsureCreated()`, and never apply them from application code in Test or
Production — the person deploying applies them with the release package. **Every migration must work
with the previous release's code**, because rolling back the app does not roll back the database: add
first (nullable columns, new tables), and remove, rename or narrow only in a later release once no
code needs the old shape. Development and Test data is synthetic — never copy Production data.

**Test every migration the way the installer will run it, not only with `dotnet ef database update`.**
The package carries a generated script (`dotnet ef migrations script --idempotent`) that the installer
runs with `sqlcmd`-style batches, and SQL Server compiles a whole batch before running any of it. A
migration that passes `database update` can still fail there. So:
- Raw SQL (`migrationBuilder.Sql`) that names a column or table created earlier **in the same migration**
  must be wrapped in `EXEC(N'...')`; otherwise the script stops with `Invalid column name`.
- `NEWSEQUENTIALID()` is only allowed in a `DEFAULT`: add it as its own
  `EXEC(N'ALTER TABLE ... ADD CONSTRAINT ... DEFAULT (NEWSEQUENTIALID()) FOR ...')`, never in an `UPDATE`.
- Changing an existing column's type or primary key (for example int to GUID) is not an `AlterColumn`: SQL
  Server cannot do it in place, and EF's generated migration fails or loses rows. Add a new column, fill
  it for every existing row, drop the old one, rename, re-add the key. Following the rule above, do the
  add in one release and the swap in a later one.
- Before calling a migration done, prove it on a scratch database that is not shared or Production (the
  developer's own SQL Server or `(localdb)\MSSQLLocalDB`): migrate to the previous migration, insert sample
  rows, run the idempotent script with `sqlcmd -b -i` (it must succeed and keep the rows), run it a second
  time (it must change nothing), roll back with `dotnet ef database update <previous migration>`, then drop
  the scratch database. Use the Release configuration if a running copy of the app locks the Debug build.
  `_framework\deploy\New-ReleasePackage.ps1` repeats the script check automatically (twice, on a scratch LocalDB
  database) and stops the build if it fails; it cannot check data-keeping, so the sample-row proof stays yours.
- If the owner explicitly asks for a change that breaks the previous-release rule (for example the type
  change above in a single release), say plainly what will break on rollback, do it only on their
  instruction, and record a dated entry under Approved Exceptions.

**Service accounts and least privilege.** Each app runs in IIS as one service account (`identities`
in the manifest; a gMSA where possible). Prefer resources the app can reach as that account — no
stored password at all. Its database access is only the roles in its manifest `access` entry
(normally `db_datareader`, `db_datawriter`, `EXECUTE`); never add `db_owner` or `db_ddladmin` to fix a
runtime error — the fix is almost always a migration or a missing grant.

**Preparing an environment.** The values an environment needs (host name, port, the account each app runs
as, the SQL Server for each database, how database changes are applied, who installs) are decided with the
owner, never guessed. Before the first package for Staging or Production, and whenever the owner asks to get
ready for an environment, run `/prepare-environment Staging` (or `Production`): it asks one question at a time,
records the answers in `_framework\deploy\app-manifest.json` and `appsettings.<Environment>.json`, and lists who to ask
for the rest. Never copy another environment's values, and never ask for a secret value.

**Who runs what.** Code is written and built on developer PCs and the Test server. Staging and
Production never have build tools: they only ever receive the release package, installed by someone
who doesn't need to know the app. Anything the app needs to run (dependencies, App Pool and
identity, permissions, databases, secrets to ask for) must be captured in the repo, as appsettings,
manifest entries, or migrations, so it travels in the package. Never document a manual server step
instead. Scripts that prompt for input (`setup-secrets.ps1`, the scaffold, `Install-Release.ps1`)
are run by the person, in their own terminal. Prepare them, give the exact command, and read the
output or logs they send back.

**Building and deploying a release** (`POLICY.md` §8): on the Test server, `_framework\deploy\New-ReleasePackage.ps1`
checks the configuration, runs the unit and integration tests, and builds
`C:\CNUSDCode\Releases\EOCDispatcherPortal\EOCDispatcherPortal-<version>.zip`. Install it on Test with
`Install-Release.ps1 -Environment Test` from the unzipped package and run the E2E tests; then copy
the **same** zip to Staging (someone other than the developer rehearses the production install there),
then to Production, and run `Install-Release.ps1 -Environment Staging` / `-Environment Production`,
which ask only for the account the app runs as and each secret. Before the first install on any server, the person
installing runs the same command with `-CheckOnly`: it changes nothing and lists every prerequisite the package cannot
carry (accounts, SQL access, port, disk, load balancer) with who to ask. Roll back with `-Rollback` (the database stays as it
is). The package also holds two optional shortcut files, `Run-Check.bat` and `Run-Install.bat`: **right-click, "Run as
administrator"** (they stop with a message otherwise), then press 1, 2 or 3 for Test, Staging or Production. They run the
same commands; `Run-Package.bat` in `_framework\deploy\` runs the packager and needs no Administrator rights. Rollback stays a
PowerShell command. Each app's `/health` endpoint must stay anonymous and cheap — the installer's check requests it.

**Framework version bumps are their own change**, done even with zero feature work driving them:
bump the version, update the "Tech stack" line above, run the full three-layer suite (required for
this class of change), ship as its own tagged release with an `_framework/docs/E2E-COVERAGE.md` note like
"Upgraded to .NET X — no functional change."

**Definition of done for any PR here** (see the `.github` repo's `POLICY.md` §10 for the full
list): tests updated, `CLAUDE.md` updated if it changed, `_framework/docs/E2E-COVERAGE.md` updated if E2E-visible
behavior changed, `_framework\scripts\Test-AppSettings.ps1` passes, `_framework/deploy/app-manifest.json` updated for any
new database, migration, app, or permission, any new migration safe for the previous release, no
secret values committed, any stack exception recorded.
