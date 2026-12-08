# Your first prompt for EOCDispatcherPortal

Use this to tell Claude Code what to build. A prompt that follows this shape gets you a working app
that fits our process, without back-and-forth and without wasted effort. It takes about ten minutes
to fill in. Keep a copy of what you send in the project (for example `prompts\first-prompt.md`) so
you can see later what you asked for.

## The shape of a good prompt

Write seven short sections, in this order. Each one answers a question Claude would otherwise have
to guess at.

| # | Section | The question it answers | Tips |
|---|---|---|---|
| 1 | **The app** | What is it, and who uses it? | One sentence. |
| 2 | **What it does** | What can a person do with it? | A short numbered list. Each item is something a person does on screen, with a concrete example. |
| 3 | **What it stores and what it touches** | Where does the data live, and which other district systems does it read or change? | Name each system exactly. Say **read only** or **changes it**. Say who may use the app. |
| 4 | **What I don't know yet** | Which values might I not have? | Always include the sentence in the box below. It stops Claude inventing server names. |
| 5 | **Keep it small** | What must it NOT do? | Name the things you don't want: extra pages, styling, editing, reports. Anything not listed in section 2 is out. For a small app, also say "keep the tests few: one or two per layer" (every test costs time and effort, and the checks in section 6 already guide them). |
| 6 | **How I'll check it works** | What will I try, and what should I see? | Two or three examples with real values. They become the automated tests. |
| 7 | **What I want back** | What should Claude tell me at the end? | Always the same, see the box below. |

> **Always include, word for word, in section 4:**
> "If you need a server name, database name, account, group, web address or secret that I haven't
> given you, don't guess. Leave it as a placeholder and list it for me at the end. Never ask me to
> type a secret into this chat."

> **Always include, word for word, in section 7:**
> "Follow CLAUDE.md and _framework/docs/CONFIGURATION.md. Add tests in the same change, with plain-English names,
> and update _framework/docs/E2E-COVERAGE.md. Build and run the tests once at the end. Then tell me which values I
> need to fill in for Test and Production, and the exact commands to try it on my PC."

## What never goes in a prompt

- **Secrets:** passwords, keys, tokens, client secrets. Setup asks you for them separately, and they
  go into `dotnet user-secrets` or the server, never into a file or a chat.
- **Real student or staff records.** Describe the data ("a student's name and ID") or use made-up
  examples.
- **A feature list for "later".** One prompt, one coherent first version. Ask for the next feature
  after you've seen this one work.

## Expect questions first, and that's normal

If the app reads or changes another system (Active Directory, the student information system,
email), Claude will stop and interview you before planning. That's the test-environment safety gate
in `_framework/docs/TEST-ENVIRONMENT.md`. Answer plainly, including "I don't know yet": it records that and carries
on.

## Worked example: a small app

Here is a complete prompt for a tiny app. Copy the shape, not the content.

```
## 1. The app
Outage Notices lets district staff post a short notice when a service is down, and everyone see
the latest ones.

## 2. What it does
1. A person posts a notice with a title and some content. Example: title "Wi-Fi down at Corona
   High", content "Expected back by 2 PM."
2. The home page shows the 10 most recent notices, newest first, each with its title, content and
   the time it was posted.

## 3. What it stores and what it touches
- It stores the notices in its own SQL Server database, in one table, created by an Entity
  Framework migration. Name the connection string "Notices".
- It doesn't read or change any other system.
- Anyone on the district network can use it. There is no sign-in in this version.

## 4. What I don't know yet
If you need a server name, database name, account, group, web address or secret that I haven't
given you, don't guess. Leave it as a placeholder and list it for me at the end. Never ask me to
type a secret into this chat.

## 5. Keep it small
One page only, with the default look. No styling, editing, deleting, search or extra pages. Keep the
tests few: one or two per layer. Don't
add anything I haven't listed in section 2. This app doesn't need the API project; remove it
everywhere.

## 6. How I'll check it works
- If I post a notice titled "Test" with content "Hello", it appears at the top of the list.
- If I leave the title empty, it refuses and says the title is required.
- If there are 12 notices, only the newest 10 show.

## 7. What I want back
Follow CLAUDE.md and _framework/docs/CONFIGURATION.md. Add tests in the same change, with plain-English names,
and update _framework/docs/E2E-COVERAGE.md. Build and run the tests once at the end. Then tell me which values I
need to fill in for Test and Production, and the exact commands to try it on my PC.
```

## Your prompt: fill this in

Copy everything below into the Claude Code panel once every `[...]` is replaced.

```
## 1. The app
[One sentence: what the app is called or does, and who uses it.]

## 2. What it does
1. [Something a person does, with a concrete example.]
2. [Another.]

## 3. What it stores and what it touches
- It stores [what] in its own SQL Server database. [Name any connection string you care about.]
- It reads [system name, exactly], read only. / It doesn't read or change any other system.
- It changes [system name, exactly]: [what it changes, and in what scope]. / (delete if none)
- Who can use it: [everyone on the network / signed-in staff / members of group X].

## 4. What I don't know yet
If you need a server name, database name, account, group, web address or secret that I haven't
given you, don't guess. Leave it as a placeholder and list it for me at the end. Never ask me to
type a secret into this chat.

## 5. Keep it small
[What it must NOT do: no styling, no editing, no reports, and so on.] Keep the tests few: one or two
per layer. Don't add anything I haven't
listed in section 2.

## 6. How I'll check it works
- If I [do something with real values], I should see [result].
- If I [do something wrong], it should [refuse in this way].

## 7. What I want back
Follow CLAUDE.md and _framework/docs/CONFIGURATION.md. Add tests in the same change, with plain-English names,
and update _framework/docs/E2E-COVERAGE.md. Build and run the tests once at the end. Then tell me which values I
need to fill in for Test and Production, and the exact commands to try it on my PC.
```

## After Claude answers

1. Read what it says it will change before saying go. If anything is unclear, ask *"what will this
   touch?"*.
2. When it finishes, check against your section 6 by trying it yourself.
3. Then continue with the workflow guides in the `.github` repo: check the baseline, read the report,
   release.
