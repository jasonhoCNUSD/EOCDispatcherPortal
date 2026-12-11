<#
.SYNOPSIS
    One command to take a brand-new developer PC from a fresh clone to a running site.
    Safe to re-run: every step checks whether it is already done.

.DESCRIPTION
    Part of EOCDispatcherPortal's onboarding scripts (see _framework/docs/ADVANCED.md). It runs the
    individual scripts in order, and stops at the first one that fails, saying which:

      1. bootstrap-machine.ps1   installs Git, the GitHub CLI (and signs you in), the .NET SDK, VS Code and its extensions; clones the framework repos
      2. setup-secrets.ps1       asks for this PC's own values (such as your SQL Server) and any secrets
      3. Update-Database.ps1     creates your development database if it doesn't exist, then applies the
                                 EF migrations (says so and does nothing if the app has no database)
      4. verify-setup.ps1 -Report  restores, builds, runs the unit, integration and E2E tests and opens your
                                 BASELINE test report (see _framework/docs/TEST-REPORT-GUIDE.md)
      5. starts the site, checks it answers, and shows you the address

    Each of those scripts still works on its own for anyone who wants to run a single step.

    Run it in your own terminal (it asks questions), after cloning this repo into C:\CNUSDCode.
    Never run it on the shared Test, Staging or Production servers: they take the release package instead.

.PARAMETER SkipTests
    Build only; skip the three test layers (faster, but proves less).

.PARAMETER NoRun
    Don't start the site at the end.

.PARAMETER Stop
    Start the site, check it answers, then stop it again instead of leaving it running.
#>
param(
    [switch]$SkipTests,
    [switch]$NoRun,
    [switch]$Stop
)

$ErrorActionPreference = 'Stop'
$repoRoot = Resolve-Path (Join-Path $PSScriptRoot '..\..')
Set-Location $repoRoot

function Write-Step($msg) { Write-Host "`n==== $msg" -ForegroundColor Cyan }
function Write-Ok($msg)   { Write-Host "    OK: $msg" -ForegroundColor Green }

function Update-SessionPath {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

$results = [ordered]@{}
$runCommand = 'dotnet run --project EOCDispatcherPortal.Web'
function Invoke-SetupStep {
    param([string]$Name, [scriptblock]$Action)
    Write-Step $Name
    $global:LASTEXITCODE = 0
    try {
        & $Action
        $ok = ($LASTEXITCODE -eq 0)
    }
    catch {
        Write-Host "    $($_.Exception.Message)" -ForegroundColor Red
        $ok = $false
    }
    $results[$Name] = $ok
    if (-not $ok) {
        Write-Host "`nSetup stopped at: $Name" -ForegroundColor Red
        Write-Host "Fix what is shown above, then run .\_framework\scripts\Setup.ps1 again (it skips what is already done)." -ForegroundColor Red
        Write-Host "_framework/docs/TROUBLESHOOTING.md lists common errors." -ForegroundColor Red
        exit 1
    }
}

if (-not (Test-Path (Join-Path $repoRoot '_framework\deploy\app-manifest.json'))) {
    throw "_framework\deploy\app-manifest.json not found in $repoRoot. Run this from inside the cloned project."
}

Invoke-SetupStep '1 of 5  Install tools' {
    & (Join-Path $PSScriptRoot 'bootstrap-machine.ps1') -SkipLocalSettings
    Update-SessionPath
    if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
        throw "dotnet is not available in this window yet (the SDK was just installed). Close this terminal, open a new one, and run .\_framework\scripts\Setup.ps1 again."
    }
}

Invoke-SetupStep '2 of 5  This PC''s settings and secrets' {
    & (Join-Path $PSScriptRoot 'setup-secrets.ps1')
}

Invoke-SetupStep '3 of 5  Development database' {
    & (Join-Path $PSScriptRoot 'Update-Database.ps1')
}

if ($SkipTests) {
    Invoke-SetupStep '4 of 5  Build (tests skipped)' {
        $sln = Get-ChildItem $repoRoot -Filter '*.slnx' | Select-Object -First 1
        if (-not $sln) { $sln = Get-ChildItem $repoRoot -Filter '*.sln' | Select-Object -First 1 }
        if (-not $sln) { throw 'No solution file found at the repo root.' }
        dotnet build $sln.FullName --nologo
    }
}
else {
    Invoke-SetupStep '4 of 5  Build, run all tests and write your baseline test report' {
        & (Join-Path $PSScriptRoot 'verify-setup.ps1') -Report
    }
}

