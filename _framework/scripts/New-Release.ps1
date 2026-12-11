#Requires -Version 5.1
<#
.SYNOPSIS
    Takes a version from "ready on main" to "officially released, with its passing test report, and everything
    merged back into main", in three safe steps. Nothing is installed on any server by this script.

.DESCRIPTION
    Run from the project folder on a developer PC or the Test server, with Git and the GitHub CLI (gh) signed in.
    One version, three steps, run in this order:

      -Step Prepare   Cuts release/<version> from main, rolls the "Unreleased" lines of
                      _framework\docs\E2E-COVERAGE.md into a section for this version, runs ALL tests and writes
                      the archived test report (_framework\test-reports\history), commits it, and tags a release
                      candidate (v<version>-rc1). Stops at the first failing check. Run it again after a fix
                      to get rc2, rc3 ...  Next: build the package from the rc tag and prove it on Staging.

      -Step Ship      Only when the newest release candidate passed and nothing has changed since it. Tags the
                      official version (v<version>) on exactly the tested commit, publishes a GitHub Release with
                      the passing test report attached, and opens a pull request that merges the release branch
                      back into main. Next: build the package from the v<version> tag, install on Staging and
                      Production (Install-Release.ps1), then merge that pull request.

      -Step Close     After the pull request is merged. Confirms the official tag is part of main, deletes the
                      finished release branch, and checks that no release/ or hotfix/ branch still holds work
                      that is not in main. Ends with "clean slate": the next person starts from main.

    Every step stops with a plain-English reason and the exact next command if something is not right.
    Changes are made only on a release/ branch. Nothing is pushed to main directly.

.PARAMETER Version
    The version to release, e.g. 1.26.0 (no leading v). Must be higher than the newest released version.

.PARAMETER Step
    Prepare, Ship or Close (see above).

.PARAMETER AllowEmptyNotes
    Prepare only: continue even though _framework\docs\E2E-COVERAGE.md has nothing under "Unreleased".

.EXAMPLE
    .\_framework\scripts\New-Release.ps1 -Version 1.26.0 -Step Prepare
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version,
    [Parameter(Mandatory)][ValidateSet('Prepare', 'Ship', 'Close')][string]$Step,
    [switch]$AllowEmptyNotes
)

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent)

$Tag     = "v$Version"
$Branch  = "release/$Version"
$Cov     = '_framework/docs/E2E-COVERAGE.md'
$History = '_framework/test-reports/history'

function Write-Step([string]$m) { Write-Host "`n==> $m" -ForegroundColor Cyan }
function Write-Ok([string]$m)   { Write-Host "    OK: $m" -ForegroundColor Green }
function Write-Warn([string]$m) { Write-Host "    WARNING: $m" -ForegroundColor Yellow }
function Stop-Release([string]$Why, [string]$Next) {
    Write-Host ""
    Write-Host "STOPPED: $Why" -ForegroundColor Red
    if ($Next) { Write-Host "Next: $Next" -ForegroundColor Yellow }
    exit 1
}

# Runs git / gh. Returns the output lines; throws with the exit code if it fails. Their own messages show on screen.
function Invoke-Native([string]$Exe, [string[]]$CmdArgs) {
    $saved = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $out = & $Exe @CmdArgs; $code = $LASTEXITCODE } finally { $ErrorActionPreference = $saved }
    if ($code -ne 0) { throw "$Exe $($CmdArgs -join ' ') failed (exit $code)." }
    return $out
}
function GitDo([string[]]$a) { Invoke-Native 'git' $a }
function GhDo([string[]]$a)  { Invoke-Native 'gh' $a }
function GitText([string[]]$a) { ((GitDo $a) | Out-String).Trim() }
function GitOk([string[]]$a) {
    $saved = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & git @a *> $null; return ($LASTEXITCODE -eq 0) } finally { $ErrorActionPreference = $saved }
}

