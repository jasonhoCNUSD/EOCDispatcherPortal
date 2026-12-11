#Requires -Version 5.1
<#
.SYNOPSIS
    Step 4 of 5. Gets your change into main and builds the package for Staging or Production.

.DESCRIPTION
    Anything that goes to Staging or Production must be in main first, so this wizard walks you through the
    whole path and asks you before each step that changes something shared. You choose one of:

      1  Release candidate   for Staging. Gets your change into main (pull request, your yes recorded on it),
                             cuts release/<version>, runs ALL tests, saves the passing report, tags v<version>-rcN.
      2  Official release    for Production. Only after a candidate passed and nothing changed since: tags v<version>,
                             publishes the GitHub Release with the report, opens the pull request back into main.
      3  Build the package   from the newest candidate or official tag. Run this on the Test / build server.
      4  Finish a release    merge the release pull request into main (your yes recorded) and close out: "clean slate".
      5  Override            build a package from the current branch as it is, WITHOUT merging to main. It is marked
                             UNOFFICIAL and is not for Production. The project cannot be closed out (5-Finish-Project)
                             until the change is in main.

    Before a candidate it also checks the settings and the manifest values for the target environment, and asks for
    any that are missing (host names and accounts; passwords are never typed here).

    Underneath it runs New-Release.ps1, Merge-PullRequest.ps1, Test-AppSettings.ps1 and
    _framework\deploy\New-ReleasePackage.ps1, which advanced users can still run on their own.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Wizard-Common.ps1')
$root = Get-ProjectRoot
Set-Location $root
$shell = Get-PwshExe

Write-Title 'Step 4 of 5: package for Staging or Production'
Assert-ToolsReady '_framework\scripts\bootstrap-machine.ps1'
GitDo @('fetch', 'origin', '--tags', '--prune', '--quiet') | Out-Null

# ---------------------------------------------------------------------------------------------- helpers
function Get-LastVersion {
    $last = [version]'0.0.0'
    foreach ($t in @(GitDo @('tag', '--list', 'v*'))) {
        if ($t -match '^v(\d+)\.(\d+)\.(\d+)$') { $v = [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])"; if ($v -gt $last) { $last = $v } }
    }
    return $last
}
function Get-NewestTag([string]$Pattern) {
    # Newest tag matching the pattern, highest version first (rc9 sorts below rc10).
    $tags = @(GitDo @('tag', '--list', $Pattern, '--sort=-version:refname'))
    if ($tags.Count) { return $tags[0] } else { return $null }
}
function Read-Version([string]$Prompt) {
    $last = Get-LastVersion
    $minor = "$($last.Major).$($last.Minor + 1).0"
    $patch = "$($last.Major).$($last.Minor).$($last.Build + 1)"
    $c = Read-Choice "$Prompt  (latest release so far: v$last)" @(
        "$minor|a new feature release",
        "$patch|a bug-fix release",
        'Another number|you type it'
    ) 0
    if ($c -eq 0) { return $minor }
    if ($c -eq 1) { return $patch }
    return (Read-Text 'Version (three numbers, e.g. 1.27.0)' '' { param($v) $v -match '^\d+\.\d+\.\d+$' } 'Use three numbers separated by dots.')
}
function Run-Script([string]$Name, [string[]]$ScriptArgs) {
    & $shell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot $Name) @ScriptArgs | Out-Host
    return $LASTEXITCODE
}

