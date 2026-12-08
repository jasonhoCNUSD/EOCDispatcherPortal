---
description: Get this project ready to install on Staging or Production: ask for each missing environment value, record the answers, and list who to ask for the rest
argument-hint: Staging | Production
---

You are getting this project ready to be installed on one environment, named in the argument (Staging or
Production; if none was given, ask which). The person running this is not a developer: explain everything
in plain English, ask **one question at a time**, and never guess a value. Never read, ask for, or write a
secret value or a password: only names, never the secrets themselves.

The goal: when you finish, `_framework\deploy\app-manifest.json` and the `appsettings.<Environment>.json` files hold
every value this environment needs that the owner knows, and the owner has a short list of who to ask for the
rest. Nothing is installed by this command.

Let E be the environment named in the argument. Read `_framework\deploy\APP-MANIFEST.md`, `_framework/docs/CONFIGURATION.md` and
`POLICY.md` sections 7 and 8 first, so you know what each value means.

## Phase 1: read, change nothing

1. Read `_framework\deploy\app-manifest.json` and each `appsettings*.json` of each app. Run `_framework\scripts\Test-AppSettings.ps1 -Environment E` and note its result.
2. Build a list of **what is still unknown for E**. Look for:
   - any `__PLACEHOLDER__` in `environments.E` of the manifest;
   - every `ConnectionStrings` entry that has no real value in `appsettings.E.json` (still `__ENV__`);
   - any other `__ENV__` setting with no value in `appsettings.E.json`;
   - every `__SECRET_<NAME>__` that applies to E (you will only ever list the names);
   - the `manualSteps` that apply to E.
3. Tell the owner, in a few plain sentences, what is already filled in and what you need to ask. Then go to
   phase 2.

## Phase 2: ask, one item at a time

For each unknown below, say what it is and why the installer needs it, then ask. Offer the options where
there are options. Accept **"I don't know yet"** every time: leave the placeholder, and add the item to the
"who to ask" list with the right person (below). Never invent a value to fill a gap.

1. **The machine.** What is this server called, and is it a clean Windows Server (no build tools)? This is
   not stored; it decides whether the rest makes sense. Staging and Production must never have build tools.
2. **Host name** (`environments.E.hostName`). The DNS name people will use, or `""` with a `port` for a first
   test directly on the server. Who decides: the network team.
3. **Port** (`environments.E.port`). Default 80. Ask only if there are other sites on the server, or the load
   balancer uses another port.
4. **The account each app runs as** (`environments.E.identities.<app>`): `DOMAIN\name`. Ask whether it is a
   managed service account (name ends in `$`, no password) or a normal account (the installer will ask for its
   password, which the owner never types into chat). Who creates it: the AD admins. Each app gets its own.
5. **The SQL Server and database name** for each connection string, in `appsettings.E.json`. Use the standard
   shape in `_framework/docs/CONFIGURATION.md` (Windows sign-in: `Integrated Security=True`, never a user name or password).
   For a database this app owns, the installer creates it if it is missing. For a database owned by another
   system, it must already exist on that server. Who knows: the DBA.
6. **How database changes are applied** (`environments.E.migrationMode`): `bundle` (the person installing
   applies them as themselves) or `script` (a DBA reviews and runs the generated SQL; the Production default).
   If `script`, ask who the DBA is for the install.
7. **Secrets.** List the `__SECRET_` names for E and say the installer will ask for each when it runs, and the
   person installing needs the values from the password safe. Ask who will have them. Do not ask for a value.
8. **Manual steps.** Show the `manualSteps` for E. Ask whether anything else must exist on this environment
   for the app to work that is not scripted (rows, an AD group, a mailbox). Add a `manualSteps` entry for each
   one, following `APP-MANIFEST.md`.
9. **Who installs.** Staging is installed by someone other than the developer. Ask who, and whether they will
   have local Administrator rights on the server. They need `_framework\deploy\INSTALL-RUNBOOK.md`, which ships in the
   package.
10. **The load balancer.** Not stored anywhere. Add it to the "who to ask" list for the network team
    (`APP-MANIFEST.md`, "Prerequisites outside this file") unless the owner says it is done.

After each answer, write it to the right file straight away (manifest or `appsettings.E.json`), keeping the
file's existing style, and read it back. If an answer would change something other than E's section, stop and
ask.

## Phase 3: check and hand over

1. Run `_framework\scripts\Test-AppSettings.ps1 -Environment E` again and report the result honestly.
2. Show the owner, in plain English:
   - **Filled in now:** each value you recorded, and in which file.
   - **Still to get, and from whom:** one line per unknown, grouped by person or team (AD admins, DBA,
     network team, server team, password safe), written so it can be pasted into an email to them.
   - **What happens next:** build the package (`_framework\deploy\New-ReleasePackage.ps1`), copy it to the server, and
     the person installing runs `Install-Release.ps1 -Environment E -CheckOnly` and follows
     `INSTALL-RUNBOOK.md`.
3. Do not commit or push. Tell the owner which files changed so they can review `git diff`.

## Rules

- One question at a time. Plain English. Say who owns each answer.
- Never guess, and never copy a value from another environment (Test values are not Staging values).
- Never write a secret or a password anywhere. Names only.
- Change only environment E's section of the manifest and `appsettings.E.json`, plus `manualSteps`.
- If the owner is unsure, record that and move on: a short honest "who to ask" list is the correct result.
