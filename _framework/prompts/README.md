# Prompt log

Every time Claude Code finishes answering in this project, a hook adds two things to a log here: **what was
asked** and **Claude's final answer**. The steps in between (files read, commands run) are left out. The point is
that someone picking this project up, or starting a similar one, can see what went into each part of it and reuse
the prompts that worked.

- **One file per Claude Code session**, named `<date> - <session title>.md`. The title is the one Claude Code shows
  on the editor tab. If it was not ready on the first turn, the file is renamed when it appears.
- **Each file** starts with the date, branch and session, then one block per prompt: the prompt exactly as typed
  (in a box, so it can be copied), and the outcome below it.
- **It is committed with the project.** It is written to your working folder as you go and goes into git with your
  next commit, like any other file.

## Keeping secrets out

- Anything that looks like a password, key, token or connection-string password is replaced with `[REDACTED:kind]`
  as it is written. This is a safety net, not a promise: **read the log before you commit it**, and edit out
  anything else that should not be shared (names, student or staff details, internal addresses). You can edit a log
  freely. It is only text.
- If a log still holds something that looks like a secret when you commit, the commit is stopped and the message
  names the file, the line and the kind. Replace the value with `[REDACTED]`, save, `git add` the file, and commit again.
  A line that is not really a secret can carry the words `prompt-log: ok`. To skip the check once: `git commit --no-verify`.
- To check by hand: `powershell -NoProfile -ExecutionPolicy Bypass -File _framework\scripts\Test-PromptLogs.ps1`

## What does not change

The log never affects the tests or the merge guard: files in this folder are not counted as "uncommitted changes" in
the test report, and a pull request that gained only log files since its test run still counts as tested.
