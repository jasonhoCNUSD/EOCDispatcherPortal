#Requires -Version 5.1
<#
.SYNOPSIS
    Builds a self-contained release package (a folder and a .zip) for this project, on the Test /
    build server, containing everything a target server needs - so production needs no internet,
    Git, SDK, winget, or PowerShell Gallery access.

.DESCRIPTION
    Run from the project's clone on a machine prepared by Initialize-IisBuildServer.ps1:
        cd C:\CNUSDCode\<Project>
        .\_framework\deploy\New-ReleasePackage.ps1                  # version = the release tag on HEAD (e.g. v1.4.0)

    Steps:
      0. Reports any environment in _framework\deploy\app-manifest.json that still has __PLACEHOLDERS__ (host names, accounts).
         At a keyboard you can continue anyway or open the file in Notepad to fill them in; edits are then saved
         with the release in step 1.
      1. Needs the code saved in Git (a package must match a commit exactly). If it is not, and you are at a
         keyboard, it shows what changed and offers to save it, to make a branch if you are on main, to give it
         a version name (tag), and, at the end, to push it to GitHub: each step explained and confirmed first.
      2. Runs the unit and integration tests (E2E runs later, against the Test deployment)
      3. dotnet publish for every app in _framework\deploy\app-manifest.json
      4. For each database with migrations: a self-contained migration runner (efbundle.exe) AND
         the same changes as an idempotent SQL script a DBA can review and run; the script is then
         run twice against a scratch LocalDB database exactly as the installer runs it (a failure stops the build)
      5. Copies in the ASP.NET Core Hosting Bundle installer - the exact version installed on THIS
         server, i.e. the version the release was tested with - verified by hash and signature
      6. Adds the manifest, Install-Release.ps1 (and the optional Run-Check.bat / Run-Install.bat shortcuts),
         INSTALL-RUNBOOK.md, release notes (newest _framework/docs/E2E-COVERAGE.md section),
         release.json (what/when/who/tests), and SHA256SUMS.txt for every file
      7. Zips it

    Output: C:\CNUSDCode\Releases\<Name>\<Name>-<version>\ and <Name>-<version>.zip
            (at a keyboard the folder opens in Explorer with the zip selected; -NoPrompt keeps it closed)
    Next:   install it on Test with that folder's Install-Release.ps1 -Environment Test, run the
            E2E tests, then copy the SAME zip to Staging, then Production (each: -CheckOnly first).

.PARAMETER Version
    Override the version (default: release tag on HEAD, else 0.0.0-dev.<commit>).

.PARAMETER SkipTests
    Package without running tests. Recorded in the package; Install-Release warns loudly on Production.

.PARAMETER NoPrompt
    Never ask questions or change anything in Git: stop with a message instead (for automation).

.PARAMETER AllowDirty
    Package uncommitted changes (throwaway test packages only; the version gets a -dirty suffix).

.PARAMETER NoHostingBundle
    Leave the Hosting Bundle installer out (when the server team manages it).

.PARAMETER SkipScriptCheck
    Do not run each generated database script against a scratch LocalDB database (step 4). Recorded in the package.