function Get-LastReleasedVersion {
    $last = [version]'0.0.0'
    foreach ($t in @(GitDo @('tag', '--list', 'v*'))) {
        if ($t -match '^v(\d+)\.(\d+)\.(\d+)$') {
            $v = [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])"
            if ($v -gt $last) { $last = $v }
        }
    }
    return $last
}
function Get-RcNumbers {
    $n = @()
    foreach ($t in @(GitDo @('tag', '--list', "$Tag-rc*"))) {
        if ($t -match '-rc(\d+)$') { $n += [int]$Matches[1] }
    }
    return @($n | Sort-Object)
}
function Find-Archive([string]$Label) {
    # The archived snapshot (.json) written by New-TestReport.ps1 -Release <Label> -Archive; newest wins.
    if (-not (Test-Path $History)) { return $null }
    $safe = $Label -replace '[^A-Za-z0-9._-]', '-'
    $f = Get-ChildItem $History -Filter "*_$safe.json" | Sort-Object Name -Descending | Select-Object -First 1
    return $f
}
function Get-Counts($JsonFile) {
    $s = Get-Content $JsonFile.FullName -Raw | ConvertFrom-Json
    $total  = @($s.tests).Count
    $passed = @($s.tests | Where-Object { $_.outcome -eq 'Passed' }).Count
    return [pscustomobject]@{ Total = $total; Passed = $passed; Commit = $s.commit }
}
function Test-WorkingTreeClean {
    return (-not (GitText @('status', '--porcelain', '--', '.', ':(exclude)_framework/prompts')))
}
function Get-CoverageSection {
    if (-not (Test-Path $Cov)) { return $null }
    $m = [regex]::Match((Get-Content $Cov -Raw), '(?ms)^## .*?(?=^## |\z)')
    if ($m.Success) { return $m.Value.Trim() } else { return $null }
}

# ------------------------------------------------------------------ checks every step needs
# A tool installed after this window opened (the GitHub CLI) is not on this window's PATH yet: pick up the current PATH.
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

Write-Step "Checking this PC is ready to release $Tag"
foreach ($tool in 'git', 'gh') {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        Stop-Release "$tool is not installed or not on this window's PATH." "close this window, open a new one and run again; if it is still missing, run _framework\scripts\bootstrap-machine.ps1"
    }
}
$saved = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
try { $null = & gh auth status --hostname github.com 2>&1; $ghOk = ($LASTEXITCODE -eq 0) } finally { $ErrorActionPreference = $saved }
if (-not $ghOk) { Stop-Release "you are not signed in to GitHub." "run: gh auth login   (choose GitHub.com, HTTPS, web browser)" }
GitDo @('fetch', 'origin', '--tags', '--prune', '--quiet') | Out-Null
$current = GitText @('branch', '--show-current')
Write-Ok "Git and GitHub are ready (on branch '$current')."

# The framework assumes ONE person/instance working on the project at a time, on ONE machine. These checks catch
# the usual ways that assumption is broken (work done elsewhere, or left unpushed) before they turn into a messy merge.
function Test-OneInstanceAssumption {
    $mainBehind = 0; $mainAhead = 0
    if (GitOk @('rev-parse', '-q', '--verify', 'refs/heads/main')) {
        $mainAhead  = [int](GitText @('rev-list', '--count', 'origin/main..main'))
        $mainBehind = [int](GitText @('rev-list', '--count', 'main..origin/main'))
    }
    if ($mainAhead) { Stop-Release "this PC's main has $mainAhead commit(s) that are not on GitHub. Work must reach main through a pull request." "ask Claude Code to move those commits onto a branch and open a pull request, then run again" }
    if ($mainBehind -and $current -in 'main', 'master') { Write-Warn "main on this PC was $mainBehind commit(s) behind GitHub (someone merged from elsewhere); it will be brought up to date." }
}
Test-OneInstanceAssumption

$pwshExe = if (Get-Command pwsh -ErrorAction SilentlyContinue) { 'pwsh' } else { 'powershell' }