# Makes sure the person's change is in main; returns when this PC is on a clean, up-to-date main.
function Move-ChangeToMain {
    $branch = Get-CurrentBranch
    if ($branch -in 'main', 'master') {
        if (Test-WorkingTreeDirty) { Stop-Wizard 'you are on main with unsaved changes.' 'ask Claude Code to move them onto a branch (it runs New-FeatureBranch), then run this wizard again' }
        GitDo @('pull', '--ff-only', '--quiet') | Out-Null
        $ahead = [int](GitText @('rev-list', '--count', 'origin/main..main'))
        if ($ahead) { Stop-Wizard "this PC's main has $ahead commit(s) that are not on GitHub." 'ask Claude Code to move them onto a branch and open a pull request' }
        Write-Ok 'you are on main and it is the latest. Nothing to merge.'
        return
    }
    if ($branch -like 'release/*') { Stop-Wizard "you are on the release branch $branch." 'git switch main  (or choose 3 or 4 in this wizard to continue the release)' }

    Write-Host "`nYour change is on the branch '$branch'. It must be merged into main first." -ForegroundColor White
    if (-not (Read-YesNo 'Walk through that now (save, test, open the pull request, merge)?' $true)) { Stop-Wizard 'the change is not in main.' 'run this wizard again when you are ready, or choose 5 (Override) for an unofficial package' }

    if (Test-WorkingTreeDirty) {
        Write-Step 'Saving your unsaved changes'
        GitDo @('status', '--short') | ForEach-Object { Write-Host "    $_" }
        $msg = Read-Text 'One line describing the change (it starts with feat:, fix:, chore: or docs:)' '' { param($v) $v -match '^(feat|fix|chore|docs|test|refactor)(\([^)]*\))?:\s*\S+' } 'Start with feat:, fix:, chore:, docs:, test: or refactor: then a few words. Example: feat: show outage status on the home page'
        GitDo @('add', '-A') | Out-Null
        GitDo @('commit', '-q', '-m', $msg) | Out-Null
        Write-Ok 'saved.'
    }
    $behind = [int](GitText @('rev-list', '--count', 'HEAD..origin/main'))
    if ($behind) {
        Write-Step "main has $behind newer change(s); bringing them into your branch"
        $saved = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        try { & git merge origin/main --no-edit *> $null; $mergeOk = ($LASTEXITCODE -eq 0) } finally { $ErrorActionPreference = $saved }
        if (-not $mergeOk) {
            GitOk @('merge', '--abort') | Out-Null
            Stop-Wizard 'main has changes that clash with yours.' 'ask Claude Code: "Merge origin/main into this branch and resolve the conflicts", then run this wizard again'
        }
        Write-Ok 'combined without clashes.'
    }

    Write-Step 'Testing the exact code that will be merged'
    if ((Run-Script '3-Test-Project.ps1' @('-NoOpen', '-Embedded')) -ne 0) { Stop-Wizard 'the tests found a problem.' 'fix it with Claude Code, then run this wizard again' }
    if (Test-WorkingTreeDirty) { Stop-Wizard 'the test run changed files in the folder.' 'commit them (ask Claude Code), then run this wizard again' }

    Write-Step 'Publishing the branch and opening the pull request'
    GitDo @('push', '-u', 'origin', $branch) | Out-Null
    $pr = GhText @('pr', 'list', '--head', $branch, '--state', 'open', '--json', 'number', '--jq', '.[0].number')
    if (-not $pr) {
        GhDo @('pr', 'create', '--fill', '--base', 'main', '--head', $branch) | Out-Null
        $pr = GhText @('pr', 'list', '--head', $branch, '--state', 'open', '--json', 'number', '--jq', '.[0].number')
    }
    Write-Ok "pull request #${pr}: $(GhText @('pr', 'view', $pr, '--json', 'url', '--jq', '.url'))"

    Write-Host "`nMerging puts your change into main for everyone. Your yes is written on the pull request with your name and the time." -ForegroundColor White
    if (-not (Read-YesNo "Merge pull request #$pr into main?" $false)) { Stop-Wizard 'not merged, as you chose. Nothing else was changed.' 'run this wizard again when you are ready' }
    $code = Run-Script 'Merge-PullRequest.ps1' @('-Number', $pr, '-Approval', 'Yes, merge it (confirmed by the person in the 4-Package-Project wizard)')
    if ($code -ne 0) { Stop-Wizard 'the merge check refused (reason above).' 'fix that, then run this wizard again; it picks up where it stopped' }
    GitDo @('switch', 'main') | Out-Null
    GitDo @('pull', '--ff-only', '--quiet') | Out-Null
    if (GitOk @('rev-parse', '-q', '--verify', "refs/heads/$branch")) { GitDo @('branch', '-D', $branch) | Out-Null }
    Write-Ok "merged. You are now on the latest main."
}

