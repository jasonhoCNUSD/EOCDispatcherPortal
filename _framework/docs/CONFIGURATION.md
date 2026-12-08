# Configuration rules

Every setting this app needs lives in its `appsettings` files, written so that setup and
deployment can work out on their own what to fill in and what to ask. `_framework\scripts\Test-AppSettings.ps1`
checks these rules before every push, so a mistake can't reach GitHub.

## Every setting is one of three kinds

| Kind | Example | Where it goes |
|---|---|---|
| **Same everywhere** | A port number, a page title, a feature switch | Its real value, in `appsettings.json` |
| **Different per environment, not secret** | A SQL Server or database name, an AD OU path, an account's user name, a web address | `"__ENV__"` in `appsettings.json`, and the real value in each of `appsettings.Development.json`, `appsettings.Test.json`, `appsettings.Staging.json` and `appsettings.Production.json` |
| **Secret** | A password, a client secret, an API key | `"__SECRET_<NAME>__"` in `appsettings.json`, never a real value. Setup asks for it, and stores it outside the repo. A secret that exists in only one environment may be declared as the same kind of placeholder in that environment's file instead |

One more, for developer PCs only: a value that differs **per developer** (such as which SQL Server
they develop against) is `__ASK_<NAME>__` in `appsettings.Development.json`. It can be part of a value,
for example `"Server=__ASK_SQLSERVER__;Database=App_Dev;Integrated Security=True"`.

## Naming secrets: after what they belong to

Same name means one question: every setting holding `__SECRET_X__` receives the one value typed for X.
So name each secret after the thing it belongs to, not after the setting:

- **An account's password:** `__SECRET_<ACCOUNT>_PASSWORD__`, for example
  `__SECRET_TROYSTOOLBELT_SVC_PASSWORD__` for `TroysToolbelt_Svc`. Three settings using that account
  then become one question automatically.
- **Anything else:** `__SECRET_<SYSTEM>_<WHAT>__`, for example `__SECRET_AZUREAD_CLIENT_SECRET__` or
  `__SECRET_PARTNERAPI_API_KEY__`.

The checker suggests the right name, and warns if one account's password ends up under two names.

## Standard shapes

Copy the matching shape when adding a connection to something outside the app, so every project
reads the same way.

**A SQL Server database.** Windows authentication only: the app connects as the account it runs as.
```json
"ConnectionStrings": { "Finance": "__ENV__" }
```
with, in each environment file:
```json
"ConnectionStrings": { "Finance": "Server=SQLPROD01;Database=Finance;Integrated Security=True;Encrypt=True;Connection Timeout=15" }
```
Then add `"Finance"` under `databases` in `_framework\deploy\app-manifest.json`, with the roles the app needs.

**A Windows resource (AD/LDAP, a file share, another server).** Prefer running the app as the account
that has access, and leave the user and password out entirely. Only when the app must use a
**second** account:
```json
"HrDirectory": {
  "Server": "__ENV__",
  "ServiceAccountDomain": "cnusd",
  "ServiceAccountUser": "__ENV__",
  "ServiceAccountPassword": "__SECRET_<ACCOUNT>_PASSWORD__"
}
```

**A third-party API.**
```json
"PartnerApi": {
  "BaseUrl": "__ENV__",
  "ClientId": "__ENV__",
  "ClientSecret": "__SECRET_PARTNERAPI_CLIENT_SECRET__",
  "TimeoutSeconds": 30
}
```

**Entra ID sign-in (`AzureAd`).** `Instance`, `TenantId` and the callback paths are the same
everywhere. `ClientId` is `__ENV__` if Test and Production use different app registrations.
`ClientSecret` is `__SECRET_AZUREAD_CLIENT_SECRET__`, or no secret at all if the app registration
uses a certificate.

## The files

| File | Holds |
|---|---|
| `appsettings.json` | Every setting the app has: real values for "same everywhere", `__ENV__` and `__SECRET_<NAME>__` placeholders for the rest |
| `appsettings.Development.json` | A value for every `__ENV__` setting, as used on developer PCs. May use `__ASK_<NAME>__` |
| `appsettings.Test.json` | A value for every `__ENV__` setting, for the Test server |
| `appsettings.Staging.json` | A value for every `__ENV__` setting, for Staging (production rehearsal). Required once the manifest declares Staging |
| `appsettings.Production.json` | A value for every `__ENV__` setting, for production |

The environment files contain only the settings that differ, and never a real secret (at most a `__SECRET_<NAME>__` placeholder for a secret that exists in only that environment). A value
still being worked out can be left as `"__ENV__"` in an environment file. The check reports it as "no
value yet", and the installer refuses that environment until it's filled in.

## Fixed rules

- **Test never changes production.** Test and Development settings point at test OUs, test groups and
  test databases. Where that isn't possible, the owner records it in `_framework/docs/TEST-ENVIRONMENT.md`, with
  the date and the reason. An example is a feature whose only real target is a production group.
- **Servers and developer PCs speak HTTP only.** HTTPS ends at the load balancer, so settings never hold a
  certificate, and no environment file has an `https://` address for the app itself (use the load balancer's
  public address only where a setting must name it, such as an Entra redirect URI).
- **Databases use Windows authentication:** `Integrated Security=True`, never a user name or password.
- **Logging** is the `Serilog` section. Developer PCs log to `logs\` in the project. Servers log to
  `<installRoot>\<appKey>\logs\`, which is outside the release folders and the one folder the app is
  allowed to write to. Scaffolded projects come set up this way.
- **Lists that differ per environment** are `"__ENV__"` in `appsettings.json`, with the whole list in
  each environment file. Lists merge item by item, so a shorter list would keep the extra items.

## Checking

```powershell
.\_framework\scripts\Test-AppSettings.ps1                          # all the rules; missing environment values are warnings
.\_framework\scripts\Test-AppSettings.ps1 -Environment Production  # also require every Production value
```

It ends by listing what setup will ask for, which is the project's secrets inventory.
