# Test environment & production-data safety plan — EOCDispatcherPortal

STATUS: COMPLETE

> **Why this file exists.** Before EOCDispatcherPortal is built or changed, we decide how testing will
> avoid harming real data. This is a **planning gate** (`POLICY.md` §12 in the
> [`.github` repo](https://github.com/jasonhoCNUSD/.github)): Claude Code must read this file before
> planning any change, and must **stop and complete or update it with the owner** if the change touches
> a system or action not covered here.
>
> **How to complete it:** ask Claude Code *"Interview me to complete _framework/docs/TEST-ENVIRONMENT.md"*. It will
> ask the questions below one system at a time. When every row is filled in and the owner agrees, change
> `STATUS: DRAFT` to `STATUS: COMPLETE` and set "Last reviewed". The test report shows a warning
> until then. A project that touches **no** external systems still completes this file — say so in §1.

- **Owner / approver:** Jason Ho
- **Last reviewed:** 2026-12-08

## 1. Real systems this app touches

For **every** external system (directory, database, Graph/API, email, file share, SIS, payment…),
one row. If a system isn't listed here, the app must not touch it.

| System | Reads | Writes / changes (be specific) | Non-production equivalent? | Containment for manual/staged testing |
|---|---|---|---|---|
| SQLite file on the app server (the app's own database) | its own data only | its own data only: append-only status entries, incidents, school list | Yes: a separate SQLite file per environment | Rung 1: each environment has its own file; no data is copied between environments |

The app touches no other system: no Active Directory, Entra ID, email, internet service or student information system. Everything it needs is served from the local server, so it works with the internet down.

## 2. Environments

| Environment | Runs | Talks to | Credentials |
|---|---|---|---|
| Developer machine, automated tests | Unit / integration / browser tests | **Fakes only** | None |
| CI | Same | **Fakes only** | **No production secrets, ever** |
| Developer machine, manual testing | `dotnet run` | its own throwaway SQLite file, made-up schools and entries | Admin password for Development only (not a real one) |
| Staging | Release candidate | its own SQLite file, made-up entries | Staging admin password, set on the Staging server, not in git |
| Production | Final release | the real SQLite file on the EOC server | Production admin password, set on that server, never on a developer machine or in CI |

## 3. Containment ladder — choose the highest rung that is possible, per system

1. **Real non-production equivalent** (test tenant, test OU/forest, sandbox database, restored copy).
2. **Fakes** — simulated in the automated test layers (already required).
3. **Contained production** — live system, but **all** of: (a) a dedicated test credential that
   *physically cannot* change anything outside a designated scope; (b) the app itself refuses writes
   outside that scope and fails closed; (c) test records carry a recognisable prefix so they're
   never confused with real ones; (d) read-only wherever writes aren't needed; (e) a kill switch;
   (f) the audit log is reviewed after each test session; (g) the data owner has approved.
4. **Cannot be tested safely** — say so plainly, and require compensating controls (dry-run mode,
   staged rollout, human verification right after deploy, tested rollback). This is called out in the
   release summary.

For each contained-production system, record: **scope** (OU, schema, group…), **prefix**,
**credential entry name**, **how containment was proved** (an attempted out-of-scope write was
denied — date/result) and the **kill switch**.

## 4. Open risks
- None. The only shared secret is a single admin password meant to prevent accidents, not to enforce security (accepted by Jason Ho, 2026-12-08).

## 5. Rules for manual testing
- Test entries use made-up schools and an incident name starting with "TEST".
- Never copy the Production database file to another machine or environment.
- Never enter test entries in Production; use the `/health` page only after a deploy.
- Delete throwaway Development database files after a test session.

## 6. Promotion path
`feature/*` → PR into `main` (automated checks + report) → release candidate on `release/*` deployed to
Staging → manual checklist + report review → owner sign-off → tag → Production with approval and a
tested rollback. Production gets read-only smoke checks only.

## 7. Change log
- 2026-12-08: Initial draft.
- 2026-12-08: Completed with owner (Jason Ho). Environments: Development, Staging, Production.
