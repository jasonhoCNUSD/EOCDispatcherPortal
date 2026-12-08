# Installing a release on Staging or Production

For the person who installs the release. You do **not** need to know how the app was built: everything the
app needs travels inside this package. This page tells you what to have ready, what to type, and what
"it worked" looks like. (The same steps apply to Test; Staging is the dress rehearsal for Production, so do
it exactly as you would on Production.)

## 1. What you need before you start

| You need | Who gives it to you |
|---|---|
| The release zip (`<App>-<version>.zip`) | The developer |
| An account that is a local **Administrator** on this server | The server team |
| The server joined to the district domain | The server team |
| The names in `app-manifest.json` filled in for this environment: the host name and the account each app runs as | The developer asks the network team (host name) and the AD admins (accounts) |
| The password of each **normal** (non-gMSA) service account, from the password safe | Whoever manages the password safe |
| Any secret values the app needs (the check lists their names), from the password safe | Whoever manages the password safe |
| A Windows login on the SQL Server that can create the database and grant access, or a DBA ready to do it | The DBA |
| The load balancer entry pointing at this server | The network team |

You do not have to collect all of this yourself: step 4 lists what is missing and who to ask.

**What this server does not need:** no Git, no GitHub access, no .NET SDK, no Visual Studio or VS Code, no
Claude Code, no winget and no internet access. Nothing is compiled or downloaded here; the app, the
Hosting Bundle installer and the database changes are all inside the zip. If you find yourself installing
a developer tool on this server, stop and tell the developer: something is missing from the package.

## 2. Copy and unzip

1. Copy the zip to this server, for example into `C:\CNUSDCode\Releases\<App>\`.
2. Right-click the zip, choose **Extract All**, and open the folder that appears. It contains
   `Install-Release.ps1`.
3. If the zip came by email or browser download, Windows may block its files. Easiest: before extracting,
   right-click the zip, choose **Properties**, tick **Unblock** and press OK. Or open PowerShell in the
   unzipped folder and run `Unblock-File .\Install-Release.ps1`.

Do not edit anything in this folder. The installer checks every file against a checksum and stops if
anything was changed.

## 3. Choose how to run it: shortcut files, or PowerShell

The unzipped folder has two optional shortcut files, so you do not have to type commands:

| File | What it does |
|---|---|
| `Run-Check.bat` | Step 4 below: the check that changes nothing |
| `Run-Install.bat` | Step 5 below: the real install |

**Right-click the file and choose "Run as administrator"** (a double-click is not enough: the installer
needs Administrator rights, and the file stops with a message if it does not have them). A black window opens
and asks which server this is: press **1** for Test, **2** for Staging or **3** for Production. The window
stays open at the end so you can read the result. Everything below applies the same whichever way you start it.

Or use PowerShell: click Start, type **Windows PowerShell**, right-click it, choose **Run as administrator**, then:

```powershell
cd "<the unzipped folder>"
```

## 4. Check first (changes nothing)

Right-click `Run-Check.bat` and choose **Run as administrator**, or in the PowerShell window:

```powershell
.\Install-Release.ps1 -Environment Staging -CheckOnly
```

(Use `-Environment Production` on Production.) This looks at the package and this server and prints a
report. Each line starts with:

- **OK**: fine.
- **WARNING**: not blocking, but a person must do or confirm something. The line says who to ask.
- **FAIL**: the install would stop. The line says who to ask.

The end of the report groups everything by who to ask. Send each person their lines, and run the check
again when they say it's done. **Continue only when there is no FAIL.** Warnings are fine if you understand
them or have the answer from the person named.

If the host name or the accounts were never filled in, the script lists them and offers three choices: open a
small file, `environment-values.<Environment>.json` (next to the installer), in Notepad to fill them in; check again;
or exit. Put the host name in as the network team gave it, and each account as the **name only, without
`CNUSD\`**. Save, close Notepad, press Enter, and it checks again. Never edit anything else in the package. The
file stays where it is, so the install that follows picks the values up. Nothing is changed on the server while
you do this.

The report also lists what it cannot check from this server (the load balancer, DNS, the firewall in front
of the server, and sign-in through the load balancer). The network team confirms those.

## 5. Install

Right-click `Run-Install.bat` and choose **Run as administrator**, or in the PowerShell window:

```powershell
.\Install-Release.ps1 -Environment Staging
```

The installer goes step by step and asks before every change. What it asks:

| It asks | What to do |
|---|---|
| "Install ... to STAGING on <this server>?" | Check the app name, version and server in the line above it. Press Enter for yes. |
| Install IIS / the Hosting Bundle | Yes. These come from Windows and from the package; nothing is downloaded. If it says a **restart is needed**, restart and run the same command again. Finished steps are skipped. |
| "Port for site ..." (only if the planned port is already taken) | It first lists the ports in use and what holds them, and suggests a free one. Press Enter to accept the suggestion, or type another. Then tell the network team the port: the load balancer and firewall rule must point at it. To skip the question next time, run with `-Port <number>`. |
| "Password for <account>" | Type it from the password safe. Nothing is shown as you type. The domain verifies it; you get three tries. |
| Restrict the install folder to Administrators | Yes. |
| Database questions | If you have rights, say yes to apply the changes. If a DBA does this, answer no, give them the file the installer names, and say yes to "Has a DBA already run it?" only once they have. |
| "Value for <NAME>" (a secret) | Type it from the password safe. |
| "Is this done now?" (a manual step) | Do the step it shows, then say yes. |
| "Roll back?" (only if the final check fails) | Yes, unless the developer asked you to leave it for investigation. |

Production asks extra confirmation questions; read them and answer deliberately.

## 6. What success looks like

The last lines are:

```
OK: <app>: http://<host name>/health answered HTTP 200
Result: installed and responding
```

Then open the site in a browser (through the load balancer, once it exists) and confirm the page loads.
Tell the developer: the package version, that it installed, and anything that surprised you.

## 7. If something goes wrong

- **Every run writes a log.** It is in the `logs\` folder inside the unzipped package, named
  `Install-Release-<environment>-<date>.log` (or `Check-Release-...` for a check). Send it to the developer.
  Passwords and secrets are never written to it.
- **The site doesn't answer.** Open Event Viewer, then Windows Logs, then Application, and look for the
  source "IIS AspNetCore Module V2". Send what it says to the developer.
- **Go back to the previous release:** `.\Install-Release.ps1 -Environment Staging -Rollback`. This only
  switches the app files. The database stays as it is, which is why each release is built to work with the
  one before it.
- **The installer stopped with a message.** Read it: it says what to fix and who can fix it. Fix that, then
  run the same command again. It skips what is already done.
- **Never edit the installer or the package to get past a message.** Ask the developer.

## 8. Where things end up

- App files: `<install folder>\<app>\releases\<version>` (the install folder is named in the report).
- App logs: `<install folder>\<app>\logs`.
- A record of every install: `deployments.log` in the install folder.
