#Requires -Version 5.1
<#
.SYNOPSIS
    Step 3 of 5. Checks that your change works and did not break anything that worked before. Safe to run any time.

.DESCRIPTION
    Runs, in order:
      1. the settings check (Test-AppSettings.ps1), so a mistake in a config file shows up now, not on a server
      2. every test layer, and the plain-English test report (New-TestReport.ps1), which compares this run with the
         last saved release record
      3. two housekeeping checks: the plain-English release note line (E2E-COVERAGE.md) and the test-environment plan
    and ends with one verdict: SAFE, or what to look at. The report opens in your browser.

    Run it before AND after a change: the "before" run is your baseline (2-Start-Project.ps1 already made one).
    A run on uncommitted code is marked UNOFFICIAL in the report. That is fine while you work; commit first and run
    again when you want the record to be exact (4-Package-Project.ps1 and the merge check need that).

.PARAMETER NoOpen
    Don't open the report in the browser.

.PARAMETER Embedded
    Used by 4-Package-Project.ps1: leave out the "Next:" hint.
#>
[CmdletBinding()]
param([switch]$NoOpen, [switch]$Embedded)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Wizard-Common.ps1')
$root = Get-ProjectRoot
Set-Location $root
Update-SessionPath
$shell = Get-PwshExe

Write-Title 'Step 3 of 5: test and check'
$problems = New-Object System.Collections.Generic.List[string]
$notes    = New-Object System.Collections.Generic.List[string]

# ---- 1. settings -------------------------------------------------------------------------------------------
Write-Step 'Checking the settings files'
& $shell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Test-AppSettings.ps1')
if ($LASTEXITCODE -ne 0) {
    Stop-Wizard 'a settings file breaks the configuration rules (red lines above).' 'fix it (ask Claude Code: "fix the settings errors"), then run this wizard again. _framework\docs\CONFIGURATION.md explains the rules.'
}
Write-Ok 'settings are fine.'

# ---- 2. tests and report -----------------------------------------------------------------------------------
Write-Step 'Running every test and writing the report (a few minutes)'
$reportArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'New-TestReport.ps1'))
if ($NoOpen) { $reportArgs += '-NoOpen' }
$lines = New-Object System.Collections.Generic.List[string]
& $shell @reportArgs 2>&1 | ForEach-Object { $t = "$_"; $lines.Add($t); Write-Host $t }
$reportExit = $LASTEXITCODE

$summary = $lines | Where-Object { $_ -match '^\d+/\d+ passed;' } | Select-Object -Last 1
$passed = 0; $total = 0; $new = 0; $regressed = 0; $removed = 0; $fixed = 0
if ($summary -match '^(\d+)/(\d+) passed; new=(\d+) removed=(\d+) regressed=(\d+) fixed=(\d+)') {
    $passed = [int]$Matches[1]; $total = [int]$Matches[2]; $new = [int]$Matches[3]
    $removed = [int]$Matches[4]; $regressed = [int]$Matches[5]; $fixed = [int]$Matches[6]
}
else { $problems.Add('The test run did not finish normally, so there is no result to trust. Read the red lines above.') }

if ($regressed -gt 0) { $problems.Add("$regressed check(s) passed before and FAIL now. The report lists them under 'Passed before, fails now'.") }
if ($total -gt 0 -and $passed -ne $total) { $problems.Add("only $passed of $total checks pass.") }
if ($removed -gt 0) { $notes.Add("$removed check(s) from the last saved run no longer exist. If you did not mean to remove them, ask Claude Code why.") }
if ($reportExit -ne 0 -and $problems.Count -eq 0) { $problems.Add('the report finished with an error. Read the lines above.') }

# ---- 3. housekeeping ---------------------------------------------------------------------------------------
Write-Step 'Housekeeping checks'
$branch = Get-CurrentBranch
if (Test-WorkingTreeDirty) { $notes.Add('You have uncommitted changes, so this report is marked UNOFFICIAL. Commit, then run this again for an exact record.') }
$hasOrigin = GitOk @('rev-parse', '-q', '--verify', 'refs/remotes/origin/main')
if ($hasOrigin -and $branch -notin 'main', 'master') {
    $changed = @((GitDo @('diff', '--name-only', 'origin/main...HEAD')) | Where-Object { $_ -notmatch '^(_framework/|\.claude/|docs/|README|CLAUDE\.md)' })
    $covChanged = @((GitDo @('diff', '--name-only', 'origin/main...HEAD', '--', '_framework/docs/E2E-COVERAGE.md'))).Count -gt 0
    if ($changed.Count -gt 0 -and -not $covChanged) {
        $notes.Add('The code changed but _framework\docs\E2E-COVERAGE.md has no new line under "## Unreleased". Add one plain-English sentence for anything a user can see.')
    }
}
$te = Join-Path $root '_framework\docs\TEST-ENVIRONMENT.md'
if ((Test-Path $te) -and ((Get-Content $te -Raw) -notmatch 'STATUS:\s*COMPLETE')) {
    $notes.Add('The test-environment plan is not finished (_framework\docs\TEST-ENVIRONMENT.md). Ask Claude Code: "Interview me to complete _framework/docs/TEST-ENVIRONMENT.md."')
}

# ---- verdict -----------------------------------------------------------------------------------------------
Write-Host ''
Write-Host ('=' * 64) -ForegroundColor Cyan
if ($problems.Count -eq 0) {
    if ($total -eq 0) { Write-Host ' NOTHING BROKEN, but there are no checks yet. Ask Claude Code to write tests with the code (normal for a brand-new project).' -ForegroundColor Yellow }
    else { Write-Host " SAFE: all $total checks pass and nothing that worked before is broken." -ForegroundColor Green }
    if ($new -gt 0) { Write-Host " $new new check(s) cover your change." -ForegroundColor Green }
    if ($fixed -gt 0) { Write-Host " $fixed check(s) that used to fail now pass." -ForegroundColor Green }
}
else {
    Write-Host ' NOT YET: something needs attention.' -ForegroundColor Red
    foreach ($p in $problems) { Write-Host "   - $p" -ForegroundColor Red }
}
foreach ($n in $notes) { Write-Host "   * $n" -ForegroundColor Yellow }
Write-Host ('=' * 64) -ForegroundColor Cyan
Write-Host 'The full report is _framework\test-reports\latest.html. How to read it: _framework\docs\TEST-REPORT-GUIDE.md'

if ($problems.Count -gt 0) { if (-not $Embedded) { Write-Next 'ask Claude Code to fix what is listed (give it the report), then run this wizard again.' }; exit 1 }
if ($Embedded) { exit 0 }
Write-Next 'happy with the change? Run .\_framework\scripts\4-Package-Project.ps1 to get it into main and package it, or .\_framework\scripts\5-Finish-Project.ps1 to hand it off.'
exit 0
