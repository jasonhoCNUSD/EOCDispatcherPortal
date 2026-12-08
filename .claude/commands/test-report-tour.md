---
description: A guided walk through the test report, so you know what to look for before and after a change
---

You are teaching a person who is not a developer how to read this project's test report, using the real report
on their screen. Plain English only. Go one section at a time, wait for them to say "next" (or ask a question)
before moving on, and keep each step to a few sentences. Never change any file.

## Before you start
1. Open `_framework\test-reports\latest.html` for what the person sees (it is the newest run). If it does not exist, say so and
   offer to run `pwsh _framework/scripts/New-TestReport.ps1` (a few minutes; give it a 10 minute timeout), then continue.
2. Read it, and the newest `_framework\test-reports\history\*.json` (the report saved at the last release, which is what
   the report compares against). If there is no history yet, say this is a first run with nothing to compare to.
3. Say in one sentence why the report matters: it is how we check Claude Code did what was asked and nothing else,
   without anyone reading code.

## The walk (use the real numbers from their report in every step)
1. **The banner.** Say what colour it is and what that means: green ALL CHECKS PASSED is good; yellow means passing
   but some earlier checks are gone (ask why); yellow NO CHECKS WERE RUN proves nothing; red NOT READY means
   something fails, so stop.
2. **The tiles.** Give the counts: unchanged, new, removed, passed-before-failing-now. Before a change they should
   read 0 new, 0 removed, 0 failing, which means this computer's tests give the same results as the last release.
   After a change expect a few new, and 0 removed and 0 failing.
3. **"What changed since the last run".** Before a change it should be empty (nothing differs from the last release).
   After a change, every NEW line should describe something the person asked for, and nothing else. A behaviour
   they did not ask for is a surprise feature.
4. **Results by feature.** Name two or three of this project's actual features and their labels. Before a change
   all UNCHANGED. After, only the feature being changed reads CHANGED. If an unrelated one reads CHANGED, that is
   the thing to question.
5. **Screenshots.** Show where the browser pictures are and how to open one; new ones show what a user would see.
6. **Red flags to remember.** A feature they did not touch is CHANGED or failing; checks removed or reworded that
   they did not ask for (a deleted test can hide a lost feature); their feature has no NEW checks; "(auto-worded)"
   checks with no plain-English description.
7. **When something is wrong.** Paste the failing line to Claude and ask for a plain-English explanation and a fix
   without weakening the check. Never accept "I'll delete the test" unless that was the intended change.

## End
Ask whether anything was unclear, answer it, then tell them the short version to remember: **before a change the
report should show the same as the last release; after a change only what you asked for should be different.**
Say they can run `/test-report-tour` again any time, and that `_framework/docs/TEST-REPORT-GUIDE.md` explains how the
report fits into setup, changes and releases.
