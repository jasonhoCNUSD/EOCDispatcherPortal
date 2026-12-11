# EOCDispatcherPortal

This is a proof of concept for the EOC (Emergency Operations Center) dispatcher communications tool. During an emergency or drill, dispatchers will receive radio communicaton and log the status at each school using a form. Administrators will review the entries and help support the schools that need assistance. The tool includes the form for dispatchers and the dashboard for admin. The intent is to run this locally on a server that is backed up by a generator so that in the event of an emergency the tool can still be accessed on the local network.

This project follows the CNUSD framework: every change is tested, goes through a pull request, and is released as one package
that is proven on Staging before Production. Five short wizards walk you through it. Each skips what is already done, so running
one again is always safe.

1. **Set up your computer** (once). In `C:\CNUSDCode\project-template`, run `.\1-Setup-Computer.ps1`.
   [Details](_framework/docs/1-setup-computer.md)
2. **Start working.** In the same folder run `.\2-Start-Project.ps1` and pick EOCDispatcherPortal from the list. It downloads and sets
   up the project and creates your working branch. Then describe the change to Claude Code in plain English.
   [Details](_framework/docs/2-start-project.md)
3. **Test and validate.** Here, in the project's terminal: `.\_framework\scripts\3-Test-Project.ps1`. It says whether your
   change works and whether anything that worked before broke. [Details](_framework/docs/3-test-and-validate.md)
4. **Package for Staging, then Production.** `.\_framework\scripts\4-Package-Project.ps1` gets your change into `main` (asking
   for your yes), tests, tags and builds the package. [Details](_framework/docs/4-package-and-release.md)
5. **Hand off.** `.\_framework\scripts\5-Finish-Project.ps1` checks nothing is stranded on your computer and the instructions
   still match the code. [Details](_framework/docs/5-hand-off.md)

Just created this project and there is no app yet? After step 2, ask Claude Code to fill in the `[bracketed]` placeholders in
[CLAUDE.md](CLAUDE.md), then fill in [_framework/docs/FIRST-PROMPT.md](_framework/docs/FIRST-PROMPT.md) and give it to Claude.

## More

| I want to... | Read |
|---|---|
| Fix an error, or start over | [_framework/docs/TROUBLESHOOTING.md](_framework/docs/TROUBLESHOOTING.md) |
| Run one script by hand, or see what a wizard runs | [_framework/docs/ADVANCED.md](_framework/docs/ADVANCED.md) |
| Ask Claude Code to build or change something | [_framework/docs/FIRST-PROMPT.md](_framework/docs/FIRST-PROMPT.md), then [CLAUDE.md](CLAUDE.md) |
| See how testing avoids harming real data | [_framework/docs/TEST-ENVIRONMENT.md](_framework/docs/TEST-ENVIRONMENT.md) |
| Understand the test report | [_framework/docs/TEST-REPORT-GUIDE.md](_framework/docs/TEST-REPORT-GUIDE.md) |
| See what the browser tests prove, release by release | [_framework/docs/E2E-COVERAGE.md](_framework/docs/E2E-COVERAGE.md) |
| Understand a setting | [_framework/docs/CONFIGURATION.md](_framework/docs/CONFIGURATION.md) |
| Know what servers, accounts and databases the app needs | [_framework/deploy/APP-MANIFEST.md](_framework/deploy/APP-MANIFEST.md) |
| Install a release on a server | [_framework/deploy/INSTALL-RUNBOOK.md](_framework/deploy/INSTALL-RUNBOOK.md) |
| See past test reports | `_framework/test-reports/history/index.md` |

## Where things are

Three folders sit side by side in `C:\CNUSDCode`: this project, `project-template` (the wizards and shared scripts) and `.github`
(standards and guides). The project itself (`EOCDispatcherPortal.*` folders and the `.slnx`) and the few files tools require at the root
(`CLAUDE.md`, `README.md`, `.claude/`, `.config/`, `global.json`, `.gitignore`, `.gitattributes`) are all you see at the top level.
Everything that supports the project is in **`_framework/`**: `docs/`, `scripts/`, `githooks/`, `deploy/` and `test-reports/`.

The rules behind all of this are in the org-wide [`.github` repo](https://github.com/jasonhoCNUSD/.github#readme)
([POLICY.md](https://github.com/jasonhoCNUSD/.github/blob/main/POLICY.md)); the scripts come from
[`project-template`](https://github.com/jasonhoCNUSD/project-template).