if (-not $NoRun) {
    Invoke-SetupStep '5 of 5  Run the site' {
        $manifest = Get-Content (Join-Path $repoRoot '_framework\deploy\app-manifest.json') -Raw | ConvertFrom-Json
        $app = @($manifest.apps.PSObject.Properties)[0].Value
        $csproj = Get-ChildItem $repoRoot -Recurse -Filter "$($app.project).csproj" |
            Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' } | Select-Object -First 1
        if (-not $csproj) { throw "Project '$($app.project)' (from _framework\deploy\app-manifest.json) not found." }
        $script:runCommand = "dotnet run --project $($csproj.Directory.Name)"
        $healthPath = if ($app.healthPath) { $app.healthPath } else { '/health' }

        $log = Join-Path ([IO.Path]::GetTempPath()) ("setup-run-" + [guid]::NewGuid().ToString('N') + '.log')
        $env:ASPNETCORE_ENVIRONMENT = 'Development'
        New-Item "$log.in" -ItemType File -Force | Out-Null   # empty stdin, so the site cannot take your keystrokes
        $proc = Start-Process dotnet -ArgumentList @('run', '--no-build', '--project', "`"$($csproj.FullName)`"") `
            -RedirectStandardInput "$log.in" -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru -WindowStyle Hidden
        $keepRunning = $false
        try {
            $url = $null
            for ($i = 0; $i -lt 90 -and -not $url; $i++) {
                Start-Sleep -Seconds 1
                if ($proc.HasExited) { break }
                if (Test-Path $log) {
                    $m = Select-String -Path $log -Pattern 'Now listening on:\s*(http\S+)' | Select-Object -First 1
                    if ($m) { $url = $m.Matches[0].Groups[1].Value }
                }
            }
            if (-not $url) {
                $tail = (Get-Content $log, "$log.err" -ErrorAction SilentlyContinue | Select-Object -Last 15) -join "`n"
                throw "The site did not start. Last output:`n$tail"
            }
            $answered = $false
            for ($i = 0; $i -lt 30 -and -not $answered; $i++) {
                try { $answered = (Invoke-WebRequest -Uri ($url.TrimEnd('/') + $healthPath) -UseBasicParsing -TimeoutSec 5).StatusCode -eq 200 }
                catch { Start-Sleep -Seconds 1 }
            }
            if (-not $answered) { throw "The site started at $url but $healthPath did not answer OK. Run 'dotnet run --project $($csproj.Name)' and read the errors." }
            Write-Ok "The site is running and answering at $url"

            if (-not $Stop) {
                Start-Process $url
                Write-Host "`nSetup complete. The site is open in your browser: $url" -ForegroundColor Green
                Write-Host "Leave this window open while you look around. Press any key here to stop the site." -ForegroundColor Green
                try {
                    while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }   # ignore keys pressed earlier
                    while (-not $proc.HasExited) {
                        if ([Console]::KeyAvailable) { [void][Console]::ReadKey($true); break }
                        Start-Sleep -Milliseconds 300
                    }
                }
                catch { [void](Read-Host 'Press Enter to stop the site') }   # no real console (input redirected)
            }
        }
        finally {
            if ($proc -and -not $proc.HasExited) { & taskkill /PID $proc.Id /T /F 2>&1 | Out-Null }
            Remove-Item $log, "$log.err", "$log.in" -ErrorAction SilentlyContinue
        }
        $global:LASTEXITCODE = 0
    }
}

# Remember that this computer has been set up, so 2-Start-Project.ps1 does not repeat it. Lives inside .git, so it is never committed.
$marker = Join-Path $repoRoot '.gitramework-setup.json'
if (Test-Path (Join-Path $repoRoot '.git')) {
    @{ date = (Get-Date).ToString('s'); tests = (-not $SkipTests); user = $env:USERNAME } | ConvertTo-Json | Set-Content $marker -Encoding ASCII
}

# Remember that this computer has been set up, so 2-Start-Project.ps1 does not repeat it. Lives inside .git, so it is never committed.
if (Test-Path (Join-Path $repoRoot '.git')) {
    @{ date = (Get-Date).ToString('s'); tests = (-not $SkipTests); user = $env:USERNAME } | ConvertTo-Json | Set-Content (Join-Path $repoRoot '.git\framework-setup.json') -Encoding ASCII
}

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host " Setup summary" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
foreach ($key in $results.Keys) { Write-Host "  [PASS]  $key" -ForegroundColor Green }
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "`nThis computer is ready."
Write-Host "To run the site again later, open PowerShell and type:"
Write-Host "    cd $repoRoot" -ForegroundColor Yellow
Write-Host "    $runCommand" -ForegroundColor Yellow
Write-Host "Then open the address it prints (usually http://localhost:5183). Press Ctrl+C in that window to stop the site."
Write-Host "To make a change, open this folder in VS Code and describe it to Claude Code (README.md, 'Make a change')."
if (-not $SkipTests) {
    Write-Host "Your baseline test report is _framework\test-reports\latest.html. After each change, run the report again and compare (_framework\docs\TEST-REPORT-GUIDE.md)."
}
