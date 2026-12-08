<#
.SYNOPSIS
    Restores, builds, and runs all three test layers (unit/integration/E2E) and prints a
    pass/fail summary - the scripted version of "did I set this up correctly?"

.DESCRIPTION
    Part of EOCDispatcherPortal's onboarding scripts (see _framework/docs/GETTING-STARTED.md at the repo root).
    Run this from a freshly cloned repo, after _framework\scripts\bootstrap-machine.ps1.

    Important: this should need no real secrets if the test suite follows the standard pattern
    (unit tests mock everything; integration tests substitute a test auth handler for real OIDC;
    E2E tests run against an in-process host, not real external dependencies). A green run here
    proves your machine is set up correctly - it does not prove the live app can reach real
    external systems, which needs _framework\scripts\setup-secrets.ps1 and is a separate, later step.

    Exits non-zero if any layer fails, so this is also usable as a CI pre-flight check.

.PARAMETER Report
    Instead of running the three test layers one after another, run New-TestReport.ps1, which runs the same three
    layers and writes the plain-English report (_framework\test-reports\latest.html, opened in the browser). Setup.ps1
    uses this, so a new person finishes setup with their baseline report in front of them.
#>
[CmdletBinding()]
param([switch]$Report)

$ErrorActionPreference = 'Stop'
$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..\..")
Set-Location $repoRoot

function Write-Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }

$solution = "EOCDispatcherPortal.slnx"
if (-not (Test-Path $solution)) {
    throw "$solution not found in $repoRoot - run this script from inside the cloned repo, or update the `$solution` variable in this script if the solution file was renamed."
}

$results = [ordered]@{}

function Run-Step {
    param([string]$Name, [scriptblock]$Action)
    Write-Step $Name
    & $Action
    $results[$Name] = ($LASTEXITCODE -eq 0)
    if ($LASTEXITCODE -ne 0) {
        Write-Host "    FAILED (exit $LASTEXITCODE)" -ForegroundColor Red
    }
    else {
        Write-Host "    passed" -ForegroundColor Green
    }
}

# Activate the tracked pre-push test gate for this clone (_framework/githooks/, not .git/hooks - see
# that file's own header comment for why).
git config core.hooksPath _framework/githooks

# Informational only: is the framework (project-template) newer than this project's copy of its files?
# _framework/FRAMEWORK-VERSION records the commit this project was last synced with. In Claude Code, /framework-sync
# brings the project up to date and checks it for gaps. Never fails the run.
function Show-FrameworkStatus {
    $stampPath = Join-Path $repoRoot '_framework/FRAMEWORK-VERSION'
    if (-not (Test-Path $stampPath)) {
        Write-Host "`nNote: this project has no _framework/FRAMEWORK-VERSION file, so it has never been synced with the framework. In Claude Code, type /framework-sync." -ForegroundColor Yellow
        return
    }
    $recorded = $null
    foreach ($line in Get-Content $stampPath) { if ($line -match '^project-template:\s*(\S+)') { $recorded = $Matches[1] } }
    $templateFolder = Join-Path (Split-Path $repoRoot -Parent) 'project-template'
    if (-not $recorded -or $recorded -eq 'unknown' -or -not (Test-Path (Join-Path $templateFolder '.git'))) { return }
    # Windows PowerShell 5.1: a native command's stderr becomes a terminating error under
    # ErrorActionPreference 'Stop', so relax it for these git calls.
    $saved = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & git -C $templateFolder fetch --quiet 2>&1 | Out-Null
        $count = & git -C $templateFolder rev-list --count "$recorded..@{u}" 2>&1
        if ($LASTEXITCODE -ne 0) { $count = & git -C $templateFolder rev-list --count "$recorded..HEAD" 2>&1 }
        if ($LASTEXITCODE -eq 0 -and [int]$count -gt 0) {
            Write-Host "`nNote: the framework has $count newer change(s) than this project's copy (synced with $recorded). In Claude Code, type /framework-sync to bring it up to date and check for gaps." -ForegroundColor Yellow
        }
    }
    catch { }
    finally { $ErrorActionPreference = $saved }
}
Show-FrameworkStatus