# ================================================================== PREPARE
if ($Step -eq 'Prepare') {
    if ((Get-LastReleasedVersion) -ge [version]$Version) {
        Stop-Release "$Tag is not newer than the latest release (v$(Get-LastReleasedVersion))." "pick a higher version, e.g. -Version $((Get-LastReleasedVersion).Major).$((Get-LastReleasedVersion).Minor + 1).0"
    }
    if (GitOk @('rev-parse', '-q', '--verify', "refs/tags/$Tag")) { Stop-Release "$Tag already exists." $null }
    if (-not (Test-WorkingTreeClean)) {
        Stop-Release "there are unsaved changes in this folder." "commit them on their own branch (or ask Claude Code to) so the release contains only merged work, then run again"
    }

    Write-Step "Release branch $Branch"
    $firstRc = ((Get-RcNumbers).Count -eq 0)
    $others = @()
    foreach ($b in @(GitDo @('branch', '-r', '--no-merged', 'origin/main'))) {
        $name = $b.Trim()
        if ($name -match '^origin/(feature|fix|chore|docs|hotfix)/') { $others += $name }
    }
    if ($others.Count) {
        Write-Warn ("unmerged work branches exist on GitHub: " + ($others -join ', ') + ". They will NOT be in this release. If any of them was started on another PC or by someone else, stop and sort that out first: this framework assumes one person works on the project at a time, on one PC.")
    }
    if ($current -eq $Branch) {
        GitDo @('pull', '--ff-only', '--quiet') | Out-Null
        Write-Ok "already on $Branch (cutting the next release candidate)."
    }
    elseif ($current -in 'main', 'master') {
        GitDo @('pull', '--ff-only', '--quiet') | Out-Null
        if (GitOk @('rev-parse', '-q', '--verify', "refs/remotes/origin/$Branch")) { Stop-Release "$Branch already exists on GitHub." "git switch $Branch   then run this step again" }
        GitDo @('switch', '-c', $Branch) | Out-Null
        Write-Ok "created $Branch from the latest main."
    }
    else {
        Stop-Release "you are on '$current'. A release is cut from main." "git switch main   then run this step again"
    }

    if ($firstRc) {
        Write-Step "Release notes: rolling 'Unreleased' into $Tag"
        if (-not (Test-Path $Cov)) { Stop-Release "$Cov is missing." $null }
        $text = Get-Content $Cov -Raw
        $m = [regex]::Match($text, '(?ms)^## Unreleased[^\r\n]*\r?\n(.*?)(?=^## |\z)')
        if (-not $m.Success) { Stop-Release "$Cov has no '## Unreleased' section." "add one with the plain-English lines for this release, commit via a PR, and start again" }
        if (-not $m.Groups[1].Value.Trim() -and -not $AllowEmptyNotes) {
            Stop-Release "nothing is listed under 'Unreleased' in $Cov, so there is nothing to release." "add the lines through a normal PR, or run again with -AllowEmptyNotes"
        }
        $date = Get-Date -Format 'yyyy-MM-dd'
        $text = $text.Substring(0, $m.Index) + "## $Tag - $date`r`n" + $m.Groups[1].Value + $text.Substring($m.Index + $m.Length)
        Set-Content -Path $Cov -Value $text.TrimEnd() -Encoding UTF8
        GitDo @('add', $Cov) | Out-Null
        GitDo @('commit', '-q', '-m', "docs: release notes for $Tag") | Out-Null
        Write-Ok "the notes now sit under '## $Tag - $date'."
    }

    $n = 1 + $(if ((Get-RcNumbers).Count) { (Get-RcNumbers)[-1] } else { 0 })
    $Rc = "$Tag-rc$n"
    Write-Step "Running every test and writing the official test report for $Rc (a few minutes)"
    & $pwshExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'New-TestReport.ps1') -Release $Rc -Archive -NoOpen
    $testsOk = ($LASTEXITCODE -eq 0)
    $arch = Find-Archive $Rc
    if (-not $testsOk -or -not $arch) {
        try { Invoke-Item (Resolve-Path '_framework/test-reports/latest.html').Path } catch { }
        Stop-Release "the tests did not all pass, so there is nothing to release. The report is open (latest.html): look at what is marked FAILED or REGRESSED." "fix it with Claude Code on a fix/ branch, merge that into main, delete $Branch (git switch main; git branch -D $Branch) and start again"
    }
    $c = Get-Counts $arch
    if ($c.Passed -ne $c.Total) { Stop-Release "only $($c.Passed) of $($c.Total) checks passed." $null }
    Write-Ok "all $($c.Total) checks passed. The report is saved with the code ($($arch.BaseName).html)."

    Write-Step "Saving the report, tagging $Rc and publishing the branch"
    GitDo @('add', $History) | Out-Null
    GitDo @('commit', '-q', '-m', "test: archived test report for $Rc") | Out-Null
    GitDo @('tag', '-a', $Rc, '-m', "Release candidate ${Rc}: $($c.Passed)/$($c.Total) checks passed") | Out-Null
    GitDo @('push', '-q', '-u', 'origin', $Branch) | Out-Null
    GitDo @('push', '-q', 'origin', $Rc) | Out-Null
    Write-Ok "$Rc is on GitHub."
    Write-Host "`nDONE. Release candidate $Rc exists and passed." -ForegroundColor Green
    Write-Host "Next: build the package from the $Rc tag (_framework\deploy\New-ReleasePackage.ps1 on the Test server), install it on Staging and let someone else try it."
    Write-Host "      Problem found? Fix it on a fix/ branch, merge it into $Branch, and run -Step Prepare again for the next candidate."
    Write-Host "      All good? Run: .\_framework\scripts\New-Release.ps1 -Version $Version -Step Ship"
    exit 0
}

