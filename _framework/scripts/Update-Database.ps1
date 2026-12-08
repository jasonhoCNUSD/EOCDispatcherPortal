<#
.SYNOPSIS
    Creates or updates this PC's development database from the project's EF Core migrations.
    Does nothing, and says so, for a project that has no EF databases yet. Safe to re-run.

.DESCRIPTION
    Part of this project's onboarding scripts (see _framework/docs/GETTING-STARTED.md at the repo root). Reads the
    "databases" in _framework\deploy\app-manifest.json that have "migrations": true, and for each one runs
    `dotnet ef database update` with the manifest's efContext / startupApp / efProject. The connection
    string comes from the startup app's settings and your own dotnet user-secrets, so run
    _framework\scripts\setup-secrets.ps1 first.

    This is for your own development database only. It refuses to run against Test, Staging or
    Production: those get their database changes from the release package (_framework\deploy\Install-Release.ps1),
    never from this script.

.PARAMETER Environment
    Development (the default) or Test. Test is for a local scratch database used by the test suite,
    never the shared Test server.

.PARAMETER PendingOnly
    Only list the migrations not yet applied, and change nothing.
#>
param(
    [ValidateSet('Development', 'Test')][string]$Environment = 'Development',
    [switch]$PendingOnly
)

$ErrorActionPreference = 'Stop'
$repoRoot = Resolve-Path (Join-Path $PSScriptRoot '..\..')
Set-Location $repoRoot

function Write-Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Write-Ok($msg)   { Write-Host "    OK: $msg" -ForegroundColor Green }

$manifestPath = Join-Path $repoRoot '_framework\deploy\app-manifest.json'
if (-not (Test-Path $manifestPath)) { throw "_framework\deploy\app-manifest.json not found in $repoRoot." }
$manifest = Get-Content $manifestPath -Raw | ConvertFrom-Json

$efDbs = @($manifest.databases.PSObject.Properties | Where-Object { $_.Value.migrations })
if (-not $efDbs) {
    $branch = (git branch --show-current 2>$null)
    Write-Host "No database in _framework\deploy\app-manifest.json uses EF migrations$(if ($branch) { " on the branch you are on ($branch)" }), so there is nothing to update." -ForegroundColor Yellow
    Write-Host "If this app does use EF, the database work may be on another branch that isn't merged yet: ask who is building it which branch,"
    Write-Host "then run:  git fetch ; git switch <that branch>  and run this script again."
    Write-Host "If it really has no database yet, nothing is wrong: when the app gets one, Claude adds it to the manifest with migrations:true."
    return
}

function Find-Project([string]$Name) {
    $p = Get-ChildItem $repoRoot -Recurse -Filter "$Name.csproj" -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' } | Select-Object -First 1
    if (-not $p) { throw "Project '$Name' (from _framework\deploy\app-manifest.json) not found under $repoRoot." }
    return $p
}

Write-Step 'Restoring the dotnet tools (dotnet-ef)'
dotnet tool restore
if ($LASTEXITCODE -ne 0) { throw "dotnet tool restore failed (exit $LASTEXITCODE)." }

if (-not (dotnet tool list | Select-String -SimpleMatch 'dotnet-ef')) {
    $branch = (git branch --show-current 2>$null)
    throw ("dotnet-ef isn't in this project's tool list (dotnet-tools.json), so there is nothing to run the migrations with. " +
        "The manifest names an EF database, but the code here doesn't have the EF work. " +
        "You are on branch '$branch'; the EF work is probably on a different branch, or part of this folder was copied from one. " +
        "Run 'git status' to look for hand-copied files, then 'git switch' to the right branch (or 'git pull' if it was merged), and run this again.")
}

$env:ASPNETCORE_ENVIRONMENT = $Environment
$env:DOTNET_ENVIRONMENT = $Environment

foreach ($db in $efDbs) {
    $def = $db.Value
    if (-not $def.efContext -or -not $def.startupApp) { throw "_framework\deploy\app-manifest.json: databases.$($db.Name) has migrations but no efContext/startupApp." }
    $startup = Find-Project $manifest.apps.($def.startupApp).project
    $efProj  = if ($def.efProject) { Find-Project $def.efProject } else { $startup }
    $common  = @('--project', $efProj.FullName, '--startup-project', $startup.FullName, '--context', $def.efContext)

    # dotnet ef builds but never restores, so a fresh clone has no obj\project.assets.json yet (NETSDK1004).
    Write-Step "$($db.Name): restoring NuGet packages"
    foreach ($proj in @($startup, $efProj) | Select-Object -Property FullName -Unique) {
        dotnet restore $proj.FullName --nologo
        if ($LASTEXITCODE -ne 0) { throw "$($db.Name): dotnet restore failed for $($proj.FullName) (exit $LASTEXITCODE)." }
    }

    if ($PendingOnly) {
        Write-Step "$($db.Name): migrations ($Environment)"
        dotnet ef migrations list @common
    }
    else {
        Write-Step "$($db.Name): applying migrations ($Environment)"
        dotnet ef database update @common
    }
    if ($LASTEXITCODE -ne 0) {
        throw "$($db.Name): dotnet ef failed (exit $LASTEXITCODE). Read the red text above. Common causes: no connection string yet (run _framework\scripts\setup-secrets.ps1), the SQL Server isn't reachable from this PC, or your Windows login can't create databases there."
    }
    Write-Ok "$($db.Name) done"
}

Write-Host "`nDatabase step complete." -ForegroundColor Cyan
