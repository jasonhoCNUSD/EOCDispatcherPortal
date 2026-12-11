#Requires -Version 5.1
<#
.SYNOPSIS
    Step 5 of 5. Leaves the project in a state someone else can pick up, and tells you exactly what is left if it is not.

.DESCRIPTION
    Checks, and fixes what it safely can:
      - nothing is saved only on this computer (no unsaved changes, nothing unpushed)
      - the change is either merged into main, or parked on a pushed branch with an open pull request
      - the prompt log holds no passwords or keys
      - the plain-English release note (E2E-COVERAGE.md) and the test-environment plan are up to date
      - no stray release/ or hotfix/ branch holds work that main does not have
      - the instructions still match the code (it gives you the one sentence to ask Claude Code, and asks you to confirm)

    It ends in one of two states: CLEAN SLATE (everything is in main; the next person starts from main) or PARKED
    (work in progress is safely on GitHub in a pull request). Anything else is listed as what to do.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Wizard-Common.ps1')
$root = Get-ProjectRoot
Set-Location $root
$shell = Get-PwshExe

Write-Title 'Step 5 of 5: leave it ready for the next person'
Assert-ToolsReady '_framework\scripts\bootstrap-machine.ps1'
GitDo @('fetch', 'origin', '--tags', '--prune', '--quiet') | Out-Null

$todo = New-Object System.Collections.Generic.List[string]
$branch = Get-CurrentBranch
function Show-Check([bool]$Ok, [string]$Text, [string]$Fix) {
    if ($Ok) { Write-Host "    [x] $Text" -ForegroundColor Green }
    else { Write-Host "    [ ] $Text" -ForegroundColor Red; if ($Fix) { $todo.Add($Fix) } }
}

# ---- 1. nothing only on this computer ---------------------------------------------------------------------
Write-Step 'Is anything only on this computer?'
$dirty = Test-WorkingTreeDirty
Show-Check (-not $dirty) 'No unsaved changes' 'Save them: ask Claude Code to commit them, or run 4-Package-Project.ps1, which walks you through it.'
if ($branch -notin 'main', 'master' -and $branch) {
    $hasUpstream = GitOk @('rev-parse', '-q', '--verify', "refs/remotes/origin/$branch")
    $unpushed = 0; if ($hasUpstream) { $unpushed = [int](GitText @('rev-list', '--count', "origin/$branch..HEAD")) }
    Show-Check ($hasUpstream -and $unpushed -eq 0) "Branch '$branch' is on GitHub with all its commits" "Push it: git push -u origin $branch"
}
else {
    $ahead = [int](GitText @('rev-list', '--count', 'origin/main..main'))
    Show-Check ($ahead -eq 0) 'main on this computer matches GitHub' 'This computer''s main has commits GitHub does not. Ask Claude Code to move them onto a branch and open a pull request.'
}

# ---- 2. merged or parked -----------------------------------------------------------------------------------
Write-Step 'Is the work in main, or safely parked?'
$state = 'unknown'
if ($branch -in 'main', 'master') {
    $behind = [int](GitText @('rev-list', '--count', 'HEAD..origin/main'))
    Show-Check ($behind -eq 0) 'main is the latest' 'Update it: git pull'
    if ($behind -eq 0 -and -not $dirty) { $state = 'clean' }
}
else {
    $merged = GitOk @('merge-base', '--is-ancestor', 'HEAD', 'origin/main')
    if ($merged) { Show-Check $true "Branch '$branch' is already part of main"; $state = 'clean' }
    else {
        $pr = ''
        try { $pr = GhText @('pr', 'list', '--head', $branch, '--state', 'open', '--json', 'number', '--jq', '.[0].number') } catch { }
        Show-Check ([bool]$pr) "A pull request is open for '$branch'" 'Open one: gh pr create --fill   (or run 4-Package-Project.ps1)'
        if ($pr -and -not $dirty) { $state = 'parked'; Write-Host "        pull request #$pr is waiting to be merged (4-Package-Project.ps1 does it, with your yes)." -ForegroundColor DarkGray }
    }
}