# ================================================================== SHIP
if ($Step -eq 'Ship') {
    if ($current -ne $Branch) { Stop-Release "you are on '$current', not $Branch." "git switch $Branch   then run this step again" }
    if (-not (Test-WorkingTreeClean)) { Stop-Release "there are unsaved changes in this folder." "commit or discard them first" }
    if (-not (GitOk @('rev-parse', '-q', '--verify', "refs/remotes/origin/$Branch"))) { Stop-Release "$Branch is not on GitHub." "run -Step Prepare first" }
    $ahead = [int](GitText @('rev-list', '--count', "origin/$Branch..HEAD"))
    $behind = [int](GitText @('rev-list', '--count', "HEAD..origin/$Branch"))
    if ($ahead -or $behind) { Stop-Release "this branch and GitHub differ ($ahead ahead, $behind behind)." "git pull --ff-only   or   git push   so they match" }

    Write-Step "Checking the newest release candidate"
    $rcs = Get-RcNumbers
    if (-not $rcs.Count) { Stop-Release "there is no release candidate for $Tag." "run -Step Prepare first" }
    $Rc = "$Tag-rc$($rcs[-1])"
    $rcCommit = GitText @('rev-list', '-n', '1', $Rc)
    $tip = GitText @('rev-parse', 'HEAD')
    $tagged = GitOk @('rev-parse', '-q', '--verify', "refs/tags/$Tag")
    if ($tagged) {
        # A previous Ship stopped part-way. Carry on only if the tag is on the tested commit.
        if ((GitText @('rev-list', '-n', '1', $Tag)) -ne $rcCommit) { Stop-Release "$Tag exists but is not on the tested commit of $Rc." "ask Claude Code to look at it before anything else is changed" }
        Write-Host "    $Tag was already tagged by an earlier run; carrying on from there." -ForegroundColor Yellow
    }
    elseif ($rcCommit -ne $tip) {
        Stop-Release "the branch has changes since $Rc, so what would ship is not what was tested." "run -Step Prepare again to test them as the next candidate"
    }
    $arch = Find-Archive $Rc
    if (-not $arch) { Stop-Release "the archived test report for $Rc is missing from $History." "run -Step Prepare again" }
    $c = Get-Counts $arch
    if ($c.Total -eq 0 -or $c.Passed -ne $c.Total) { Stop-Release "the saved report for $Rc shows $($c.Passed) of $($c.Total) checks passed." "run -Step Prepare again after fixing" }
    Write-Ok "$Rc is the exact code on this branch and all $($c.Total) checks passed."

    Write-Step "Checking the merge back into main will be clean"
    $saved = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $mc = (& gh repo view --json mergeCommitAllowed --jq '.mergeCommitAllowed' 2>$null | Out-String).Trim() } finally { $ErrorActionPreference = $saved }
    if ($mc -eq 'false') {
        Stop-Release "this GitHub repository does not allow merge commits (squash or rebase only), so the release tag could not stay part of main's history." "the repository owner turns on 'Allow merge commits' in the repository's Settings > General > Pull Requests, then run this step again"
    }
    $behindMain = [int](GitText @('rev-list', '--count', 'HEAD..origin/main'))
    if ($behindMain) {
        $saved = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        try { & git merge-tree --write-tree --quiet origin/main HEAD *> $null; $clash = ($LASTEXITCODE -ne 0) } finally { $ErrorActionPreference = $saved }
        if ($clash) {
            Stop-Release "main has $behindMain newer commit(s) that conflict with this release branch, so the merge back would not be clean." "ask Claude Code to merge origin/main into $Branch, resolve the conflicts, then run -Step Prepare again so the result is tested"
        }
        Write-Ok "main has moved on by $behindMain commit(s); they combine with this release without conflicts."
    }
    else { Write-Ok "main has not moved since the release was cut; the merge back will be clean." }

    Write-Step "Tagging the official version $Tag"
    if (-not $tagged) { GitDo @('tag', '-a', $Tag, '-m', "Release $Tag ($($c.Passed)/$($c.Total) checks passed; same code as $Rc)") | Out-Null
    GitDo @('push', '-q', 'origin', $Tag) | Out-Null }
    Write-Ok "$Tag is on GitHub, on the commit that was tested."

    Write-Step "Publishing the GitHub Release with the passing test report attached"
    $notesFile = Join-Path ([IO.Path]::GetTempPath()) "release-notes-$Version.md"
    $section = ""
    $m = [regex]::Match(((GitDo @('show', "${Tag}:$Cov")) | Out-String), '(?ms)^## .*?(?=^## |\z)')
    if ($m.Success) { $section = $m.Value.Trim() }
    $body = "Release $Tag. $($c.Passed) of $($c.Total) automated checks passed on the exact code being released (same code as $Rc).`r`n`r`n" + $section
    Set-Content -Path $notesFile -Value $body -Encoding UTF8
    $saved = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $null = & gh release view $Tag 2>&1; $haveRelease = ($LASTEXITCODE -eq 0) } finally { $ErrorActionPreference = $saved }
    if ($haveRelease) { Write-Host "    GitHub Release $Tag already exists; leaving it as it is." -ForegroundColor Yellow }
    else {
        GhDo @('release', 'create', $Tag, (Join-Path $History "$($arch.BaseName).html"), '--verify-tag', '--title', $Tag, '--notes-file', $notesFile) | Out-Null
        Write-Ok "GitHub Release $Tag created; the test report is attached."
    }
    Remove-Item $notesFile -ErrorAction SilentlyContinue

    Write-Step "Preparing the merge back into main"
    $text = Get-Content $Cov -Raw
    if ($text -notmatch '(?m)^## Unreleased') {
        Set-Content -Path $Cov -Value ("## Unreleased`r`n`r`n" + $text.TrimStart()) -Encoding UTF8
        GitDo @('add', $Cov) | Out-Null
        GitDo @('commit', '-q', '-m', "docs: start a new Unreleased section after $Tag") | Out-Null
        GitDo @('push', '-q', 'origin', $Branch) | Out-Null
    }
    $prBody = "Merges release $Tag back into main so the next piece of work starts from everything that shipped.`r`n`r`n- Tests: $($c.Passed) of $($c.Total) passed (report attached to the GitHub Release).`r`n- Use **Create a merge commit** (not squash or rebase) so the $Tag tag stays part of main's history.`r`n`r`n---`r`nGenerated with [Claude Code](https://claude.com/claude-code)"
    $openPr = (GhDo @('pr', 'list', '--head', $Branch, '--state', 'open', '--json', 'url', '--jq', '.[0].url') | Out-String).Trim()
    if ($openPr) { Write-Ok "the pull request is already open: $openPr" }
    else {
        $prFile = Join-Path ([IO.Path]::GetTempPath()) "release-pr-$Version.md"
        Set-Content -Path $prFile -Value $prBody -Encoding UTF8
        $prUrl = (GhDo @('pr', 'create', '--base', 'main', '--head', $Branch, '--title', "chore: merge release $Tag back into main", '--body-file', $prFile) | Out-String).Trim()
        Remove-Item $prFile -ErrorAction SilentlyContinue
        Write-Ok "pull request opened: $prUrl"
    }

    Write-Host "`nDONE. $Tag is officially released on GitHub with its passing test report." -ForegroundColor Green
    Write-Host "Next: 1) build the package from the $Tag tag and install it on Staging, then Production (_framework\deploy\New-ReleasePackage.ps1, Install-Release.ps1)."
    Write-Host "      2) get the pull request above approved and merged using 'Create a merge commit'."
    Write-Host "      3) run: .\_framework\scripts\New-Release.ps1 -Version $Version -Step Close"
    exit 0
}