# Checks the target environment's settings and fills in the manifest's host and account names.
function Confirm-EnvironmentConfig([string]$Environment) {
    Write-Step "Checking the $Environment settings"
    $placeholders = @(Get-ManifestPlaceholders $root $Environment)
    if ($placeholders.Count) {
        Write-Host "    $Environment still needs these values in _framework\deploy\app-manifest.json (names, not passwords):" -ForegroundColor Yellow
        $path = Join-Path $root '_framework\deploy\app-manifest.json'
        $text = [IO.File]::ReadAllText($path)
        foreach ($p in $placeholders) {
            $v = Read-Text "    $p  (Enter to skip and ask someone)" ''
            if ($v) { $text = $text.Replace($p, $v.Replace('\', '\\')) }
        }
        [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding $false))
        $left = @(Get-ManifestPlaceholders $root $Environment)
        if ($left.Count) { Stop-Wizard "$Environment still has no value for: $($left -join ', ')." 'ask the server team or the project owner for them (Claude Code: /prepare-environment lists who to ask), then run this wizard again' }
        Write-Ok "the manifest values for $Environment are filled in."
    }
    if ((Run-Script 'Test-AppSettings.ps1' @('-Environment', $Environment)) -ne 0) {
        Stop-Wizard "the $Environment settings are incomplete (red lines above)." 'ask Claude Code to fill them in following _framework\docs\CONFIGURATION.md, then run this wizard again'
    }
    Write-Ok "the $Environment settings are complete."
}

# Builds the zip from a tag (or the current commit when $Tag is empty) and says where it is.
function Build-Package([string]$Tag, [bool]$AllowDirty = $false) {
    $isBuilder = Read-YesNo 'Is this the Test / build server (the PC that builds packages)?' $false
    if (-not $isBuilder) {
        Write-Host "`nPackages are built on the Test / build server so every release is built the same way." -ForegroundColor Yellow
        Write-Host '  On that server: get the latest code (git fetch --tags), open this project, and run this wizard again, choosing 3.'
        return $false
    }
    $builder = Join-Path $root '_framework\deploy\New-ReleasePackage.ps1'
    $startBranch = Get-CurrentBranch
    $startSha = GitText @('rev-parse', 'HEAD')
    $packArgs = @('-NoPrompt')
    try {
        if ($Tag) {
            if (Test-WorkingTreeDirty) { Stop-Wizard 'there are unsaved changes in this folder.' 'commit or discard them first; a package must match a tag exactly' }
            Write-Step "Looking at exactly the code tagged $Tag"
            GitDo @('switch', '--detach', $Tag) | Out-Null
        }
        elseif ($AllowDirty) { $packArgs += '-AllowDirty' }
        Write-Step 'Building the package (tests, publish, database scripts, checksums; several minutes)'
        & $shell -NoProfile -ExecutionPolicy Bypass -File $builder @packArgs | Out-Host
        if ($LASTEXITCODE -ne 0) { Stop-Wizard 'the package was not built (reason above).' 'fix that and run this wizard again' }
    }
    finally {
        if ($Tag) { if ($startBranch) { GitOk @('switch', $startBranch) | Out-Null } else { GitOk @('switch', '--detach', $startSha) | Out-Null } }
    }
    $name = (Get-Content (Join-Path $root '_framework\deploy\app-manifest.json') -Raw | ConvertFrom-Json).name
    $zip = Get-ChildItem (Join-Path 'C:\CNUSDCode\Releases' $name) -Filter '*.zip' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($zip) {
        Write-Host "`nPackage: $($zip.FullName)" -ForegroundColor Green
        Write-Host '  Staging / Production need no Git, SDK or internet: copy this ONE zip over, unzip it, and as Administrator'
        Write-Host '  double-click Run-Check.bat (changes nothing, lists anything missing), then Run-Install.bat. Nothing is compiled there.'
        Write-Host '  Full instructions are inside the zip: INSTALL-RUNBOOK.md.'
    }
    return $true
}

# ------------------------------------------------------------------------------------------ pick the path
$branchNow = Get-CurrentBranch
$defaultChoice = 0
$relBranch = $null
if ($branchNow -like 'release/*') { $relBranch = $branchNow; $defaultChoice = 1 }
$choice = Read-Choice 'What are you doing?' @(
    'Release candidate|for Staging: merges your change into main, tests everything, tags v<version>-rcN',
    'Official release|for Production: after a candidate passed on Staging; tags v<version> and opens the pull request into main',
    'Build the package|from the newest tag (run on the Test / build server)',
    'Finish a release|merge the release into main and close out (after Production is installed)',
    'Override: package this branch as it is|UNOFFICIAL, not for Production, NOT merged to main'
) $defaultChoice

# ======================================================================================= 1 release candidate
if ($choice -eq 0) {
    Confirm-EnvironmentConfig 'Staging'
    Write-Step 'Getting your change into main'
    Move-ChangeToMain
    $version = Read-Version 'Which version is this release?'
    Write-Step "Cutting release/$version and testing everything (a few minutes)"
    if ((Run-Script 'New-Release.ps1' @('-Version', $version, '-Step', 'Prepare')) -ne 0) { Stop-Wizard 'the candidate was not created (reason above).' 'fix that, then run this wizard again' }
    $rc = Get-NewestTag "v$version-rc*"
    Write-Host "`nCandidate $rc is tagged and its passing test report is saved." -ForegroundColor Green
    if (Read-YesNo "Build the package from $rc now?" $true) { [void](Build-Package $rc) }
    Write-Next "install the package on Staging (someone else can run it there), try it, then run this wizard and choose 2 (Official release). Problem found? Fix it with Claude Code, merge the fix, and choose 1 again for the next candidate."
    exit 0
}

# ======================================================================================= 2 official release
if ($choice -eq 1) {
    $version = $null
    if ($relBranch) { $version = $relBranch.Substring('release/'.Length) }
    else {
        if ($branchNow -notin 'main', 'master') { Stop-Wizard "you are on '$branchNow'." 'git switch release/<version>  (the release you want to finish), then run this wizard again' }
        $rcTag = Get-NewestTag 'v*-rc*'
        if (-not $rcTag) { Stop-Wizard 'there is no release candidate yet.' 'run this wizard and choose 1 (Release candidate) first' }
        $version = ($rcTag -replace '^v', '') -replace '-rc\d+$', ''
        if (-not (Read-YesNo "Release version $version (from candidate $rcTag)?" $true)) { Stop-Wizard 'cancelled.' 'git switch release/<version>, then run this wizard again' }
        GitDo @('switch', "release/$version") | Out-Null
    }
    Confirm-EnvironmentConfig 'Production'
    if (Test-WorkingTreeDirty) { Stop-Wizard 'the manifest values you just entered changed a file on the release branch.' 'ask Claude Code to commit them on a fix/ branch, merge it, and choose 1 for a new candidate: the official release must be exactly what was tested' }
    Write-Host "`nThis tags v$version on exactly the tested candidate, publishes the GitHub Release with the passing report, and opens the pull request into main." -ForegroundColor White
    if (-not (Read-YesNo "Make v$version the official release?" $false)) { Stop-Wizard 'not released, as you chose.' $null }
    if ((Run-Script 'New-Release.ps1' @('-Version', $version, '-Step', 'Ship')) -ne 0) { Stop-Wizard 'the release was not completed (reason above).' 'fix that, then run this wizard again' }
    if (Read-YesNo "Build the Production package from v$version now?" $true) { [void](Build-Package "v$version") }
    Write-Next "install the package on Production, then run this wizard and choose 4 (Finish a release) to merge it into main and close out."
    exit 0
}

# ======================================================================================= 3 build the package
if ($choice -eq 2) {
    $tags = @(GitDo @('tag', '--list', 'v*', '--sort=-version:refname') | Select-Object -First 6)
    if (-not $tags.Count) { Stop-Wizard 'there are no release tags to build from.' 'run this wizard and choose 1 first (on the machine where the project is developed)' }
    $t = Read-Choice 'Build the package from which tag?' $tags 0
    [void](Build-Package $tags[$t])
    exit 0
}

# ======================================================================================= 4 finish a release
if ($choice -eq 3) {
    $rb = $relBranch
    if (-not $rb) {
        $open = @((GitDo @('branch', '-r', '--list', 'origin/release/*')) | ForEach-Object { $_.Trim() -replace '^origin/', '' })
        if (-not $open.Count) { Stop-Wizard 'there is no release in progress.' 'nothing to finish' }
        $rb = $open[(Read-Choice 'Which release?' $open 0)]
    }
    $version = $rb.Substring('release/'.Length)
    $pr = GhText @('pr', 'list', '--head', $rb, '--state', 'open', '--json', 'number', '--jq', '.[0].number')
    if ($pr) {
        Write-Host "`nProduction should already have v$version before this is merged. Merging puts the release into main for good; your yes is written on the pull request." -ForegroundColor White
        if (-not (Read-YesNo "Merge pull request #$pr (release v$version) into main?" $false)) { Stop-Wizard 'not merged, as you chose.' $null }
        if ((Run-Script 'Merge-PullRequest.ps1' @('-Number', $pr, '-Approval', "Yes, merge release v$version (confirmed by the person in the 4-Package-Project wizard)")) -ne 0) { Stop-Wizard 'the merge check refused (reason above).' 'fix that, then run this wizard again' }
    }
    else { Write-Skip 'no open pull request for this release (already merged?).' }
    if (Test-WorkingTreeDirty) { Stop-Wizard 'there are unsaved changes in this folder.' 'commit or discard them, then run this wizard again' }
    if (-not (Get-CurrentBranch) -or (Get-CurrentBranch) -eq $rb) { GitDo @('switch', 'main') | Out-Null }
    if ((Run-Script 'New-Release.ps1' @('-Version', $version, '-Step', 'Close')) -ne 0) { Stop-Wizard 'closing out stopped (reason above).' 'fix that, then run this wizard again' }
    Write-Next 'run .\_framework\scripts\5-Finish-Project.ps1 to check the project is ready for the next person.'
    exit 0
}

# ======================================================================================= 5 override
Write-Host "`nOVERRIDE: this builds a package from '$branchNow' exactly as it is. It is marked UNOFFICIAL, must not go to Production," -ForegroundColor Yellow
Write-Host 'and the project cannot be closed out until the change is merged into main.' -ForegroundColor Yellow
if (-not (Read-YesNo 'Build an unofficial package anyway?' $false)) { Stop-Wizard 'cancelled.' $null }
[void](Build-Package '' (Test-WorkingTreeDirty))
Write-Next 'when you are ready to hand off, run this wizard again and choose 1, or run .\_framework\scripts\5-Finish-Project.ps1 to see what is left.'