# Informational only: the GitHub CLI (gh) opens pull requests from the terminal. bootstrap-machine.ps1 installs it
# and signs you in. Never fails the run.
function Show-GitHubCliStatus {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        Write-Host "`nNote: the GitHub CLI (gh) is not installed or not on this window's PATH. Run _framework\scripts\bootstrap-machine.ps1 (or open a new terminal if it was just installed)." -ForegroundColor Yellow
        return
    }
    $saved = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $null = & gh auth status --hostname github.com 2>&1
        if ($LASTEXITCODE -ne 0) { Write-Host "`nNote: the GitHub CLI is installed but not signed in. Run: gh auth login" -ForegroundColor Yellow }
    }
    catch { }
    finally { $ErrorActionPreference = $saved }
}
Show-GitHubCliStatus

Run-Step "Restore" { dotnet restore $solution --nologo }
Run-Step "Build"   { dotnet build   $solution --nologo --no-restore }
if ($Report) {
    # The report runs the unit, integration and E2E layers itself, then writes and opens the baseline report.
    Run-Step "Test report: unit, integration and E2E checks (your baseline)" {
        $shell = if (Get-Command pwsh -ErrorAction SilentlyContinue) { 'pwsh' } else { 'powershell' }
        & $shell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'New-TestReport.ps1')
    }
}
else {
Run-Step "Unit tests"        { dotnet test "EOCDispatcherPortal.UnitTests"        --nologo }
Run-Step "Integration tests" { dotnet test "EOCDispatcherPortal.IntegrationTests" --nologo }

# If this project's E2E tests launch a browser via a Playwright "channel" (e.g.
# Channel = "msedge", using the system's already-installed Microsoft Edge) rather than a
# Playwright-managed binary, no browser download/install step is needed at all - delete this
# whole block. If they instead use a Playwright-managed browser (chromium/firefox/webkit),
# keep a block like this one, and see TroysToolbelt's verify-setup.ps1 history for the CNUSD
# TLS-proxy workaround a bare (non-channel) Playwright browser download needs on this network.
Write-Step "Checking how this project's E2E tests launch a browser"
Write-Host "    See this project's E2E test setup - if it uses a Playwright channel (e.g. system Edge)," -ForegroundColor Yellow
Write-Host "    no action is needed here. If it uses a Playwright-managed browser, add an install step." -ForegroundColor Yellow

Run-Step "E2E tests" { dotnet test "EOCDispatcherPortal.E2E" --nologo }
}

# --- Summary -------------------------------------------------------------------------------
Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host " Validation summary" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
$allPassed = $true
foreach ($key in $results.Keys) {
    $ok = $results[$key]
    if (-not $ok) { $allPassed = $false }
    $icon = if ($ok) { "[PASS]" } else { "[FAIL]" }
    $color = if ($ok) { "Green" } else { "Red" }
    Write-Host "  $icon  $key" -ForegroundColor $color
}
Write-Host "========================================" -ForegroundColor Cyan

if ($allPassed) {
    Write-Host "`nAll layers passed. Your machine is set up correctly." -ForegroundColor Green
    if ($Report) {
        Write-Host "`nYOUR BASELINE REPORT is open in your browser (_framework\test-reports\latest.html)." -ForegroundColor Green
        Write-Host "It compares the checks that just ran on this computer with the last saved release record." -ForegroundColor Green
        Write-Host "Everything should read UNCHANGED and green: that means this code is what was last released, and every check still passes." -ForegroundColor Green
        Write-Host "If anything is red or marked changed before you have changed anything, stop and tell the project owner." -ForegroundColor Green
        Write-Host "After you ask Claude Code for a change, run it again and compare. Guide: _framework\docs\TEST-REPORT-GUIDE.md" -ForegroundColor Green
    }
    else {
        Write-Host "Next: pwsh _framework\scripts\New-TestReport.ps1  - the plain-English baseline report (_framework\test-reports\latest.html)." -ForegroundColor Green
    }
    exit 0
}
else {
    Write-Host "`nOne or more layers failed - see output above. Do not treat this as 'working' until every layer is green." -ForegroundColor Red
    exit 1
}
