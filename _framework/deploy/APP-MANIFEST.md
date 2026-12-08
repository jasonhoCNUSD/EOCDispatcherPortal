# _framework/deploy/app-manifest.json

The manifest holds only **deployment facts**: what gets installed, which Windows account runs each
app, and which databases that account may use.

Everything the app itself reads lives in its `appsettings` files instead, following
`_framework/docs/CONFIGURATION.md`: server names, database names, and secret placeholders. That includes connection
strings, so the manifest never repeats a server or database name.

`New-ReleasePackage.ps1` and `Install-Release.ps1` are generic (shared from `project-template`). Never
write project-specific setup or deploy scripts, and never edit those two scripts inside a project: fix
them in `project-template` so every project gets the fix.

The file is plain JSON (no comments) and committed. It contains no passwords or secrets.

## Keep it in step with the code

| When the code… | Update the manifest |
|---|---|
| adds a connection string the app's account needs access to | `databases.<ConnectionStringName>` with its `access` roles (the checker warns if one is missing) |
| adds EF Core migrations for a database | that entry's `migrations: true`, `efContext`, `startupApp` |
| adds a deployable project (another web app or API) | `apps.<key>`, plus an identity for it under every environment |
| needs rows or setup that must exist in Production for the feature to work (lookup values, a group in another system) | Prefer scripting it (see "Data and setup the app needs" below). If a person must do it, add a `manualSteps` entry |

## Fields

**Top level**
- `name` — short app name. App Pools are named `<name>-<appKey>`.

**`apps.<appKey>`** (a short lowercase id such as `web` or `api`)
- `project` — the .csproj name to publish.
- `site` — the IIS site name. Several apps may share a site at different paths.
- `path` — `/` for the site root, or for example `/api`.
- `healthPath` — a page that answers without signing in once the app is running (`/health` in
  scaffolded projects). A redirect to the sign-in page also counts as running.

**`databases.<ConnectionStringName>`** — the key is exactly the name in `ConnectionStrings`. The
installer reads the server and database for each environment from the app's appsettings.

Every database is one of two kinds:

| Kind | Manifest | What installing does |
|---|---|---|
| **Owned by this app** | `"migrations": true` plus `efContext` and `startupApp` | Creates the database if it's missing, then applies the EF Core migrations |
| **Owned by another system** (SIS, a vendor product, shared reporting) | `"migrations": false` | Never creates or changes it. Installing stops if it isn't there; point the connection string at a server that has it |

- `efContext`, `startupApp` — required with `migrations`. `efProject` is only needed if the DbContext
  lives in a different project from the startup app.
- `access` — `{ "<appKey>": [roles] }`: the roles that app's account gets. Normally `db_datareader`,
  `db_datawriter`, `EXECUTE`. Anything else makes the installer stop for explicit sign-off.

**`manualSteps[]`** — things only a person can do on a server, which the package can't do for them. Each
has an `id` (short, unchanging, for example `severity-values`), `text` (plain English: what to do and
where), optional `environments` (for example `["Production"]`; omitted means every environment), and
optional `addedIn` (the release version that introduced it). `Install-Release.ps1` shows each step for the
environment being installed, **stops until the person confirms it's done**, and remembers the answer on
that server (`manual-steps-confirmed.log` in the install root), so each step is asked about once.

**`environments.<Test|Staging|Production>`**
- `installRoot` — the folder for releases, for example `C:\Sites\ProjectA`. Server log paths in
  `appsettings.<Environment>.json` should sit under it: `<installRoot>\<appKey>\logs\...`.
- `hostName` — the DNS name people use. The load balancer ends HTTPS for it and forwards to this server; it
  becomes the site's IIS host-name binding, so the load balancer must pass the original `Host` header. Use `""`
  with a `port` (for example 8080) for a quick first test directly on the server itself.
- `port` — optional. The port the load balancer forwards plain HTTP to. Defaults to 80. (Servers never serve
  HTTPS and need no certificate; see `POLICY.md` section 8.) On a server that hosts several sites, give each
  app its own port (for example 8081) so the installer does not have to ask. If the port is taken when a new
  site is created, `Install-Release.ps1` lists the ports in use, suggests a free one and asks; `-Port <number>`
  answers it up front. An existing site keeps the binding it has.
- `identities.<appKey>` — `DOMAIN\account` the app runs as. Prefer a gMSA, which ends in `$` and has
  no password. Running as the account that owns the resources the app uses means those resources
  need no stored password at all.
- `migrationMode` — `bundle` (whoever installs applies database changes as themselves) or `script`
  (a DBA reviews and runs the generated SQL). Use `script` for Production.
- `aspnetcoreEnvironment` — optional. Only when the project's files use another environment name,
  for example `"Testing"` for an existing `appsettings.Testing.json`.
- `keepReleases` — how many release folders to keep for rollback (default 5).

Any `__PLACEHOLDER__` left in an environment's section makes the installer refuse that environment
until it's filled in.

## Data and setup the app needs: script it, or list it as a manual step

Some things must exist in Test and Production for a feature to work, but they aren't code, settings or
table structure: lookup rows (for example the values in a Severity table), or something created in
another system (an AD group, a mailbox). For each one there are two ways, and the person asking for the
feature chooses:

| Way | Use it when | How |
|---|---|---|
| **Script it** (the default) | The values are fixed and the same everywhere | Put the rows in an EF migration. It travels in the package, is applied identically to every environment, and is tested before Production sees it. Insert only what's missing, never edit a migration already released, never overwrite rows people changed. |
| **Manual step** | The values differ per environment, someone else owns them, or they live in another system | Add a `manualSteps` entry. The installer shows it and won't finish until it's confirmed. |

If staff will add or change the values over time, neither is enough on its own: the app needs a small
admin page, plus a script for the starting values.

## Prerequisites outside this file

Ask for these once per environment:

- **AD admins:** each account in `identities`, allowed on the target server.
- **DBA:** the person installing needs `securityadmin`, plus `db_owner` on the databases (`dbcreator`
  if EF creates them). For `migrationMode: script`, the DBA runs the generated SQL instead.
- **Network team:** a load-balancer entry for `hostName` that ends HTTPS (their certificate), forwards plain
  HTTP to this server on `port`, passes the original `Host` and `X-Forwarded-Proto` headers, and uses each
  app's `healthPath` as its health probe. Also a firewall rule so only the load balancer can reach `port`:
  the app trusts the forwarded headers, which anyone else could fake.