# ---- 3. safety and notes -----------------------------------------------------------------------------------
Write-Step 'Prompt log, release notes and test-environment plan'
$pl = Join-Path $PSScriptRoot 'Test-PromptLogs.ps1'
if (Test-Path $pl) {
    & $shell -NoProfile -ExecutionPolicy Bypass -File $pl *> $null
    Show-Check ($LASTEXITCODE -eq 0) 'The prompt log holds no passwords or keys' 'Open the file named by: _framework\scripts\Test-PromptLogs.ps1 and replace each value with [REDACTED].'
}
$te = Join-Path $root '_framework\docs\TEST-ENVIRONMENT.md'
if (Test-Path $te) { Show-Check ((Get-Content $te -Raw) -match 'STATUS:\s*COMPLETE') 'The test-environment plan is complete' 'Ask Claude Code: "Interview me to complete _framework/docs/TEST-ENVIRONMENT.md."' }
$cov = Join-Path $root '_framework\docs\E2E-COVERAGE.md'
if (($branch -notin 'main', 'master') -and (Test-Path $cov) -and (GitOk @('rev-parse', '-q', '--verify', 'refs/remotes/origin/main'))) {
    $codeChanged = @((GitDo @('diff', '--name-only', 'origin/main...HEAD')) | Where-Object { $_ -notmatch '^(_framework/|\.claude/|docs/|README|CLAUDE\.md)' }).Count -gt 0
    $covChanged = @((GitDo @('diff', '--name-only', 'origin/main...HEAD', '--', '_framework/docs/E2E-COVERAGE.md'))).Count -gt 0
    Show-Check ((-not $codeChanged) -or $covChanged) 'The release note (E2E-COVERAGE.md) mentions this change' 'Add one plain-English line under "## Unreleased" in _framework\docs\E2E-COVERAGE.md for anything a user can see.'
}

# ---- 4. leftovers ------------------------------------------------------------------------------------------
Write-Step 'Any leftover work branches?'
$left = @()
foreach ($b in @(GitDo @('branch', '-r', '--no-merged', 'origin/main'))) { $n = $b.Trim(); if ($n -match '^origin/(release|hotfix)/') { $left += $n } }
Show-Check ($left.Count -eq 0) 'No release/ or hotfix/ branch holds work that main lacks' ("Finish or merge: " + ($left -join ', ') + "  (4-Package-Project.ps1, choice 4)")

# ---- 5. the instructions --------------------------------------------------------------------------------
Write-Step 'Do the instructions still match the code?'
Write-Host '    Ask Claude Code, in this project:' -ForegroundColor White
Write-Host '      "Check README.md, CLAUDE.md and _framework/docs against the code as it is now, and fix anything out of date or missing."' -ForegroundColor White
$docsOk = Read-YesNo '    Has that been done (or is nothing out of date)?' $false
Show-Check $docsOk 'The instructions were checked against the code' 'Ask Claude Code the sentence above, review what it changes, and commit it.'

# ---- result ------------------------------------------------------------------------------------------------
Write-Host ''
Write-Host ('=' * 64) -ForegroundColor Cyan
if ($todo.Count -eq 0 -and $state -eq 'clean') {
    Write-Host ' CLEAN SLATE: everything is in main. The next person starts from main.' -ForegroundColor Green
    Write-Host ('=' * 64) -ForegroundColor Cyan
    Write-Next 'whoever is next: run 2-Start-Project.ps1 from the project-template folder and pick this project.'
    exit 0
}
if ($todo.Count -eq 0 -and $state -eq 'parked') {
    Write-Host " PARKED: the work is safely on GitHub in a pull request ($branch)." -ForegroundColor Green
    Write-Host ' The next person picks it up with 2-Start-Project.ps1; the project is NOT closed out until the pull request is merged.' -ForegroundColor Green
    Write-Host ('=' * 64) -ForegroundColor Cyan
    exit 0
}
Write-Host ' NOT READY YET. Still to do:' -ForegroundColor Red
$i = 1; foreach ($t in $todo) { Write-Host ("   {0}. {1}" -f $i, $t) -ForegroundColor Yellow; $i++ }
Write-Host ('=' * 64) -ForegroundColor Cyan
Write-Next 'do those, then run this wizard again.'
exit 1
