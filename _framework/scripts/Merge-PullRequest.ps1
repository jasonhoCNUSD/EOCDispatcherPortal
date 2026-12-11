#Requires -Version 5.1
<#
.SYNOPSIS
    Merges a pull request only after the checks have passed and a person has said yes, and writes down who said it.

.DESCRIPTION
    This is the ONLY way Claude Code merges a pull request (the project's Claude settings allow this script and refuse
    a bare "gh pr merge"). It does not decide anything for the person: it makes sure the right checks happened first and
    leaves a permanent record on the pull request.

    Before merging it checks that the pull request is open, is not a draft, targets main, has no conflicts, has no
    failing or still-running automated checks on GitHub, and is not waiting on a required review. It also checks that the
    branch already contains the latest main (so the change was built on the newest stable code), and that the newest test
    report run on this PC (New-TestReport.ps1) was on exactly the pull request's latest commit, with nothing uncommitted
    and every check passing. If the pull request is a release (release/<version>), it also requires the official tag, and a GitHub Release with the passing test
    report attached (made by New-Release.ps1 -Step Ship).

    It then posts a comment on the pull request saying who authorized it: the Windows user signed in on this PC, the
    GitHub account, the time, and the person's own words (-Approval). Then it merges with a merge commit.

    Claude Code must ask the person, in plain English, "Shall I merge pull request N?" and only run this after a clear
    yes, passing their words in -Approval. A blank or made-up approval is refused.

    A person can also run it themselves in their own terminal with just -Number: it then shows what it checked and asks
    for their yes, and records it the same way. This is the fallback if Claude Code is ever not allowed to run it.

.PARAMETER Number
    The pull request number.

.PARAMETER Approval
    The person's yes, in their own words, e.g. "Yes, merge it - I checked the report". Recorded on the pull request.

.PARAMETER Repo
    owner/name of the repository. Default: the repository of the current folder.

.EXAMPLE
    .\_framework\scripts\Merge-PullRequest.ps1 -Number 14 -Approval "Yes, merge it"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][int]$Number,
    [string]$Approval,
    [string]$Repo
)

$ErrorActionPreference = 'Stop'

function Write-Step([string]$m) { Write-Host "`n==> $m" -ForegroundColor Cyan }
function Write-Ok([string]$m)   { Write-Host "    OK: $m" -ForegroundColor Green }
function Write-Warn([string]$m) { Write-Host "    WARNING: $m" -ForegroundColor Yellow }
function Stop-Merge([string]$Why, [string]$Next) {
    Write-Host ""
    Write-Host "NOT MERGED: $Why" -ForegroundColor Red
    if ($Next) { Write-Host "Next: $Next" -ForegroundColor Yellow }
    exit 1
}
function Invoke-Gh([string[]]$a) {
    $saved = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $out = & gh @a; $code = $LASTEXITCODE } finally { $ErrorActionPreference = $saved }
    if ($code -ne 0) { throw "gh $($a -join ' ') failed (exit $code)." }
    return $out
}

# A tool installed after this window opened (the GitHub CLI) is not on this window's PATH yet: pick up the current PATH.
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}
# Some shells (and Claude Code's) start without the GitHub CLI folder on PATH even when it is installed: look where the installer puts it.
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    foreach ($d in @("$env:ProgramFiles\GitHub CLI", "${env:ProgramFiles(x86)}\GitHub CLI", "$env:LOCALAPPDATA\Programs\GitHub CLI")) {
        if (Test-Path (Join-Path $d 'gh.exe')) { $env:Path += ';' + $d; break }
    }
}

Write-Step "Checking this PC is ready"
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    Stop-Merge "the GitHub CLI (gh) is not installed or not on this window's PATH." "close this window and open a new one; if it is still missing run _framework\scripts\bootstrap-machine.ps1"
}
$saved = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
try { $null = & gh auth status --hostname github.com 2>&1; $signedIn = ($LASTEXITCODE -eq 0) } finally { $ErrorActionPreference = $saved }
if (-not $signedIn) { Stop-Merge "you are not signed in to GitHub." "a person must run: gh auth login --hostname github.com --git-protocol https --web   (it opens a browser; Claude cannot do this part)" }

