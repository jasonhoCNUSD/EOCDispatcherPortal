# Test environment & production-data safety plan — EOCDispatcherPortal

STATUS: DRAFT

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

- **Owner / approver:** (name — the person accountable for the data this app touches)
- **Last reviewed:** (date)

## 1. Real systems this app touches

For **every** external system (directory, database, Graph/API, email, file share, SIS, payment…),
one row. If a system isn't listed here, the app must not touch it.

| System | Reads | Writes / changes (be specific) | Non-production equivalent? | Containment for manual/staged testing |
|---|---|---|---|---|
| (e.g. Active Directory) | | | Yes / No | (pick one from the ladder in §3) |

## 2. Environments

| Environment | Runs | Talks to | Credentials |
|---|---|---|---|
| Developer machine, automated tests | Unit / integration / browser tests | **Fakes only** | None |
| CI | Same | **Fakes only** | **No production secrets, ever** |
| Developer machine, manual testing | `dotnet run` | (non-prod system, or contained production) | (IT Password Safe entry name — the *contained* one) |
| Staging | Release candidate | (same targets as manual testing) | (set on the Staging server, not in git) |
| Production | Final release | Production | (production account — never on a developer machine or in CI) |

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
(List anything not contained, and who accepted it.)

## 5. Rules for manual testing
(What may be touched; what must never be touched; cleanup after each session; who to tell if
something outside the scope changed.)

## 6. Promotion path
`feature/*` → PR into `main` (automated checks + report) → release candidate on `release/*` deployed to
Staging → manual checklist + report review → owner sign-off → tag → Production with approval and a
tested rollback. Production gets read-only smoke checks only.

## 7. Change log
- (date): Initial draft.
