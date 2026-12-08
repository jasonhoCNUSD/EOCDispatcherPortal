<#
.SYNOPSIS
    Starts a new piece of work on its own branch, named with the version it is aiming for.

.DESCRIPTION
    Updates main, works out the next version from the latest release tag, and creates a branch such as
    feature/1.26-new-outage-status. Claude Code runs this for you before it changes any file (a hook stops it
    from editing on main), so you normally never type it. It is safe to run yourself.

    The version in the name is a target, not a promise: the real version is only fixed when someone tags a
    release. A feature aims for the next minor version (1.25.0 -> 1.26), a fix for the next patch (1.25.0 -> 1.25.1).

.PARAMETER Description
    A few plain words about the work, e.g. "New outage status". Becomes the end of the branch name.

.PARAMETER Type
    feature (default), fix, chore or docs. Only feature and fix get a version in the name.
    A feature or a fix also runs the baseline test report (_framework\scripts\New-TestReport.ps1) as soon as the
    branch exists, so the report after the change can be compared with it.

.PARAMETER SkipBaseline
    Don't run the baseline test report for a feature or a fix.

.EXAMPLE
    .\_framework\scripts\New-FeatureBranch.ps1 -Description "New outage status"
    # on a project whose latest release is v1.25.0: creates and switches to feature/1.26-new-outage-status
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Description,
    [ValidateSet('feature', 'fix', 'chore', 'docs')][string]$Type = 'feature',
    [switch]$SkipBaseline
)

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent)

function Invoke-Git {
    # Runs git, returns its output lines, and throws with git's own words if it fails.
    $out = & git @args
    if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') failed (exit $LASTEXITCODE)." }
    return $out
}

$current = ((Invoke-Git branch --show-current) | Out-String).Trim()
if ($current -notin 'main', 'master') {
    Write-Host "Already on a work branch ('$current'). Keep working here, or run 'git switch main' first to start something new." -ForegroundColor Yellow
    exit 0
}

# Latest code and tags. A failure here (offline) is not fatal: the branch is still created from what is local.
& git fetch origin --tags --quiet
if ($LASTEXITCODE -ne 0) { Write-Host "Could not reach GitHub, so the version below may be out of date." -ForegroundColor Yellow }
else {
    & git pull --ff-only --quiet
    if ($LASTEXITCODE -ne 0) { Write-Host "Could not bring '$current' up to date (you may have unsaved changes). Continuing from what is here." -ForegroundColor Yellow }
}

# This framework assumes ONE person works on the project at a time, on ONE PC. Two things show it was broken:
# main here holds commits GitHub does not have, or other work branches are sitting unmerged on GitHub.
if (@(Invoke-Git branch --list main).Count) {
    $ahead = [int]((Invoke-Git rev-list --count origin/main..main) | Out-String).Trim()
    if ($ahead) { throw "main on this PC has $ahead commit(s) that are not on GitHub. Work must reach main through a pull request: move them onto a branch first (ask Claude Code), then run this again." }
}
$unmerged = @(Invoke-Git branch -r --no-merged origin/main | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^origin/(feature|fix|chore|docs|hotfix|release)/' })
if ($unmerged.Count) {
    Write-Host ("Unfinished work is on GitHub: " + ($unmerged -join ', ')) -ForegroundColor Yellow
    Write-Host "That is fine if it is your own pending pull request. If it was started on another PC or by someone else, stop and sort it out first: the framework assumes one person, one PC, one piece of work at a time, and two lines of work will clash when merged." -ForegroundColor Yellow
}

# Latest final release tag (vX.Y.Z, not -rc).
$last = [version]'0.0.0'
foreach ($t in @(Invoke-Git tag --list 'v*')) {
    if ($t -match '^v(\d+)\.(\d+)\.(\d+)$') {
        $v = [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])"
        if ($v -gt $last) { $last = $v }
    }
}

$prefix = $Type
if ($Type -eq 'feature') {
    $next = [version]"$($last.Major).$($last.Minor + 1).0"
    $prefix = "feature/$($next.Major).$($next.Minor)-"
}
elseif ($Type -eq 'fix') {
    $next = [version]"$($last.Major).$($last.Minor).$($last.Build + 1)"
    $prefix = "fix/$($next.Major).$($next.Minor).$($next.Build)-"
}
else { $prefix = "$Type/" }

# A branch name cannot hold spaces or punctuation, so the words are joined with hyphens.
$slug = ($Description.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
if ($slug.Length -gt 40) { $slug = $slug.Substring(0, 40).Trim('-') }
if (-not $slug) { throw 'Give a few words describing the work, e.g. -Description "New outage status".' }

$name = "$prefix$slug"
if (@(Invoke-Git branch --list $name)) { throw "A branch called '$name' already exists. Switch to it with: git switch $name" }

Invoke-Git switch -c $name | Out-Null
Write-Host "On new branch '$name' (latest release: v$last)." -ForegroundColor Green
Write-Host "The version in the name is a target; it is only fixed when a release is tagged."

# A new feature or fix starts with a baseline test report, so the report after the change can be compared with it and
# with the last release. A chore or docs change skips it (run _framework\scripts\New-TestReport.ps1 yourself if you want it).
if ($Type -in 'feature', 'fix' -and -not $SkipBaseline) {
    $report = Join-Path (Get-Location) '_framework\scripts\New-TestReport.ps1'
    if (-not (Test-Path $report)) { Write-Host "No _framework\scripts\New-TestReport.ps1 here, so no baseline report was run." -ForegroundColor Yellow; exit 0 }
    $shell = if (Get-Command pwsh -ErrorAction SilentlyContinue) { 'pwsh' } else { 'powershell' }
    Write-Host ""
    Write-Host "Running the baseline test report (a few minutes). It opens when it finishes." -ForegroundColor Cyan
    & $shell -NoProfile -ExecutionPolicy Bypass -File $report
    if ($LASTEXITCODE -eq 0) {
        Write-Host "BASELINE: all checks passed. Check it matches the last release (the report's 'How to read this report' box, or _framework\docs\TEST-REPORT-GUIDE.md), then start the change." -ForegroundColor Green
        # The first baseline on this PC: point at the guided tour once. The marker lives outside the project,
        # so it is per person and PC, and never committed.
        try {
            $marker = Join-Path $env:LOCALAPPDATA 'CNUSD\test-report-tour-offered'
            if (-not (Test-Path $marker)) {
                New-Item -ItemType Directory -Force -Path (Split-Path $marker -Parent) | Out-Null
                Set-Content -Path $marker -Value (Get-Date -Format 'yyyy-MM-dd')
                Write-Host "REPORT-TOUR: this is the first baseline on this PC. Offer the person the guided walk through the report (/test-report-tour) before the change starts." -ForegroundColor Cyan
            }
        } catch { }
    }
    else {
        Write-Host "BASELINE: NOT GREEN (exit $LASTEXITCODE). The app was already broken before any change. Stop and tell the project owner; do not start the change." -ForegroundColor Red
        exit 3
    }
}