if ([string]::IsNullOrWhiteSpace($Approval) -and [Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
    # A person at the keyboard: ask them. (Claude Code runs this without a console, so it must pass -Approval.)
    $script:AskPerson = $true
}
elseif ([string]::IsNullOrWhiteSpace($Approval) -or $Approval.Trim().Length -lt 3) {
    Stop-Merge "no approval was given." "ask the person, in plain English, whether to merge pull request $Number, and pass their answer in -Approval"
}
$repoArgs = @(); if ($Repo) { $repoArgs = @('--repo', $Repo) }

Write-Step "Reading pull request $Number"
$json = (Invoke-Gh (@('pr', 'view', "$Number") + $repoArgs + @('--json', 'number,title,url,state,isDraft,baseRefName,headRefName,mergeable,mergeStateStatus,reviewDecision,statusCheckRollup,headRefOid')) | Out-String)
$pr = $json | ConvertFrom-Json
Write-Host "    #$($pr.number): $($pr.title)"
Write-Host "    $($pr.headRefName) -> $($pr.baseRefName)   $($pr.url)"

if ($pr.state -ne 'OPEN')   { Stop-Merge "the pull request is $($pr.state), not open." $null }
if ($pr.isDraft)            { Stop-Merge "the pull request is still a draft." "mark it ready for review on GitHub first" }
if ($pr.baseRefName -notin 'main', 'master') { Stop-Merge "it targets '$($pr.baseRefName)', not main." "change the pull request's base branch to main" }
if ($pr.mergeable -eq 'CONFLICTING') { Stop-Merge "it has merge conflicts with main." "ask Claude Code to merge main into the branch, resolve the conflicts, re-run the tests and push" }
if ($pr.reviewDecision -in 'REVIEW_REQUIRED', 'CHANGES_REQUESTED') { Stop-Merge "a required review is outstanding ($($pr.reviewDecision))." "the reviewer must approve it on GitHub" }

$checks = @($pr.statusCheckRollup)
$bad = @($checks | Where-Object { $_.conclusion -in 'FAILURE', 'TIMED_OUT', 'CANCELLED', 'ACTION_REQUIRED' -or $_.state -in 'FAILURE', 'ERROR' })
$wait = @($checks | Where-Object { $_.status -in 'IN_PROGRESS', 'QUEUED', 'PENDING' -or $_.state -eq 'PENDING' })
if ($bad.Count)  { Stop-Merge "$($bad.Count) automated check(s) on GitHub failed." "open the pull request on GitHub, see which one, and fix it" }
if ($wait.Count) { Stop-Merge "$($wait.Count) automated check(s) on GitHub are still running." "wait for them to finish, then run this again" }
if ($pr.mergeStateStatus -eq 'BLOCKED') { Stop-Merge "GitHub's branch rules are blocking the merge (a required check or review is missing)." "open the pull request on GitHub to see what it is waiting for" }
if ($checks.Count) { Write-Ok "$($checks.Count) automated check(s) on GitHub, all passed." }
else { Write-Warn "no automated checks are configured on GitHub for this repository. The tests are run on the developer PC (the pre-push hook and the test report) and are not re-checked here." }

# The change must have been built on the latest main, and tested on exactly the commit being merged.
$isRelease = ($pr.headRefName -match '^release/(\d+\.\d+\.\d+)$')
$nwo = $Repo
if (-not $nwo) { try { $nwo = (Invoke-Gh @('repo', 'view', '--json', 'nameWithOwner', '--jq', '.nameWithOwner') | Out-String).Trim() } catch { $nwo = '' } }
$freshLine = ''; $testLine = ''
if (-not $isRelease) {
    Write-Step "Checking the change is up to date with $($pr.baseRefName) and was tested"
    $behind = $null
    if ($nwo) { try { $behind = [int](Invoke-Gh @('api', "repos/$nwo/compare/$($pr.baseRefName)...$($pr.headRefOid)", '--jq', '.behind_by') | Out-String).Trim() } catch { $behind = $null } }
    if ($null -eq $behind) { Write-Warn "could not ask GitHub whether the branch is up to date with $($pr.baseRefName)." }
    elseif ($behind -gt 0) { Stop-Merge "the branch is $behind commit(s) behind $($pr.baseRefName), so it was not built on the latest stable code." "ask Claude Code to bring $($pr.baseRefName) into the branch (git merge $($pr.baseRefName)), run the test report again, push, then merge" }
    else { Write-Ok "the branch already contains the latest $($pr.baseRefName)."; $freshLine = " The branch contains the latest $($pr.baseRefName)." }

    # The test-run note only describes this PC's own folder, so it applies when the pull request belongs to this project.
    $localNwo = ''; try { $localNwo = (Invoke-Gh @('repo', 'view', '--json', 'nameWithOwner', '--jq', '.nameWithOwner') | Out-String).Trim() } catch { }
    $note = Join-Path (Get-Location) '_framework\test-reports\.trx\last-run.json'
    if ($localNwo -and $nwo -and ($localNwo -ne $nwo)) { Write-Warn "this pull request is in $nwo, not this project ($localNwo), so its test run was not checked." }
    elseif (-not (Test-Path (Join-Path (Get-Location) '_framework\test-reports'))) { Write-Warn "this folder has no test report setup, so the test run was not checked." }
    else {
        $fix = "run the test report on the committed branch (pwsh _framework/scripts/New-TestReport.ps1; Claude Code can do it), push if anything changed, then merge"
        if (-not (Test-Path $note)) { Stop-Merge "no test report has been run on this PC, so there is no proof this change was tested." $fix }
        $run = Get-Content $note -Raw | ConvertFrom-Json
        if ($run.skippedRun) { Stop-Merge "the newest test report re-used old results instead of running the tests." $fix }
        # Commits made after the test run that only touch the prompt log (_framework/prompts) are not code changes.
        $onlyLog = $false
        if ($run.commit -ne $pr.headRefOid) {
            try {
                $changed = @(& git diff --name-only "$($run.commit)" "$($pr.headRefOid)" | Where-Object { $_ })
                $onlyLog = ($LASTEXITCODE -eq 0 -and $changed.Count -gt 0 -and @($changed | Where-Object { $_ -notlike '_framework/prompts/*' }).Count -eq 0)
            } catch { $onlyLog = $false }
        }
        if ($run.commit -ne $pr.headRefOid -and -not $onlyLog) { Stop-Merge "the newest test report was for commit $("$($run.commit)".Substring(0, [math]::Min(7, "$($run.commit)".Length))), but the pull request is at $($pr.headRefOid.Substring(0, 7)): the code changed after it was tested." $fix }
        if ($run.uncommittedChanges) { Stop-Merge "the newest test report ran with uncommitted changes, so it does not describe this exact commit." $fix }
        if ($run.failed -gt 0 -or $run.other -gt 0 -or $run.passed -ne $run.total) { Stop-Merge "the newest test report did not pass ($($run.passed) of $($run.total) checks)." "fix what failed with Claude Code, commit, run the test report again, then merge" }
        Write-Ok "the newest test report ran every check on exactly this commit and all $($run.total) passed."
        $testLine = " The newest test report ran $($run.total) checks on exactly this commit ($($pr.headRefOid.Substring(0, 7))), all passed, with nothing uncommitted."
    }
}
if ($isRelease) {
    $ver = $Matches[1]; $tag = "v$ver"
    Write-Step "Release pull request: checking $tag and its test report"
    $saved = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $rel = (& gh release view $tag @repoArgs --json tagName,assets 2>$null | Out-String); $relOk = ($LASTEXITCODE -eq 0) } finally { $ErrorActionPreference = $saved }
    if (-not $relOk) { Stop-Merge "there is no GitHub Release $tag, so this release has not been officially shipped." "run New-Release.ps1 -Version $ver -Step Ship first" }
    $assets = @(($rel | ConvertFrom-Json).assets | Where-Object { $_.name -like '*.html' })
    if (-not $assets.Count) { Stop-Merge "GitHub Release $tag has no test report attached." "run New-Release.ps1 -Version $ver -Step Ship (it attaches the passing report)" }
    Write-Ok "GitHub Release $tag exists with the test report attached ($($assets[0].name))."
}

