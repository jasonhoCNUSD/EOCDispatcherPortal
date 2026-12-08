---
description: Bring this project up to date with the CNUSD framework (project-template and .github), then check it for gaps
---

You are bringing this project up to date with the CNUSD framework, then checking it for gaps. The person
running this is not a developer: explain everything in plain English, ask one question at a time, and never
guess. Never read, ask for, or write a secret value.

Work in **two phases**. In phase 1 you change **nothing** and produce a report. Only after the owner approves
the report do you start phase 2.

## Phase 1: report only (no edits)

1. **Find the framework repos.** They live at `C:\CNUSDCode\project-template` and `C:\CNUSDCode\.github`.
   If either is missing, tell the owner to clone it (`git clone https://github.com/jasonhoCNUSD/<name>.git`
   inside `C:\CNUSDCode`) and stop. Otherwise run `git -C <folder> pull --ff-only`. If a pull fails, or a
   repo has uncommitted changes, say so and carry on with what is there, telling the owner which version
   you are comparing against.
2. **How far behind is this project?** Read `_framework/FRAMEWORK-VERSION` in this project (it may not exist). It
   records the commit of each framework repo this project was last brought up to date with. List what has
   changed since with `git -C <folder> log --oneline <that commit>..HEAD` and summarise it in plain
   English. If the file is missing or a commit is unknown, say you can't tell how far behind the project is
   and compare everything.
3. **Shared files.** Run `C:\CNUSDCode\project-template\Update-ProjectTools.ps1 -Project <this folder>`
   without `-Apply`. It lists shared files (scripts, the installer, reference docs) that are missing or
   differ. Those must match the template exactly and are never edited per project, so they will be replaced.
   If it also lists files to **MOVE**, this project still has the older layout (scripts, deploy, docs at the
   root); they will be moved into `_framework` without being edited (git keeps their history).
4. **Project-owned files.** Open `C:\CNUSDCode\project-template\templates\framework-files.json`. For each
   file with `"kind": "owned"`, compare the project's file with its template and with the standards in
   `C:\CNUSDCode\.github\POLICY.md`. List what the template has that the project's file lacks (new rules,
   sections, fields), and anything that now conflicts. **The project's own content is correct and must
   stay:** its description, its stack and exceptions, its manifest values, its settings.
5. **Audit for gaps.** Read all of `POLICY.md` (not only the checklist) and check the project against it.
   At least:
   - every file under `alsoExpected` in `framework-files.json` exists (replace `EOCDispatcherPortal` with this
     project's name);
   - run `_framework\scripts\Test-AppSettings.ps1` and report its result;
   - `_framework/docs/TEST-ENVIRONMENT.md` has `STATUS: COMPLETE`, and covers every system the app touches;
   - the pre-push hook is active (`git config core.hooksPath` is `githooks`);
   - `_framework\deploy\app-manifest.json` matches the code: every database connection string, every deployable app,
     and any rows or setup the app needs in Production are either scripted in a migration or listed under
     `manualSteps`;
   - the standards in POLICY sections 7 and 8 (secrets as placeholders, HTTP only behind the load balancer,
     tests with plain-English names, `_framework/docs/E2E-COVERAGE.md` up to date).
6. **Write the report** with these headings: *Shared files that will be replaced exactly*; *Project files
   that need new content (quote each proposed addition)*; *Gaps against the framework that need your
   decision*; *Already up to date*. Then ask: **"Shall I apply these? (all / only some / none)"** and stop.

## Phase 2: only after the owner says yes

1. If the working tree has uncommitted changes, tell the owner and ask whether to commit them first. Then
   create the branch `chore/framework-sync`.
2. Run `Update-ProjectTools.ps1 -Project <this folder> -Apply`. (It also puts the merge-guard permission into `.claude\settings.local.json`,
   which is not committed and applies immediately, so merging works in this same session. Say so in your summary; the person
   has nothing to do.) It moves any old-layout files into `_framework` first.
   After a move, update every path in the project-owned files that still names the old place: `CLAUDE.md`,
   `README.md`, `.gitignore`, `.gitattributes`, `_frameworkdocs*`, `.claudesettings.json`, and anything else you find
   with a search for `scripts`, `deploy`, `tools`, `githooks`, `test-reports` and the doc names. Keep each file's own content.
3. Apply the approved changes to the project-owned files. Add what is missing; keep everything specific to
   this project; do not delete anything unless the owner approved that exact deletion.
4. Fix the approved gaps. Anything that needs information you don't have (a name, an address, a value) is
   left as a placeholder and listed for the owner. Stop and ask rather than guessing.
5. Run `_framework\scripts\Test-AppSettings.ps1` and build the solution once. Report the results honestly.
6. Update `_framework/FRAMEWORK-VERSION` with the current short commit of `project-template` and of `.github`, and
   today's date.
7. Commit with the message `chore: sync with framework (project-template <hash>, .github <hash>)`. **Do not
   push.** Tell the owner what changed and give the commands to push the branch and open a pull request.

## Rules

- Phase 1 never edits a file. Phase 2 never starts without a clear yes.
- Shared files are replaced exactly. Project-owned files are merged: nothing of the project's own is lost.
- If you can't tell whether something is the project's own choice or an old framework rule, ask.
- Keep the report short enough to read: group similar items, and quote only what matters.