#>
[CmdletBinding()]
param(
    [string]$RepoPath,
    [string]$Version,
    [string]$OutputRoot = 'C:\CNUSDCode\Releases',
    [switch]$SkipTests,
    [switch]$AllowDirty,
    [switch]$NoPrompt,
    [switch]$NoHostingBundle,
    [switch]$SkipScriptCheck
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$DotNetIndexUrl = 'https://builds.dotnet.microsoft.com/dotnet/release-metadata/releases-index.json'

function Write-Step([string]$m) { Write-Host "`n==> $m" -ForegroundColor Cyan }
function Write-Info([string]$m) { Write-Host "    $m" }
function Write-Ok([string]$m)   { Write-Host "    OK: $m" -ForegroundColor Green }
function Write-Warn([string]$m) { Write-Host "    WARNING: $m" -ForegroundColor Yellow }

function Invoke-Checked([string]$What, [scriptblock]$Command) {
    & $Command
    if ($LASTEXITCODE -ne 0) { throw "$What failed (exit $LASTEXITCODE)." }
}

function Get-Props($Object) { if ($null -eq $Object) { return @() }; return @($Object.PSObject.Properties) }

function ConvertTo-Version([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $core = (($Text.Trim() -replace '^v', '') -split '[-+\s]')[0]
    $nums = @([regex]::Matches($core, '\d+') | ForEach-Object { $_.Value } | Select-Object -First 4)
    if ($nums.Count -eq 0) { return $null }
    if ($nums.Count -eq 1) { $nums += '0' }
    return [version]($nums -join '.')
}

function Find-Project([string]$Name) {
    $p = Get-ChildItem $RepoPath -Recurse -Filter "$Name.csproj" -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' } | Select-Object -First 1
    if (-not $p) { throw "Project '$Name' (from app-manifest.json) not found under $RepoPath." }
    return $p
}

function Get-InstalledHostingBundleVersions {
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    return @(Get-ItemProperty $keys -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match 'Windows Server Hosting' } |
        ForEach-Object { if ($_.DisplayName -match '(\d+\.\d+\.\d+)') { $Matches[1] } } | Select-Object -Unique)
}

function Get-AspNetCoreFramework([string]$PublishRoot) {
    # Which ASP.NET Core version the published app runs on, from its runtimeconfig.json.
    foreach ($rc in Get-ChildItem $PublishRoot -Recurse -Filter '*.runtimeconfig.json') {
        $opts = (Get-Content $rc.FullName -Raw | ConvertFrom-Json).runtimeOptions
        $fw = @(@($opts.frameworks) + @($opts.framework) | Where-Object { $_ -and $_.name -eq 'Microsoft.AspNetCore.App' })[0]
        if ($fw) { return $fw.version }
    }
    return $null
}

function Get-NewestReleaseNotes([string]$CoveragePath) {
    if (-not (Test-Path $CoveragePath)) { return $null }
    $m = [regex]::Match((Get-Content $CoveragePath -Raw), '(?ms)^## .*?(?=^## |\z)')
    if ($m.Success) { return $m.Value.Trim() }
    return $null
}

function Write-Checksums([string]$Root) {
    $sumsPath = Join-Path $Root 'SHA256SUMS.txt'
    $lines = foreach ($f in Get-ChildItem $Root -Recurse -File | Sort-Object FullName) {
        if ($f.FullName -eq $sumsPath) { continue }
        $rel = $f.FullName.Substring($Root.Length).TrimStart('\', '/')
        "$((Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash)  $rel"
    }
    Set-Content -Path $sumsPath -Value $lines -Encoding Ascii
    return @($lines).Count
}

# ---------------------------------------------------------------------------------------------------
# Guidance for people who are not developers: offer to save (commit), name (tag) and publish (push) the
# code, explaining each step. Every git action is confirmed first. -NoPrompt (or no console) skips all of it.
# ---------------------------------------------------------------------------------------------------
$script:Interactive = (-not $NoPrompt) -and [Environment]::UserInteractive -and -not [Console]::IsInputRedirected
$script:NewTag = $null

function Test-DatabaseScript([string]$ScriptPath, [string]$Label) {
    # Runs the generated idempotent script the way Install-Release.ps1 does (split on GO, one ExecuteNonQuery per
    # batch) against a throwaway LocalDB database, twice. SQL Server compiles a whole batch before running it, so a
    # migration that works with `dotnet ef database update` can still fail here (e.g. "Invalid column name" for a
    # column added earlier in the same batch). Returns 'passed', or 'skipped: <why>' when no scratch server is
    # available (the problem is then NOT caught); throws when the script itself fails.
    $server = '(localdb)\MSSQLLocalDB'
    $localDb = Get-Command sqllocaldb -ErrorAction SilentlyContinue
    if (-not $localDb) { return 'skipped: SQL Server LocalDB is not installed on this machine' }
    try {
        & sqllocaldb start MSSQLLocalDB 2>&1 | Out-Null
        $scratch = 'PkgCheck_' + [guid]::NewGuid().ToString('N')
        $open = {
            param($db)
            $cn = New-Object System.Data.SqlClient.SqlConnection("Server=$server;Database=$db;Integrated Security=true;TrustServerCertificate=true;Connect Timeout=30")
            $cn.Open(); $cn
        }
        $run = {
            param($cn, $sql)
            $cmd = $cn.CreateCommand(); $cmd.CommandText = $sql; $cmd.CommandTimeout = 0
            [void]$cmd.ExecuteNonQuery()
        }
        $master = & $open 'master'
        & $run $master "CREATE DATABASE [$scratch]"
    }
    catch { return "skipped: could not use LocalDB ($($_.Exception.Message))" }
    try {
        $sql = [IO.File]::ReadAllText($ScriptPath)
        $batches = @([regex]::Split($sql, '^\s*GO\s*(?:--.*)?$', 'Multiline, IgnoreCase') | Where-Object { $_.Trim() })
        foreach ($pass in 1, 2) {
            $cn = & $open $scratch
            try {
                foreach ($batch in $batches) {
                    try { & $run $cn $batch }
                    catch { throw "The database script for $Label failed on run $pass of 2 against a scratch database: $($_.Exception.Message)`r`nFix the migration (see 'Test every migration' in CLAUDE.md) before packaging." }
                }
            }
            finally { $cn.Close() }
        }
        return 'passed'
    }
    finally {
        try { & $run $master "ALTER DATABASE [$scratch] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$scratch]" } catch { Write-Warn "Could not drop scratch database $scratch on $server." }
        $master.Close()
    }
}

function Confirm-Step([string]$Question, [bool]$Default = $true) {
    $hint = if ($Default) { '[Y/n]' } else { '[y/N]' }
    $answer = (Read-Host "    $Question $hint").Trim()
    if (-not $answer) { return $Default }
    return $answer -match '^(y|yes)$'
}

function Read-Choice([string]$Prompt, [int]$Count, [int]$Default) {
    while ($true) {
        $answer = (Read-Host "    $Prompt [1-$Count, Enter for $Default]").Trim()
        if (-not $answer) { return $Default }
        $n = 0
        if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $Count) { return $n }
    }
}

function Get-CurrentBranch { return ((& git branch --show-current) | Out-String).Trim() }

function Invoke-GuidedCommit([string[]]$StatusLines) {
    $new = @(); $changed = @(); $deleted = @()
    foreach ($l in $StatusLines) {
        if ($l.Length -lt 4) { continue }
        $code = $l.Substring(0, 2); $file = $l.Substring(3).Trim('"')
        if ($code -eq '??') { $new += $file } elseif ($code -match 'D') { $deleted += $file } else { $changed += $file }
    }
    Write-Info "These changes are not saved in Git yet: $($changed.Count) changed, $($new.Count) new, $($deleted.Count) deleted."
    foreach ($group in @(@('Changed', $changed), @('New', $new), @('Deleted', $deleted))) {
        $files = @($group[1])
        foreach ($f in ($files | Select-Object -First 12)) { Write-Info ("  {0,-8} {1}" -f $group[0], $f) }
        if ($files.Count -gt 12) { Write-Info ("  {0,-8} ...and {1} more" -f $group[0], ($files.Count - 12)) }
    }
    Write-Info ''
    Write-Info 'A release package has to match one saved snapshot of the code (a "commit") exactly, so that anyone can'
    Write-Info 'later see precisely what was installed. Saving a commit keeps your changes safe on this computer; it does'
    Write-Info 'not send them anywhere and does not deploy anything.'

    $risky = @(($new + $changed) | Where-Object { $_ -match '\.(pfx|p12|pem|key)$|(^|[\\/])secrets\.json$|(^|[\\/])\.env$' })
    if ($risky) {
        throw "These files look like they could hold secrets, so they are NOT being saved automatically: $($risky -join ', '). Look at them, add them to .gitignore if they should not be in the project, then run this again."
    }

    $checker = Join-Path $RepoPath '_framework\scripts\Test-AppSettings.ps1'
    if (Test-Path $checker) {
        Write-Info ''
        Write-Info 'First, checking the settings files before anything is saved...'
        & $checker -Path $RepoPath
        if ($LASTEXITCODE -ne 0) { throw 'The configuration check failed (see above). Fix the appsettings files, then run this again. Nothing has been saved.' }
    }

    $branch = Get-CurrentBranch
    if (-not $branch) { throw 'Git is not on a branch right now (a detached HEAD), so changes cannot be saved safely. Ask the developer, or run: git switch main' }
    if ($branch -in 'main', 'master') {
        Write-Info ''
        Write-Info "You are on '$branch', which is protected on GitHub: changes cannot be pushed straight to it, they have to go"
        Write-Info 'through a pull request from another branch. A branch is a separate copy of the work, so main stays untouched.'
        $suggest = "release/$(Get-Date -Format 'yyyy-MM-dd')"
        if (@(& git branch --list $suggest)) { $suggest = "release/$(Get-Date -Format 'yyyy-MM-dd-HHmm')" }
        if (-not (Confirm-Step "Create a new branch called '$suggest' and save your changes there?")) {
            throw "Stopped. Nothing was saved. To do it yourself: git switch -c <a-branch-name>   then run this script again."
        }
        & git checkout -b $suggest
        if ($LASTEXITCODE -ne 0) { throw "Could not create the branch '$suggest'." }
        Write-Ok "Now on branch '$suggest'"
        $branch = $suggest
    }

    $who = ((& git config user.name) | Out-String).Trim(); $mail = ((& git config user.email) | Out-String).Trim()
    if (-not $who -or -not $mail) {
        throw 'Git does not know who you are yet, so it cannot save a commit. Run these two commands once (with your own name and email), then run this script again:  git config --global user.name "Your Name"   and   git config --global user.email "you@cnusd.k12.ca.us"'
    }

    Write-Info ''
    $default = 'Prepare release'
    $msg = (Read-Host "    Describe these changes in one line [Enter for: $default]").Trim()
    if (-not $msg) { $msg = $default }
    if (-not (Confirm-Step "Save all $($changed.Count + $new.Count + $deleted.Count) change(s) on branch '$branch' with that description?")) {
        throw 'Stopped. Nothing was saved.'
    }
    & git add -A
    if ($LASTEXITCODE -ne 0) { throw 'git add failed.' }
    & git commit -m $msg
    if ($LASTEXITCODE -ne 0) { throw 'git commit failed (see above).' }
    Write-Ok 'Changes saved'
}

function Get-VersionSuggestions {
    $finals = @(); $rcs = @()
    foreach ($t in @(& git tag --list 'v*')) {
        if ($t -match '^v(\d+)\.(\d+)\.(\d+)$') { $finals += [pscustomobject]@{ V = [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])" } }
        elseif ($t -match '^v(\d+)\.(\d+)\.(\d+)-rc(\d+)$') { $rcs += [pscustomobject]@{ V = [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])"; N = [int]$Matches[4] } }
    }
    $lastFinal = if ($finals) { ($finals | Sort-Object V -Descending)[0].V } else { [version]'0.0.0' }
    $open = @($rcs | Where-Object { $_.V -gt $lastFinal } | Sort-Object V, N -Descending)
    if ($open) { return [pscustomobject]@{ Rc = "v$($open[0].V)-rc$($open[0].N + 1)"; Final = "v$($open[0].V)"; Last = $(if ($finals) { "v$lastFinal" } else { 'none yet' }) } }
    $next = if ($finals -or $rcs) { [version]"$($lastFinal.Major).$($lastFinal.Minor).$($lastFinal.Build + 1)" } else { [version]'0.1.0' }
    return [pscustomobject]@{ Rc = "v$next-rc1"; Final = "v$next"; Last = $(if ($finals) { "v$lastFinal" } else { 'none yet' }) }
}

function Invoke-GuidedTag {
    $s = Get-VersionSuggestions
    Write-Info ''
    Write-Info 'This code has no version name yet. A version name (a "tag", like v0.1.0-rc1) is a permanent label on'
    Write-Info 'this exact saved snapshot, so the package, the installer logs and GitHub all say the same thing.'
    Write-Info "Latest final version so far: $($s.Last)."
    Write-Info "  1. Staging rehearsal      -> $($s.Rc)   (rc = release candidate: for trying it on Staging first)"
    Write-Info "  2. Final release          -> $($s.Final)   (what goes to Production; normally made from 'main' after a pull request)"
    Write-Info "  3. No version name        -> the package is labelled 0.0.0-dev.<commit>; fine for a throwaway try-out"
    $choice = Read-Choice 'Which is this?' 3 1
    if ($choice -eq 3) { return }
    $suggested = if ($choice -eq 1) { $s.Rc } else { $s.Final }
    if ($choice -eq 2 -and (Get-CurrentBranch) -notin 'main', 'master') {
        Write-Warn "You are not on 'main'. Final releases are normally tagged on main after the pull request is merged."
        if (-not (Confirm-Step 'Name it a final release here anyway?' $false)) { return }
    }
    while ($true) {
        $name = (Read-Host "    Version name [Enter for $suggested]").Trim()
        if (-not $name) { $name = $suggested }
        if ($name -notmatch '^v\d+\.\d+\.\d+(-rc\d+)?$') { Write-Warn 'Use the form v1.2.3 (final) or v1.2.3-rc1 (Staging rehearsal).'; continue }
        if (@(& git tag --list $name)) { Write-Warn "$name already exists. Pick another."; continue }
        break
    }
    if (-not (Confirm-Step "Label the current commit as ${name}?")) { return }
    & git tag -a $name -m $name
    if ($LASTEXITCODE -ne 0) { throw "Could not create the tag $name." }
    $script:NewTag = $name
    Write-Ok "Labelled this commit $name"
}

function Invoke-PushOffer {
    if (-not $script:Interactive) { return }
    $branch = Get-CurrentBranch
    if (-not $branch) { return }
    if (-not @(& git remote)) {
        Write-Info ''
        Write-Info 'Note: this project is not connected to a GitHub repository yet, so its code exists only on this computer.'
        Write-Info 'The project README (step 5, "publish it to GitHub") shows how to connect it.'
        return
    }
    $unpushed = -not @(& git branch -r --contains HEAD)
    if (-not $unpushed -and -not $script:NewTag) { return }
    Write-Step 'Share the code behind this package'
    Write-Info "The package is built from code that is only on this computer so far (branch '$branch'$(if ($script:NewTag) { ", version $($script:NewTag)" }))."
    Write-Info ''
    Write-Info 'What "yes" does: it copies your saved changes (and the version label) from this computer to GitHub. That backs'
    Write-Info 'them up, and lets reviewers, and whoever installs this package, see exactly which code is inside it.'
    Write-Info "It does NOT change 'main', it does NOT deploy anything, and the package you just built is not affected."
    Write-Info 'What "no" does: nothing. The package still works, but its code stays only on this computer until you run:'
    Write-Info "    git push -u origin $branch"
    if ($script:NewTag) { Write-Info "    git push origin $($script:NewTag)" }
    if (-not (Confirm-Step 'Push to GitHub now?' $false)) { return }
    & git push -u origin $branch
    if ($LASTEXITCODE -eq 0 -and $script:NewTag) { & git push origin $script:NewTag }
    if ($LASTEXITCODE -ne 0) {
        Write-Warn 'The push did not work (see git''s message above). The package is still fine. Common causes: not signed in to GitHub (run: gh auth login), no permission on this repository, or no network. Ask the developer, or run the push commands above again later.'
    }
    else { Write-Ok 'Pushed. Next step on GitHub: open a pull request for the branch.' }
}

# ---------------------------------------------------------------------------------------------------
if (-not $RepoPath) { $RepoPath = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path }
# Absolute, so they survive Push-Location below and the [IO.File] calls (which use the .NET cwd, not PowerShell's).
$RepoPath   = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($RepoPath)
$OutputRoot = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputRoot)
$manifestPath = Join-Path $RepoPath '_framework\deploy\app-manifest.json'
$installer    = Join-Path $RepoPath '_framework\deploy\Install-Release.ps1'
foreach ($f in $manifestPath, $installer) { if (-not (Test-Path $f)) { throw "$f not found - is this a project scaffolded from project-template?" } }

# The manifest's per-environment values (host names, accounts) start as __PLACEHOLDERS__. Install-Release refuses an
# environment until its placeholders are filled in, so say so now. At a keyboard, offer to open the file in Notepad.
# This runs before the "save changes" step on purpose: a manifest edited here is then saved with the rest of the
# release, because a package must match a commit exactly (the manifest is copied into the package).
$invalidJson = "_framework\deploy\app-manifest.json isn't valid JSON - usually a missing } or an extra comma. Open it in VS Code, which underlines the exact spot in red."
while ($true) {
    $manifest = $null
    $unset = [ordered]@{}
    try { $manifest = Get-Content $manifestPath -Raw | ConvertFrom-Json } catch { }
    if ($manifest) {
        foreach ($e in Get-Props $manifest.environments) {
            $ph = @([regex]::Matches(($e.Value | ConvertTo-Json -Depth 10), '__[A-Z0-9_]+__') | ForEach-Object { $_.Value } | Select-Object -Unique)
            if ($ph) { $unset[$e.Name] = $ph }
        }
        if ($unset.Count -eq 0) { break }
        foreach ($k in $unset.Keys) { Write-Warn "app-manifest.json environments.$k still has placeholders ($($unset[$k] -join ', ')); Install-Release will refuse $k until they're filled in." }
    }
    elseif (-not $script:Interactive) { throw $invalidJson }
    else { Write-Warn $invalidJson }
    if (-not $script:Interactive) { break }

    Write-Info ''
    Write-Info 'The values above are host names and account names, not secrets, so they belong in Git with the rest of the project.'
    Write-Info 'Anyone can build a package without them, but the installer will stop on any environment that still has placeholders.'
    if ($manifest) {
        Write-Info '  1. Continue anyway (for example, Production is not decided yet and this package is only for Test or Staging)'
        Write-Info '  2. Open _framework\deploy\app-manifest.json in Notepad to fill them in'
        $pick = Read-Choice 'Which?' 2 1
        if ($pick -eq 1) { break }
    }
    else { Write-Info 'The file has to be fixed before a package can be built.' }
    Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$manifestPath`""
    Read-Host '    Save the file, close Notepad, then press Enter to check it again' | Out-Null
}
$name = $manifest.name

$logDir = Join-Path $OutputRoot "$name\logs"
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
Start-Transcript -Path (Join-Path $logDir ("New-ReleasePackage-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')) | Out-Null
Push-Location $RepoPath
try {
    # --- 1. Source -----------------------------------------------------------------------------------
    Write-Step "1. Source ($RepoPath)"
    $commit = (& git rev-parse HEAD).Trim()
    $dirty  = @(& git status --porcelain)
    if ($dirty -and -not $AllowDirty) {
        if (-not $script:Interactive) {
            throw "There are uncommitted changes. A release package must match a commit exactly - commit (or stash) them first. Run this script in a normal PowerShell window (without -NoPrompt) and it will offer to do it for you. (-AllowDirty is for throwaway test packages.)"
        }
        Invoke-GuidedCommit $dirty
        $commit = (& git rev-parse HEAD).Trim()
        $dirty  = @(& git status --porcelain)
        if ($dirty) { throw 'Some changes are still unsaved after the commit. Run "git status" to see them.' }
    }
    if (-not $Version -and -not $dirty -and $script:Interactive -and -not @(& git tag --points-at HEAD | Where-Object { $_ -match '^v?\d+\.\d+\.\d+' })) {
        Invoke-GuidedTag
    }
    if (-not $Version) {
        $tags = @(& git tag --points-at HEAD | Where-Object { $_ -match '^v?\d+\.\d+\.\d+' })
        if ($tags) { $Version = $tags[0] }
        else {
            $Version = "0.0.0-dev.$($commit.Substring(0, 7))"
            Write-Warn "HEAD has no release tag (vX.Y.Z), so this is version $Version. Packages for Production should come from a release tag (POLICY.md section 2)."
        }
    }
    if ($dirty) { $Version += '-dirty' }
    $Version = $Version -replace '[^\w\.\-]', '-'
    Write-Ok "$name $Version from commit $($commit.Substring(0, 7))"

    # --- 1b. Configuration rules (_framework/docs/CONFIGURATION.md) -----------------------------------------------
    $checker = Join-Path $RepoPath '_framework\scripts\Test-AppSettings.ps1'
    if (Test-Path $checker) {
        Write-Step '1b. Configuration check'
        & $checker -Path $RepoPath
        if ($LASTEXITCODE -ne 0) { throw 'The configuration check failed (see above). Fix the appsettings files and commit before packaging.' }
    }
    else { Write-Warn '_framework\scripts\Test-AppSettings.ps1 not found - copy it in from project-template so packages are checked.' }

    # --- 2. Tests ------------------------------------------------------------------------------------
    $testResults = @()
    if ($SkipTests) { Write-Step '2. Tests'; Write-Warn 'Skipped (-SkipTests). This is recorded in the package.' }
    else {
        Write-Step '2. Unit and integration tests'
        $testProjects = @(Get-ChildItem $RepoPath -Recurse -Filter '*.csproj' |
            Where-Object { $_.BaseName -match '\.(UnitTests|IntegrationTests)$' -and $_.FullName -notmatch '[\\/](bin|obj)[\\/]' })
        if (-not $testProjects) { Write-Warn 'No *.UnitTests / *.IntegrationTests projects found.' }
        foreach ($tp in $testProjects) {
            Invoke-Checked "Tests in $($tp.BaseName)" { & dotnet test $tp.FullName -c Release --nologo }
            $testResults += [ordered]@{ project = $tp.BaseName; result = 'passed' }
            Write-Ok "$($tp.BaseName) passed"
        }
    }

    # --- 3. Publish ----------------------------------------------------------------------------------
    Write-Step '3. Publish'
    $stage = Join-Path (Join-Path $OutputRoot $name) "$name-$Version"
    if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
    New-Item -ItemType Directory -Path $stage | Out-Null
    foreach ($app in Get-Props $manifest.apps) {
        $csproj = Find-Project $app.Value.project
        $out = Join-Path $stage "app\$($app.Name)"
        Invoke-Checked "Publishing $($app.Name)" { & dotnet publish $csproj.FullName -c Release -o $out --nologo }
        Remove-Item (Join-Path $out 'appsettings.Development.json') -ErrorAction SilentlyContinue   # never ship dev config
        Write-Ok "$($app.Name) ($($app.Value.project))"
    }

    # --- 4. Database changes -------------------------------------------------------------------------
    $efDbs = @(Get-Props $manifest.databases | Where-Object { $_.Value.migrations })
    $scriptCheck = 'not applicable (no databases with migrations)'
    if ($efDbs) {
        Write-Step '4. Database changes'
        Invoke-Checked 'dotnet tool restore' { & dotnet tool restore }
        foreach ($db in $efDbs) {
            $def = $db.Value
            if (-not $def.efContext -or -not $def.startupApp) { throw "app-manifest.json: databases.$($db.Name) has migrations but no efContext/startupApp." }
            $startup = Find-Project $manifest.apps.($def.startupApp).project
            $efProj  = if ($def.efProject) { Find-Project $def.efProject } else { $startup }
            $outDir  = Join-Path $stage "db\$($db.Name)"
            New-Item -ItemType Directory -Force -Path $outDir | Out-Null
            $common = @('--project', $efProj.FullName, '--startup-project', $startup.FullName, '--context', $def.efContext, '--configuration', 'Release')
            Invoke-Checked "Migration bundle for $($db.Name)" {
                & dotnet ef migrations bundle @common --self-contained -r win-x64 --output (Join-Path $outDir 'efbundle.exe') --force }
            Invoke-Checked "Migration script for $($db.Name)" {
                & dotnet ef migrations script @common --idempotent --output (Join-Path $outDir "$($db.Name).sql") }
            Write-Ok "$($db.Name): efbundle.exe + $($db.Name).sql"
            if ($SkipScriptCheck) { $scriptCheck = "skipped: -SkipScriptCheck"; Write-Warn 'Database script check skipped (-SkipScriptCheck). This is recorded in the package.' }
            else {
                $scriptCheck = Test-DatabaseScript (Join-Path $outDir "$($db.Name).sql") $db.Name
                if ($scriptCheck -eq 'passed') { Write-Ok "$($db.Name).sql ran twice on a scratch database (the way the installer runs it)" }
                else { Write-Warn "$($db.Name).sql was NOT tried on a scratch database - $scriptCheck. A script error would only show up at install time." }
            }
        }
    }

    # --- 5. Hosting Bundle ---------------------------------------------------------------------------
    $hostingInfo = $null
    if (-not $NoHostingBundle) {
        Write-Step '5. ASP.NET Core Hosting Bundle (offline installer)'
        $fwVersion = Get-AspNetCoreFramework (Join-Path $stage 'app')
        if (-not $fwVersion) { throw 'No published app targets Microsoft.AspNetCore.App - cannot tell which Hosting Bundle to include.' }
        $channel = (($fwVersion -split '\.')[0..1]) -join '.'
        $tested  = @(Get-InstalledHostingBundleVersions | Where-Object { $_ -like "$channel.*" } |
            ForEach-Object { ConvertTo-Version $_ } | Sort-Object -Descending)[0]

        $entry = (Invoke-RestMethod -Uri $DotNetIndexUrl -UseBasicParsing).'releases-index' | Where-Object { $_.'channel-version' -eq $channel } | Select-Object -First 1
        if (-not $entry) { throw "No .NET release information for channel $channel." }
        $releases = Invoke-RestMethod -Uri $entry.'releases.json' -UseBasicParsing
        $rel = $null
        if ($tested) { $rel = $releases.releases | Where-Object { $_.'aspnetcore-runtime'.version -eq "$tested" } | Select-Object -First 1 }
        if ($rel) { Write-Info "This server runs Hosting Bundle $tested - packaging that exact version (what Test actually ran)." }
        else {
            $rel = $releases.releases | Where-Object { $_.'release-version' -eq $releases.'latest-release' } | Select-Object -First 1
            Write-Warn "This server has no $channel Hosting Bundle (or an unlisted one); packaging the latest, $($rel.'aspnetcore-runtime'.version), which was NOT what Test ran."
        }
        $hbVersion = $rel.'aspnetcore-runtime'.version
        $file = $rel.'aspnetcore-runtime'.files | Where-Object { $_.name -eq 'dotnet-hosting-win.exe' } | Select-Object -First 1
        $prereqs = Join-Path $stage 'prereqs'
        New-Item -ItemType Directory -Force -Path $prereqs | Out-Null
        $hbFile = "dotnet-hosting-$hbVersion-win.exe"
        $hbPath = Join-Path $prereqs $hbFile
        Invoke-WebRequest -Uri $file.url -OutFile $hbPath -UseBasicParsing
        if ((Get-FileHash $hbPath -Algorithm SHA512).Hash -ne $file.hash) { throw "SHA-512 mismatch on the downloaded Hosting Bundle - not packaging it." }
        $sig = Get-AuthenticodeSignature $hbPath
        if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') { throw "Hosting Bundle signature check failed ($($sig.Status))." }
        Write-Ok "$hbFile (hash and Microsoft signature verified)"
        $hostingInfo = [ordered]@{ channel = $channel; version = $hbVersion; file = $hbFile; matchesBuildServer = [bool]($tested -and "$tested" -eq $hbVersion) }
    }

    # --- 6. Manifest, installer, notes, metadata, checksums -----------------------------------------
    Write-Step '6. Package contents'
    Copy-Item $manifestPath, $installer -Destination $stage
    foreach ($bat in 'Run-Check.bat', 'Run-Install.bat') {                  # optional double-click shortcuts for the installer
        $batPath = Join-Path $RepoPath "_framework\deploy\$bat"
        if (Test-Path $batPath) { Copy-Item $batPath -Destination $stage }
    }
    if (Test-Path $checker) { Copy-Item $checker -Destination $stage }   # the installer re-checks the target environment
    $runbook = Join-Path $RepoPath '_framework\deploy\INSTALL-RUNBOOK.md'          # plain-English steps for whoever installs
    if (Test-Path $runbook) { Copy-Item $runbook -Destination $stage } else { Write-Warn '_framework\deploy\INSTALL-RUNBOOK.md not found - copy it in from project-template so the package explains how to install it.' }
    $notes = Get-NewestReleaseNotes (Join-Path $RepoPath '_framework/docs/E2E-COVERAGE.md')
    $notesText = "# $name $Version`r`n`r`n" + $(if ($notes) { $notes } else { '(No _framework/docs/E2E-COVERAGE.md section found.)' })
    Set-Content -Path (Join-Path $stage 'RELEASE-NOTES.md') -Value $notesText -Encoding UTF8
    $release = [ordered]@{
        name          = $name
        version       = $Version
        commit        = $commit
        builtAt       = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz')
        builtOn       = $env:COMPUTERNAME
        builtBy       = "$env:USERDOMAIN\$env:USERNAME"
        testsRun      = -not $SkipTests
        testResults   = $testResults
        e2e           = 'Run after installing this package on Test'
        hostingBundle = $hostingInfo
        databaseScriptCheck = $scriptCheck
    }
    $release | ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path $stage 'release.json') -Encoding UTF8
    $count = Write-Checksums $stage
    Write-Ok "$count files checksummed"

    # --- 7. Zip --------------------------------------------------------------------------------------
    Write-Step '7. Zip'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = "$stage.zip"
    if (Test-Path $zip) { Remove-Item $zip -Force }
    [IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
    Write-Ok "$zip ($([math]::Round((Get-Item $zip).Length / 1MB, 1)) MB)"

    Write-Host "`nPackage ready." -ForegroundColor Green
    Write-Host "  The same package goes to every server, in this order. Staging and Production only ever receive the zip."
    Write-Host "  1. Test        this server (the one that builds code). Run, then run the E2E tests:"
    Write-Host "                   $stage\Install-Release.ps1 -Environment Test"
    Write-Host "  2. Staging     copy $(Split-Path $zip -Leaf) to the Staging server, unzip it, open PowerShell as Administrator, then:"
    Write-Host "                   .\Install-Release.ps1 -Environment Staging -CheckOnly     (changes nothing: lists what is missing and who to ask)"
    Write-Host "                   .\Install-Release.ps1 -Environment Staging                (the real install)"
    Write-Host "  3. Production  the SAME zip, once Staging is happy, the same two commands with -Environment Production"
    Write-Host "  Whoever installs it: start with INSTALL-RUNBOOK.md inside the package."
    # At a keyboard, show the new package in Explorer with the zip selected (never when -NoPrompt or no console).
    if ($script:Interactive) {
        try { Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$zip`"" }
        catch { Write-Warn "Could not open Explorer: $($_.Exception.Message)" }
    }
    if (-not $dirty) { Invoke-PushOffer }
}
finally {
    Pop-Location
    Stop-Transcript | Out-Null
}