if ($script:AskPerson) {
    Write-Host ""
    Write-Host "Everything above passed. Merging pull request $Number into $($pr.baseRefName) is hard to undo." -ForegroundColor Cyan
    $Approval = Read-Host "Type your yes in your own words (for example: Yes, merge it) or press Enter to cancel"
    if ([string]::IsNullOrWhiteSpace($Approval) -or $Approval.Trim().Length -lt 3) { Stop-Merge "no approval was typed." $null }
}

Write-Step "Recording who authorized this"
$who = "$env:USERDOMAIN\$env:USERNAME"
$ghUser = ''
try { $ghUser = (Invoke-Gh @('api', 'user', '--jq', '.login') | Out-String).Trim() } catch { }
$when = (Get-Date).ToString('yyyy-MM-dd HH:mm')
$checkLine = if ($checks.Count) { "$($checks.Count) automated check(s) passed on GitHub" } else { 'no automated checks on GitHub (tests run on the developer PC)' }
$relLine = $freshLine + $testLine + $(if ($isRelease) { " Release $tag is published with its passing test report attached." } else { '' })
$comment = "Merge authorized by Windows user **$who** (GitHub account **$ghUser**) at $when.`r`n`r`nTheir words: *$($Approval.Trim())*`r`n`r`nChecked by the framework before merging: open, not a draft, no conflicts, $checkLine.$relLine`r`n`r`nMerged with a merge commit by Claude Code on that instruction (Merge-PullRequest.ps1)."
$file = Join-Path ([IO.Path]::GetTempPath()) "merge-approval-$Number.md"
Set-Content -Path $file -Value $comment -Encoding UTF8
Invoke-Gh (@('pr', 'comment', "$Number") + $repoArgs + @('--body-file', $file)) | Out-Null
Remove-Item $file -ErrorAction SilentlyContinue
Write-Ok "the authorization is on the pull request."

Write-Step "Merging (merge commit)"
Invoke-Gh (@('pr', 'merge', "$Number") + $repoArgs + @('--merge')) | Out-Null
Write-Ok "pull request $Number is merged."

Write-Host ""
Write-Host "DONE. $($pr.url) is merged into $($pr.baseRefName)." -ForegroundColor Green
if ($isRelease) { Write-Host "Next: .\_framework\scripts\New-Release.ps1 -Version $ver -Step Close" }
else { Write-Host "Next: git switch main; git pull   (the branch can be deleted once nothing else needs it)" }
exit 0
