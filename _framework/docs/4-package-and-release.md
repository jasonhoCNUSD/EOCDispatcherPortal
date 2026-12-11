# Step 4: Package for Staging or Production

Anything that goes to Staging or Production must be **in `main` first**, with its passing test report saved. The wizard walks
you through that, asks before each step that changes something shared, and records your "yes" on the pull request.

## Do this

```powershell
.\_framework\scripts\4-Package-Project.ps1
```

Pick what you are doing:

| Choice | Use it for | What it does |
|---|---|---|
| **1. Release candidate** | Trying the change on **Staging** | Checks the Staging settings (asks for missing host and account names), saves your change, tests it, opens a pull request and asks **"Merge into main?"**, cuts `release/<version>`, runs **all** tests, saves the report, tags `v<version>-rcN` |
| **2. Official release** | Going to **Production** | Only after a candidate passed and nothing changed since. Checks the Production settings, tags `v<version>`, publishes a GitHub Release with the report, opens the pull request back into `main` |
| **3. Build the package** | On the **Test / build server** | Builds the zip from a tag you pick |
| **4. Finish a release** | After Production is installed | Merges the release into `main` (asks first) and closes out: `CLEAN SLATE` |
| **5. Override** | A quick package of unmerged work | Builds from your branch as it is. Marked **UNOFFICIAL**, never for Production, and the project **cannot be closed out** until the change is in `main` |

**Success:** a candidate says `Candidate v1.2.0-rc1 is tagged and its passing test report is saved.` A built package prints the
path of its zip.

### The usual order

1. Choose **1** (release candidate). Build the zip on the build server (the wizard asks, or choose 3 there).
2. Install on Staging, try it (see below). Problem? Fix it with Claude Code and choose **1** again for the next candidate.
3. Choose **2** (official release). Build the Production zip.
4. Install on Production. Then choose **4** to merge into `main` and close out.

## Your "yes"

Two steps put work into `main`: merging your change (choice 1) and merging the release (choice 4). The wizard shows what will
happen and asks. Your answer is written on the pull request with your Windows and GitHub names and the time. Say no and
nothing is merged. You can come back later; it picks up where it stopped.

## Settings for Staging and Production

You do not set these up in advance. The wizard checks them when you package:

- **Names** (host name, service accounts) in `_framework\deploy\app-manifest.json`. It asks for each missing one. Press Enter to
  skip a value you do not know; it then tells you who to ask. Claude Code's `/prepare-environment Staging` can also gather them.
- **Settings files.** `appsettings.Staging.json` / `appsettings.Production.json` must be complete. If not, it stops and says what is
  missing. See [CONFIGURATION.md](CONFIGURATION.md).
- **Passwords are never typed here.** They come from the IT Password Safe when the package is installed.

## Installing on Staging or Production

The package is **self-contained**. The server needs only Windows Server, IIS and an Administrator account: no Git, GitHub, .NET SDK
or internet, and nothing is compiled there. The same zip goes to every environment, and Staging is installed by someone other than
whoever built it.

1. Copy the zip to the server and unzip it.
2. As Administrator, double-click **`Run-Check.bat`**. It changes nothing and lists anything missing and who to ask. Repeat until nothing is red.
3. Double-click **`Run-Install.bat`**. It asks before each change. Success reads `Result: installed and responding`.
4. Wrong? `Install-Release.ps1 -Environment Staging -Rollback` puts the previous version back (the database is **not** rolled back).

The full instructions are inside the zip: `INSTALL-RUNBOOK.md` (also in `_framework\deploy\`).

## If something goes wrong

| You see | Do this |
|---|---|
| `main has changes that clash with yours` | Ask Claude Code: "Merge origin/main into this branch and resolve the conflicts", then run the wizard again |
| The merge check refuses | It names the reason (tests not on this exact commit, main moved on, a review is waiting). Fix it and run the wizard again |
| `this GitHub repository does not allow merge commits` | The owner turns on *Allow merge commits* (Settings, General, Pull Requests). Release pull requests must use **Create a merge commit** |
| The package was not built | Read the red lines. Packages are built on the Test / build server prepared by `server\Initialize-IisBuildServer.ps1` |

**Previous:** [Step 3](3-test-and-validate.md). **Next:** [Step 5: hand off](5-hand-off.md).