# ================================================================== CLOSE
if ($Step -eq 'Close') {
    Write-Step "Checking $Tag is released and merged into main"
    if (-not (GitOk @('rev-parse', '-q', '--verify', "refs/tags/$Tag"))) { Stop-Release "$Tag does not exist yet." "run -Step Ship first" }
    $merged = (GhDo @('pr', 'list', '--head', $Branch, '--state', 'merged', '--json', 'number', '--jq', 'length') | Out-String).Trim()
    if (-not $merged -or [int]$merged -lt 1) {
        Stop-Release "the pull request that merges $Branch into main is not merged yet." "open it on GitHub (gh pr list --head $Branch), get it approved, merge it with 'Create a merge commit', then run this step again"
    }
    if (-not (GitOk @('merge-base', '--is-ancestor', $Tag, 'origin/main'))) {
        Stop-Release "the pull request is merged but $Tag is not part of main's history (it was squashed or rebased instead of 'Create a merge commit')." "nothing is lost, but ask Claude Code to confirm main has everything from $Tag (git diff $Tag origin/main shows only newer work) before the release branch is deleted by hand"
    }
    Write-Ok "$Tag is part of main."

    Write-Step "Tidying up"
    if (-not (Test-WorkingTreeClean)) { Stop-Release "there are unsaved changes in this folder." "commit or discard them first" }
    GitDo @('switch', 'main') | Out-Null
    GitDo @('pull', '--ff-only', '--quiet') | Out-Null
    if (GitOk @('rev-parse', '-q', '--verify', "refs/heads/$Branch")) { GitDo @('branch', '-D', $Branch) | Out-Null }
    if (GitOk @('rev-parse', '-q', '--verify', "refs/remotes/origin/$Branch")) { GitDo @('push', '-q', 'origin', '--delete', $Branch) | Out-Null }
    GitDo @('fetch', 'origin', '--prune', '--quiet') | Out-Null
    Write-Ok "main is up to date and $Branch is deleted."

    Write-Step "Looking for work that is not in main"
    $left = @()
    foreach ($b in @(GitDo @('branch', '-r', '--no-merged', 'origin/main'))) {
        $name = $b.Trim()
        if ($name -match '^origin/(release|hotfix)/') { $left += $name }
    }
    if ($left.Count) {
        Write-Host ("    Not yet in main: " + ($left -join ', ')) -ForegroundColor Red
        Stop-Release "these branches hold work that main does not have, so the next person would not start from a clean slate." "merge each into main by pull request (or ask Claude Code to explain what each one is), then run this step again"
    }
    $open = (GhDo @('pr', 'list', '--state', 'open', '--json', 'number', '--jq', 'length') | Out-String).Trim()
    if ($open -and $open -ne '0') { Write-Warn "$open pull request(s) are still open. They are not part of $Tag; that is fine if they belong to the next release." }

    Write-Host "`nCLEAN SLATE. $Tag is released, its test report is saved in $History, and main has everything." -ForegroundColor Green
    Write-Host "Next person: start new work with .\_framework\scripts\New-FeatureBranch.ps1 -Description `"<what you want>`"."
    exit 0
}
