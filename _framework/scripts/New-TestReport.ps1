<#
.SYNOPSIS
  Runs every test layer and produces a plain-English HTML release-confidence report, with a diff
  against the previously archived run.

.DESCRIPTION
  CNUSD AI-Assisted Development Standards, POLICY.md section 5. Canonical copy lives in the
  project-template repo (templates/tools/); each project carries its own copy plus a
  _framework/test-report.config.json describing its layers, features and caveats. Don't edit a project's copy
  - fix it in the framework and run Update-ProjectTools.ps1 (or /framework-sync) so every project stays identical.

  Output (under -OutDir, default _framework/test-reports/):
    latest.html                 scratch copy of the newest run (gitignored, overwritten every run)
    history/<id>.html + .json   ONLY with -Archive: the permanent, committed record of a run
    history/index.md            ONLY with -Archive: one line per archived run, newest first

  The "diff" compares this run to the newest archived snapshot in history/ (or -Baseline). Tests
  are matched by stable key (class + method), never by the English wording, so rewording a test
  description is reported as "reworded", not as one test removed and another added.

.PARAMETER Release    Label for this run, e.g. v1.4.0 or rc-2026-10. Defaults to `git describe`.
.PARAMETER Archive    Save snapshot + HTML into history/ (do this for release candidates/releases).
                      A run is marked OFFICIAL only with -Archive, a release label (vX.Y.Z or vX.Y.Z-rcN) and no
                      uncommitted changes. Every other run is marked UNOFFICIAL in the report and in history/index.md.
.PARAMETER Baseline   Path to a snapshot .json, or a Release label found in history/. Default: newest archived.
.PARAMETER SkipRun    Don't run dotnet test; re-use .trx files already in -TrxDir (useful when CI already ran them).
.PARAMETER NoOpen     Don't open latest.html in the default browser when the run finishes. It is also not opened
                      when running in CI (CI or TF_BUILD environment variable set).
#>
[CmdletBinding()]
param(
    [string]$Release,
    [switch]$Archive,
    [string]$Baseline,
    [switch]$SkipRun,
    [switch]$NoOpen,
    [string]$ConfigPath = '_framework/test-report.config.json',
    [string]$OutDir = '_framework/test-reports',
    [string]$TrxDir
)

$ToolVersion = '1.8.0'
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $root

if (-not (Test-Path $ConfigPath)) { throw "Config not found: $ConfigPath (see POLICY.md section 5)" }
$config = Get-Content $ConfigPath -Raw | ConvertFrom-Json
if (-not $TrxDir) { $TrxDir = Join-Path $OutDir '.trx' }

function Enc([string]$s) { [System.Net.WebUtility]::HtmlEncode($s) }
function GitText([string[]]$a) { try { (& git @a 2>$null | Out-String).Trim() } catch { '' } }

# ---------------------------------------------------------------- 1. run tests
# Browser tests call Shots.CaptureAsync(...), which saves screenshots into this folder (only when the
# variable is set, so ordinary dotnet test runs never write files). They are embedded in the report.
$shotsDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath((Join-Path $OutDir '.shots'))  # not [IO.Path]::GetFullPath: that uses the .NET cwd, which can differ from PowerShell's (e.g. System32)
if (-not $SkipRun) {
    if (Test-Path $shotsDir) { Remove-Item $shotsDir -Recurse -Force }
    $env:TEST_SHOTS_DIR = $shotsDir
    if (Test-Path $TrxDir) { Remove-Item $TrxDir -Recurse -Force }
    New-Item -ItemType Directory -Path $TrxDir -Force | Out-Null
    foreach ($layer in $config.layers) {
        Write-Host "==> Running $($layer.name) tests ($($layer.project))..."
        & dotnet test $layer.project --nologo -v q --logger "trx;LogFileName=$($layer.name).trx" --results-directory $TrxDir | Out-Host
        # Test failures are data for the report, not a reason to stop; the exit code is set at the end.
    }
}

# ---------------------------------------------------------------- 2. parse TRX
function Get-FeatureName($description, $className) {
    foreach ($f in $config.features) { if ($description -like "$($f.name):*") { return $f.name } }
    foreach ($f in $config.features) { foreach ($m in $f.match) { if ($className -like "*$m*") { return $f.name } } }
    return $config.defaultFeature
}
function Get-Humanized([string]$method) {
    # -creplace is case-sensitive: plain -replace ignores case, so [a-z] would also match capitals and split every pair of letters.
    $t = ($method -replace '_', ' ' -creplace '([a-z0-9])([A-Z])', '$1 $2').Trim()
    return $t
}

$tests = New-Object System.Collections.Generic.List[object]
$shotsByKey = @{}   # test key -> screenshots; deliberately NOT part of the snapshot JSON (keeps history small)
$shotBytes = 0
$layerStats = @()
foreach ($layer in $config.layers) {
    $trx = Join-Path $TrxDir "$($layer.name).trx"
    if (-not (Test-Path $trx)) { throw "Missing $trx - did the $($layer.name) run fail before producing results?" }
    [xml]$x = Get-Content $trx -Raw
    $ns = New-Object System.Xml.XmlNamespaceManager($x.NameTable); $ns.AddNamespace('t', 'http://microsoft.com/schemas/VisualStudio/TeamTest/2010')
    $defs = @{}
    foreach ($d in $x.SelectNodes('//t:UnitTest', $ns)) {
        $defs[$d.id] = @{ Class = $d.TestMethod.className; Method = $d.TestMethod.name }
    }
    $perMethod = @{}
    $rows = foreach ($r in $x.SelectNodes('//t:UnitTestResult', $ns)) {
        $def = $defs[$r.testId]
        [pscustomobject]@{ Result = $r; Class = $def.Class; Method = $def.Method }
    }
    $rows | Group-Object { "$($_.Class).$($_.Method)" } | ForEach-Object { $perMethod[$_.Name] = $_.Count }
    $sumMs = 0
    foreach ($row in $rows) {
        $r = $row.Result
        $baseKey = "$($row.Class).$($row.Method)"
        # Theory cases share a method; disambiguate by the full test name so each case has its own key.
        $key = if ($perMethod[$baseKey] -gt 1) { "$baseKey|$($r.testName)" } else { $baseKey }
        $isNamed = $r.testName -ne "$($row.Class).$($row.Method)" -and $r.testName -notlike "$($row.Class).$($row.Method)(*"
        $desc = if ($isNamed) { $r.testName } else { Get-Humanized $row.Method }
        $found = @()
        if (Test-Path $shotsDir) {
            foreach ($f in (Get-ChildItem $shotsDir -Filter "${baseKey}__*.jpg" | Sort-Object Name)) {
                $capFile = [System.IO.Path]::ChangeExtension($f.FullName, '.txt')
                $found += [pscustomobject]@{
                    caption = $(if (Test-Path $capFile) { (Get-Content $capFile -Raw).Trim() } else { '' })
                    data = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($f.FullName))
                }
                $shotBytes += $f.Length
            }
        }
        if ($found.Count) { $shotsByKey[$key] = $found }
        $dur = if ($r.duration) { [timespan]::Parse($r.duration).TotalMilliseconds } else { 0 }
        $sumMs += $dur
        $err = ''
        $em = $r.SelectSingleNode('t:Output/t:ErrorInfo/t:Message', $ns); if ($em) { $err = $em.InnerText }
        $tests.Add([pscustomobject]@{
            key = $key; layer = $layer.name; feature = (Get-FeatureName $desc $row.Class)
            description = $desc; handWritten = $isNamed
            outcome = $r.outcome; durationMs = [math]::Round($dur); error = $err
        })
    }
    $layerStats += [pscustomobject]@{ name = $layer.name; label = $layer.label; explains = $layer.explains; durationMs = [math]::Round($sumMs) }
}

# ---------------------------------------------------------------- 3. snapshot
$now = [datetime]::UtcNow
if (-not $Release) { $Release = GitText @('describe', '--tags', '--always') }
if (-not $Release) { $Release = 'untagged' }
# Test-environment safety plan (POLICY.md section 12): the file must say STATUS: COMPLETE.
$teFile = if ($config.testEnvironmentFile) { $config.testEnvironmentFile } else { '_framework/docs/TEST-ENVIRONMENT.md' }
$teStatus = 'MISSING'
if (Test-Path $teFile) {
    $m = Select-String -Path $teFile -Pattern '^\s*[*_]*STATUS:[*_]*\s*([A-Za-z]+)' | Select-Object -First 1
    $teStatus = if ($m) { $m.Matches[0].Groups[1].Value.ToUpper() } else { 'UNKNOWN' }
}
# What kind of run is this? Every report says so at the top, and the answer is saved with it:
#   release            -Archive, a final release label (vX.Y.Z) and nothing uncommitted: an official record
#   release-candidate  -Archive, a candidate label (vX.Y.Z-rcN) and nothing uncommitted: an official record
#   committed          nothing uncommitted, but not an official record (an everyday check of one exact commit)
#   unknown            git could not be read, so nothing can be said about the code
#   uncommitted        files differ from the last commit, so the result cannot be traced to one commit
$dirtyLines = @((GitText @('status', '--porcelain', '--', '.', ":(exclude)$OutDir", ':(exclude)_framework/prompts')) -split "`n" | ForEach-Object { $_.TrimEnd() } | Where-Object { $_ } | ForEach-Object { $_ -replace '^\s*\S{1,2}\s+', '' })
$dirty = ($dirtyLines.Count -gt 0)
$nearestTag = GitText @('describe', '--tags', '--abbrev=0')
$sinceRaw = if ($nearestTag) { GitText @('rev-list', '--count', "$nearestTag..HEAD") } else { '' }
$sinceTag = if ($sinceRaw -match '^\d+$') { [int]$sinceRaw } else { 0 }
$gitKnown = [bool](GitText @('rev-parse', '--short', 'HEAD'))
$runType = if (-not $gitKnown) { 'unknown' }
    elseif ($dirty) { 'uncommitted' }
    elseif ($Archive -and $Release -match '^v\d+\.\d+\.\d+$') { 'release' }
    elseif ($Archive -and $Release -match '^v\d+\.\d+\.\d+-rc\d+$') { 'release-candidate' }
    else { 'committed' }
$official = ($runType -eq 'release' -or $runType -eq 'release-candidate')
$id = '{0}_{1}' -f $now.ToString('yyyyMMdd-HHmmss'), ($Release -replace '[^A-Za-z0-9._-]', '-')
$snapshot = [pscustomobject]@{
    schema = 1; project = $config.projectName; release = $Release; id = $id
    generatedUtc = $now.ToString('o'); commit = (GitText @('rev-parse', '--short', 'HEAD'))
    branch = (GitText @('rev-parse', '--abbrev-ref', 'HEAD')); uncommittedChanges = $dirty
    runType = $runType; official = $official; nearestTag = $nearestTag; commitsSinceTag = $sinceTag; uncommittedFiles = @($dirtyLines)
    toolVersion = $ToolVersion; testEnvironmentStatus = $teStatus; machine = $env:COMPUTERNAME; dotnet = (& dotnet --version)
    layers = $layerStats; tests = $tests
}

# ---------------------------------------------------------------- 4. baseline + diff
$histDir = Join-Path $OutDir 'history'
$base = $null
if ($Baseline) {
    $p = if (Test-Path $Baseline) { $Baseline } else { (Get-ChildItem $histDir -Filter '*.json' -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "*_$Baseline.json" } | Select-Object -Last 1).FullName }
    if (-not $p) { throw "Baseline '$Baseline' not found" }
    $base = Get-Content $p -Raw | ConvertFrom-Json
} elseif (Test-Path $histDir) {
    $latest = Get-ChildItem $histDir -Filter '*.json' | Sort-Object Name | Select-Object -Last 1
    if ($latest) { $base = Get-Content $latest.FullName -Raw | ConvertFrom-Json }
}

$baseByKey = @{}; if ($base) { foreach ($t in $base.tests) { $baseByKey[$t.key] = $t } }
$curByKey = @{}; foreach ($t in $tests) { $curByKey[$t.key] = $t }
foreach ($t in $tests) {
    $b = $baseByKey[$t.key]
    $t | Add-Member -NotePropertyName change -NotePropertyValue $(
        if (-not $base) { 'none' }
        elseif (-not $b) { 'new' }
        elseif ($b.outcome -eq 'Passed' -and $t.outcome -ne 'Passed') { 'regressed' }
        elseif ($b.outcome -ne 'Passed' -and $t.outcome -eq 'Passed') { 'fixed' }
        elseif ($b.description -ne $t.description) { 'reworded' }
        else { 'same' }) -Force
}
$removed = @(); if ($base) { $removed = @($base.tests | Where-Object { -not $curByKey.ContainsKey($_.key) }) }

$total = $tests.Count
$passed = @($tests | Where-Object outcome -eq 'Passed').Count
$failed = @($tests | Where-Object outcome -eq 'Failed').Count
$other = $total - $passed - $failed
$cNew = @($tests | Where-Object change -eq 'new').Count
$cReg = @($tests | Where-Object change -eq 'regressed').Count
$cFix = @($tests | Where-Object change -eq 'fixed').Count
$cWord = @($tests | Where-Object change -eq 'reworded').Count
$cSame = @($tests | Where-Object { $_.change -eq 'same' -and $_.outcome -eq 'Passed' }).Count

if ($total -eq 0) { $verdict = 'warn'; $vTitle = 'NO CHECKS WERE RUN'; $vText = 'No automated tests were found, so this report proves nothing. Add tests before relying on it.' }
elseif ($failed -gt 0 -or $other -gt 0) { $verdict = 'bad'; $vTitle = 'NOT READY - some checks failed'; $vText = "$failed check(s) failed and $other did not run to a pass. Do not release until these are resolved or explicitly accepted." }
elseif (-not $base) { $verdict = 'warn'; $vTitle = 'ALL CHECKS PASSED - no earlier run to compare against'; $vText = "All $total automated checks passed. This is the first archived run, so there is no earlier record to show what changed." }
elseif ($removed.Count -gt 0 -or $cReg -gt 0) { $verdict = 'warn'; $vTitle = 'ALL CHECKS PASSED - but checks were removed since the last run'; $vText = "$($removed.Count) check(s) that existed last time are gone. Confirm each removal was intended (listed below); a deleted check can hide a lost feature." }
else { $verdict = 'good'; $vTitle = 'ALL CHECKS PASSED'; $vText = "All $total automated checks passed. Every check from the previous run is still present and still passes" + $(if ($cNew) { "; $cNew new check(s) were added and also pass." } else { ', and nothing was added.' }) }

if ($verdict -eq 'good' -and $teStatus -ne 'COMPLETE') {
    $verdict = 'warn'; $vTitle = 'ALL CHECKS PASSED - but there is no completed test-environment plan'
    $vText = "All $total automated checks passed, but $teFile is $(if ($teStatus -eq 'MISSING') {'missing'} else {'not marked STATUS: COMPLETE'}). It records which real systems this app touches and how testing is kept away from production data; finish it before releasing."
}

# ---------------------------------------------------------------- 5. HTML
$sb = New-Object System.Text.StringBuilder
function W([string]$s) { [void]$sb.AppendLine($s) }
$chip = @{ new = '<span class="chip new">NEW</span>'; regressed = '<span class="chip bad">WAS PASSING, NOW FAILS</span>'; fixed = '<span class="chip good">NOW PASSES</span>'; reworded = '<span class="chip info">REWORDED</span>'; same = ''; none = '' }
function Bar([int]$p, [int]$f, [int]$o) {
    $t = [math]::Max(1, $p + $f + $o)
    "<div class='bar' role='img' aria-label='$p passed, $f failed, $o other'><i class='g' style='width:$([math]::Round(100*$p/$t,1))%'></i><i class='r' style='width:$([math]::Round(100*$f/$t,1))%'></i><i class='y' style='width:$([math]::Round(100*$o/$t,1))%'></i></div>"
}
$baseline = if ($base) { "$(Enc $base.release) &middot; $(Enc ([datetime]$base.generatedUtc).ToString('yyyy-MM-dd')) &middot; commit $(Enc $base.commit)" } else { 'none (first archived run)' }

W '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
W "<title>$(Enc $config.projectName) - Test Report $(Enc $Release)</title><style>"
W @'
:root{--bg:#f6f7f9;--card:#fff;--ink:#1c2430;--mut:#5b6675;--line:#dfe3e8;--g:#1a7f4b;--gbg:#e4f5ec;--r:#b42318;--rbg:#fde8e6;--y:#9a6700;--ybg:#fff3cd;--b:#175cd3;--bbg:#e3edfd}
@media(prefers-color-scheme:dark){:root{--bg:#12161c;--card:#1a2029;--ink:#e6eaf0;--mut:#9aa6b6;--line:#2c3542;--g:#4cc38a;--gbg:#14382a;--r:#ff8a7e;--rbg:#40201d;--y:#f0c05a;--ybg:#3d3213;--b:#7aa7ff;--bbg:#1b2c4d}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.5 system-ui,Segoe UI,sans-serif}
main{max-width:1000px;margin:0 auto;padding:24px 16px 64px}h1{font-size:1.6rem;margin:.2rem 0}h2{font-size:1.2rem;margin:2rem 0 .6rem}
.sub{color:var(--mut);font-size:.9rem}.card{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:16px;margin:12px 0}
.banner{border-radius:10px;padding:18px 20px;border:1px solid;margin:16px 0}.banner h2{margin:0 0 .3rem;font-size:1.25rem}
.banner.good{background:var(--gbg);border-color:var(--g);color:var(--g)}.banner.warn{background:var(--ybg);border-color:var(--y);color:var(--y)}.banner.bad{background:var(--rbg);border-color:var(--r);color:var(--r)}.banner.plain{background:transparent;border-color:var(--line);color:var(--ink)}
.banner p{margin:0;color:var(--ink)}
.tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:10px}.tile{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:12px}
.tile b{display:block;font-size:1.8rem;line-height:1.1}.tile span{color:var(--mut);font-size:.85rem}
.bar{display:flex;height:12px;border-radius:6px;overflow:hidden;background:var(--line);margin:6px 0}.bar i{display:block}.bar .g{background:var(--g)}.bar .r{background:var(--r)}.bar .y{background:var(--y)}
.chip{display:inline-block;font-size:.72rem;font-weight:700;padding:1px 8px;border-radius:99px;margin-left:6px;vertical-align:middle;white-space:nowrap}
.chip.new{background:var(--bbg);color:var(--b)}.chip.good{background:var(--gbg);color:var(--g)}.chip.bad{background:var(--rbg);color:var(--r)}.chip.info{background:var(--ybg);color:var(--y)}.chip.warn{background:var(--ybg);color:var(--y)}
details.feat{background:var(--card);border:1px solid var(--line);border-radius:10px;margin:10px 0}details.feat>summary{cursor:pointer;padding:12px 16px;list-style:none}
details.feat>summary::-webkit-details-marker{display:none}details.feat>summary:before{content:'\25B8';display:inline-block;width:1em;color:var(--mut)}details[open].feat>summary:before{content:'\25BE'}
.feat .body{padding:0 16px 14px}.feat h3{font-size:.8rem;text-transform:uppercase;letter-spacing:.05em;color:var(--mut);margin:14px 0 4px}
ul.t{list-style:none;margin:0;padding:0}ul.t li{padding:6px 0;border-top:1px solid var(--line);display:flex;gap:8px;align-items:baseline}ul.t li:first-child{border-top:0}
.ok{color:var(--g);font-weight:700}.no{color:var(--r);font-weight:700}.auto{color:var(--mut);font-size:.78rem}
figure.shot{margin:8px 0 0;max-width:420px}figure.shot img{width:100%;height:auto;border:1px solid var(--line);border-radius:6px;display:block}
figure.shot figcaption{font-size:.8rem;color:var(--mut);margin-top:3px}details.shots>summary{cursor:pointer;color:var(--b);font-size:.82rem;margin-top:4px}
.shotrow{display:flex;flex-wrap:wrap;gap:12px}
figure.shot img{cursor:zoom-in}
#lb{display:none;position:fixed;top:0;right:0;bottom:0;left:0;background:rgba(0,0,0,.88);z-index:99;flex-direction:column;align-items:center;justify-content:center;padding:16px;cursor:zoom-out}
#lb.on{display:flex}#lb img{max-width:100%;max-height:calc(100vh - 80px);object-fit:contain;background:#fff;border-radius:6px}#lb p{color:#fff;margin:10px 0 0;font-size:.9rem;text-align:center}
@media print{#lb{display:none!important}}
pre{white-space:pre-wrap;background:var(--bg);border:1px solid var(--line);border-radius:6px;padding:8px;font-size:.8rem;overflow:auto}
table{border-collapse:collapse;width:100%}td,th{text-align:left;padding:6px 8px;border-top:1px solid var(--line);font-size:.9rem}
@media print{details.feat:not([open])>.body{display:block}body{background:#fff}}
'@
W '</style></head><body><main>'
W "<div class='sub'>$(Enc $config.projectName) &middot; automated test report</div><h1>$(if ($official) { 'Release ' } else { 'Unofficial run: ' })$(Enc $Release)</h1>"
W "<div class='sub'>Run $(Enc $now.ToString('yyyy-MM-dd HH:mm')) UTC &middot; commit $(Enc $snapshot.commit) on $(Enc $snapshot.branch) &middot; compared against: $baseline</div>"
$shortTag = if ($nearestTag) { "$sinceTag commit(s) after $nearestTag" } else { 'no release tag yet' }
switch ($runType) {
    'release' { $rtClass = 'good'; $rtTitle = 'OFFICIAL RELEASE RECORD'; $rtText = "A final release run on a clean, fully committed copy of the code, saved with the release. Nothing was uncommitted, so this report describes exactly commit $($snapshot.commit)." }
    'release-candidate' { $rtClass = 'good'; $rtTitle = 'OFFICIAL RELEASE CANDIDATE RECORD'; $rtText = "A release candidate run on a clean, fully committed copy of the code, saved with the release. Nothing was uncommitted, so this report describes exactly commit $($snapshot.commit). It becomes the final release record only if this exact code is released." }
    'committed' { $rtClass = 'plain'; $rtTitle = 'UNOFFICIAL RUN - all committed changes'; $rtText = "An everyday check, not a release record. Every change is committed, so this describes exactly commit $($snapshot.commit) on branch $($snapshot.branch) ($shortTag)." + $(if ($Archive) { " It was saved to history, but its label ($Release) is not a release label." } else { ' It is not saved to the release history.' }) }
    'unknown' { $rtClass = 'warn'; $rtTitle = 'UNOFFICIAL RUN - could not check the code'; $rtText = 'Git could not be read here, so this report cannot say which commit it describes or whether anything is uncommitted. It cannot be an official record.' }
    default { $rtClass = 'warn'; $rtTitle = 'UNOFFICIAL RUN - includes uncommitted changes'; $rtText = "$($dirtyLines.Count) file(s) differ from the last commit ($($snapshot.commit) on branch $($snapshot.branch), $shortTag), so this report cannot be traced to one exact commit and cannot be an official record. Commit (or discard) them and run again." }
}
W "<div class='banner $rtClass' style='padding:12px 18px;margin:10px 0'><h2 style='font-size:1.05rem'>$(Enc $rtTitle)</h2><p>$(Enc $rtText)</p>"
if ($dirty) {
    $shown = @($dirtyLines | Select-Object -First 20)
    W "<details style='margin-top:6px'><summary>Files that were not committed</summary><ul>$(($shown | ForEach-Object { "<li><code>$(Enc $_)</code></li>" }) -join '')$(if ($dirtyLines.Count -gt 20) { "<li>and $($dirtyLines.Count - 20) more</li>" })</ul></details>"
}
W '</div>'
W "<div class='banner $verdict'><h2>$(Enc $vTitle)</h2><p>$(Enc $vText)</p></div>"

# How to read this report: plain-English guidance that adapts to what this run found. The person reading may not
# be a developer, so it says what the numbers prove and what to do when something is not as expected.
$guideMode = if (-not $base) { 'first' } elseif ($failed -gt 0 -or $other -gt 0) { 'failed' } elseif ($cNew -or $removed.Count -or $cReg -or $cFix -or $cWord) { 'changed' } else { 'baseline' }
W "<div class='card' style='margin:14px 0'><h2 style='margin-top:0'>How to read this report</h2>"
W "<p style='margin:.2rem 0 .6rem'>This report exists to prove two things before anything goes to production: <b>nothing that already worked has broken</b>, and <b>nothing unintended has slipped in</b>. Every run is compared with the last saved release record ($baseline).</p>"
switch ($guideMode) {
    'baseline' { W @'
<p><b>What you are looking at: your baseline.</b> Nothing has been changed yet and every check matches the last saved record. That tells you:</p>
<ul><li>the code on this computer is what was last checked in to <code>main</code> and released;</li>
<li>the checks that just ran are the same checks that ran then, and they all still pass;</li>
<li>you are starting from a known good point.</li></ul>
<p><b>Next:</b> ask Claude Code for your change. When it says it is finished, run <code>pwsh _framework/scripts/New-TestReport.ps1</code> again. The new report is compared with the same record, so everything you did not touch should still read <i>unchanged</i>, and only what you asked for should show up as <i>new</i>.</p>
'@ }
    'changed' { W @'
<p><b>What you are looking at: a report that differs from the last release.</b> If you have not asked for a change yet, that means this code is not what was released: stop and tell the project owner. If Claude Code just made a change for you, read this report in this order:</p>
<ol><li><b>Is the banner green?</b> Red means a check is failing.</li>
<li><b>What is still the same:</b> the "unchanged &amp; still passing" tile counts everything that works exactly as it did at the last release.</li>
<li><b>What changed:</b> read every line under "What changed since the last run". Does each one describe something you asked for, and nothing more?</li>
<li><b>Results by feature:</b> the feature you asked about reads CHANGED. Every other feature should read UNCHANGED.</li></ol>
<p><b>Investigate before you go on</b> if you see anything you did not expect: a feature changed that you did not touch, a check removed or reworded, a check that passed before and fails now, or a new check for behaviour you never asked for. Copy the line into Claude Code and ask it why that changed. Do not release until you understand every difference.</p>
'@ }
    'failed' { W @'
<p><b>Something is failing.</b> Look at the red items below. If you have just had a change made, paste the failing line into Claude Code and ask it to explain and fix it <b>without weakening the check</b>. If you have not changed anything, the app was already broken: stop and tell the project owner.</p>
'@ }
    default { W @'
<p><b>There is no earlier record to compare with</b> (this is the first archived run), so this report only shows whether the checks pass today. Once a release has been archived, later reports will show what is the same, what is new and what is different.</p>
'@ }
}
W "<p class='sub' style='margin:.6rem 0 0'>More detail on every part of this report: <code>_framework/docs/TEST-REPORT-GUIDE.md</code> in this project.</p></div>"

W "<div class='tiles'>"
W "<div class='tile'><b>$total</b><span>automated checks run</span></div><div class='tile'><b style='color:var(--g)'>$passed</b><span>passed</span></div><div class='tile'><b style='color:var(--r)'>$failed</b><span>failed</span></div>"
if ($base) {
    W "<div class='tile'><b>$cSame</b><span>unchanged &amp; still passing</span></div><div class='tile'><b style='color:var(--b)'>$cNew</b><span>new since last run</span></div><div class='tile'><b style='color:$(if($removed.Count){'var(--y)'}else{'inherit'})'>$($removed.Count)</b><span>removed since last run</span></div>"
    if ($cReg) { W "<div class='tile'><b style='color:var(--r)'>$cReg</b><span>passed before, fail now</span></div>" }
    if ($cFix) { W "<div class='tile'><b style='color:var(--g)'>$cFix</b><span>failed before, pass now</span></div>" }
}
W '</div>'

# what changed
if ($base) {
    W '<h2>What changed since the last run</h2><div class="card">'
    if (-not ($cNew -or $removed.Count -or $cReg -or $cFix -or $cWord)) { W "<p style='margin:0'>Nothing. The set of checks and every result is identical to the previous run, so the tested behaviour is unchanged.</p>" }
    else {
        foreach ($grp in @(@('regressed', 'Passed before, fails now', 'bad'), @('new', 'New checks (new or extended behaviour)', 'new'), @('fixed', 'Failed before, passes now', 'good'), @('reworded', 'Same check, description reworded', 'info'))) {
            $items = @($tests | Where-Object change -eq $grp[0]); if (-not $items) { continue }
            W "<h3 style='margin:.6rem 0 .2rem'>$($grp[1]) ($($items.Count))</h3><ul class='t'>"
            foreach ($i in $items) { W "<li><span class='$(if($i.outcome -eq 'Passed'){'ok'}else{'no'})'>$(if($i.outcome -eq 'Passed'){'&#10003;'}else{'&#10007;'})</span><span><b>$(Enc $i.feature)</b> - $(Enc $i.description) <span class='auto'>($(Enc $i.layer))</span></span></li>" }
            W '</ul>'
        }
        if ($removed.Count) {
            W "<h3 style='margin:.6rem 0 .2rem'>Removed since last run ($($removed.Count))</h3><ul class='t'>"
            foreach ($i in $removed) { W "<li><span class='chip info'>GONE</span><span><b>$(Enc $i.feature)</b> - $(Enc $i.description) <span class='auto'>($(Enc $i.layer); last result: $(Enc $i.outcome))</span></span></li>" }
            W '</ul>'
        }
    }
    W '</div>'
}

# layers
W '<h2>How thoroughly each kind of check looked</h2><div class="card">'
foreach ($ls in $layerStats) {
    $lt = @($tests | Where-Object layer -eq $ls.name); $lp = @($lt | Where-Object outcome -eq 'Passed').Count; $lf = @($lt | Where-Object outcome -eq 'Failed').Count
    W "<div style='margin-bottom:12px'><b>$(Enc $ls.label)</b> <span class='sub'>- $lp of $($lt.Count) passed &middot; $([math]::Round($ls.durationMs/1000,1))s</span>$(Bar $lp $lf ($lt.Count-$lp-$lf))<div class='sub'>$(Enc $ls.explains)</div></div>"
}
W '</div>'

# features
W '<h2>Results by feature</h2>'
$featureNames = @($config.features | ForEach-Object { $_.name }) + $config.defaultFeature
foreach ($fn in $featureNames) {
    $ft = @($tests | Where-Object feature -eq $fn); $fr = @($removed | Where-Object feature -eq $fn)
    if (-not $ft -and -not $fr) { continue }
    $fp = @($ft | Where-Object outcome -eq 'Passed').Count; $ff = $ft.Count - $fp
    $fnew = @($ft | Where-Object change -eq 'new').Count; $freg = @($ft | Where-Object change -eq 'regressed').Count
    $status = if ($ff) { "<span class='chip bad'>$ff FAILING</span>" } elseif ($base -and $fnew -eq $ft.Count -and $ft.Count) { "<span class='chip new'>NEW FEATURE</span>" } elseif ($fnew -or $fr.Count) { "<span class='chip new'>CHANGED</span>" } elseif ($base) { "<span class='chip good'>UNCHANGED</span>" } else { '' }
    $open = if ($ff -or $fnew -or $fr.Count) { ' open' } else { '' }
    W "<details class='feat'$open><summary><b>$(Enc $fn)</b> $status <span class='sub'>&nbsp;$fp of $($ft.Count) checks pass</span>$(Bar $fp $ff 0)</summary><div class='body'>"
    foreach ($ls in $layerStats) {
        $lt = @($ft | Where-Object layer -eq $ls.name); if (-not $lt) { continue }
        W "<h3>$(Enc $ls.label) ($($lt.Count))</h3><ul class='t'>"
        foreach ($t in ($lt | Sort-Object description)) {
            $mark = if ($t.outcome -eq 'Passed') { "<span class='ok' title='Passed'>&#10003;</span>" } else { "<span class='no' title='$(Enc $t.outcome)'>&#10007;</span>" }
            $auto = if (-not $t.handWritten) { " <span class='auto' title='No plain-English description written yet; wording is derived from the test name'>(auto-worded)</span>" } else { '' }
            $d = ($t.description -replace '^[^:]{1,40}:\s*', '')
            $shotHtml = ''
            if ($shotsByKey.ContainsKey($t.key)) {
                $sh = $shotsByKey[$t.key]
                $openAttr = if ($t.outcome -ne 'Passed' -or $t.change -eq 'new') { ' open' } else { '' }
                $figs = ($sh | ForEach-Object { "<figure class='shot'><img tabindex='0' title='Click to enlarge' alt='$(Enc $_.caption)' src='data:image/jpeg;base64,$($_.data)'><figcaption>$(Enc $_.caption)</figcaption></figure>" }) -join ''
                $shotHtml = "<details class='shots'$openAttr><summary>&#128247; $($sh.Count) screenshot$(if($sh.Count -ne 1){'s'}) from the browser (click a picture to enlarge it)</summary><div class='shotrow'>$figs</div></details>"
            }
            W "<li>$mark<span>$(Enc $d)$auto$($chip[$t.change])$(if($t.outcome -ne 'Passed' -and $t.error){"<pre>$(Enc $t.error)</pre>"})$shotHtml</span></li>"
        }
        W '</ul>'
    }
    W '</div></details>'
}

# coverage honesty
$hw = @($tests | Where-Object handWritten).Count
W '<h2>What this report does and does not prove</h2><div class="card"><ul>'
W "<li>It proves the <b>$total automated checks listed above behaved as described</b> on the commit shown. It does not prove anything nobody wrote a check for.</li>"
$browserLayers = @($config.layers | Where-Object { $_.browser } | ForEach-Object { $_.name })
$e2e = @($tests | Where-Object { $browserLayers -contains $_.layer }).Count
W "<li>Only <b>$e2e</b> of the checks drive a real web browser end-to-end; the rest test the code and the server without a browser. Grow that number before relying on this report for screens and workflows.</li>"
foreach ($c in @($config.caveats)) { if ($c) { W "<li>$(Enc $c)</li>" } }
if ($teStatus -eq 'COMPLETE') { W "<li>A test-environment safety plan ($(Enc $teFile)) is on file: it states which real systems this app touches and how testing is kept away from production data.</li>" }
else { W "<li><b>No completed test-environment safety plan</b> ($(Enc $teFile): $(Enc $teStatus)). Until it exists, nothing here says how manual or staged testing avoids affecting production data.</li>" }
W "<li><b>You still try the new feature by hand.</b> Passing checks show nothing else broke and that the new behaviour matches what the checks describe; only a person can confirm it is what they actually wanted.</li>"
if ($hw -lt $total) { W "<li>$($total-$hw) of $total checks still use auto-worded descriptions (marked above). Give them a plain-English <code>DisplayName</code> so this report stays readable.</li>" }
W '</ul></div>'
W "<div class='sub' style='margin-top:24px'>Generated by _framework/scripts/New-TestReport.ps1 &middot; .NET $(Enc $snapshot.dotnet) on $(Enc $snapshot.machine) &middot; snapshot id $(Enc $id) &middot; report tool v$ToolVersion &middot; re-create with: <code>pwsh _framework/scripts/New-TestReport.ps1 -Release $(Enc $Release)</code></div>"
W "<div id='lb' role='dialog' aria-label='Enlarged screenshot'><img alt=''><p></p></div>"
# Click-to-enlarge for screenshots: a plain inline script, because the report must work offline with no libraries. Click or Esc closes.
W '<script>(function(){var lb=document.getElementById("lb"),im=lb.querySelector("img"),cp=lb.querySelector("p");function show(t){im.src=t.src;im.alt=t.alt;cp.textContent=t.alt;lb.className="on";}document.addEventListener("click",function(e){var t=e.target;if(t.tagName==="IMG"&&t.closest("figure.shot")){show(t);}else{lb.className="";}});document.addEventListener("keydown",function(e){var t=e.target;if(e.key==="Escape"){lb.className="";}else if(e.key==="Enter"&&t.tagName==="IMG"&&t.closest("figure.shot")){show(t);}});})();</script>'
W '</main></body></html>'

# ---------------------------------------------------------------- 6. write
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
# A small local note of this run (in the git-ignored .trx folder) that Merge-PullRequest.ps1 reads to confirm the newest
# test run was on exactly the commit being merged, with nothing uncommitted and every check passing.
$markerDir = Join-Path $OutDir '.trx'
New-Item -ItemType Directory -Path $markerDir -Force | Out-Null
[pscustomobject]@{
    commit = (GitText @('rev-parse', 'HEAD')); branch = $snapshot.branch; runType = $runType; uncommittedChanges = $dirty
    skippedRun = [bool]$SkipRun; total = $total; passed = $passed; failed = $failed; other = $other; generatedUtc = $now.ToString('o')
} | ConvertTo-Json | Set-Content (Join-Path $markerDir 'last-run.json') -Encoding utf8
$html = $sb.ToString()
Set-Content (Join-Path $OutDir 'latest.html') $html -Encoding utf8
$msg = "Report: $(Join-Path $OutDir 'latest.html')"
if ($Archive) {
    if ($dirty) { Write-Warning 'Archiving a report built from a dirty working tree: it is saved as an UNOFFICIAL run. Commit first for an official, traceable record.' }
    New-Item -ItemType Directory -Path $histDir -Force | Out-Null
    Set-Content (Join-Path $histDir "$id.html") $html -Encoding utf8
    $snapshot | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $histDir "$id.json") -Encoding utf8
    $lines = Get-ChildItem $histDir -Filter '*.json' | Sort-Object Name -Descending | ForEach-Object {
        $s = Get-Content $_.FullName -Raw | ConvertFrom-Json
        $p = @($s.tests | Where-Object outcome -eq 'Passed').Count
        $kind = switch ($s.runType) { 'release' { 'OFFICIAL release' } 'release-candidate' { 'OFFICIAL candidate' } 'committed' { 'unofficial (committed)' } 'uncommitted' { 'unofficial (uncommitted changes)' } 'unknown' { 'unofficial (git unavailable)' } default { 'before run types were recorded' } }
        "| $($s.release) | $kind | $(([datetime]$s.generatedUtc).ToString('yyyy-MM-dd')) | $($s.commit) | $p / $($s.tests.Count) | [report]($($_.BaseName).html) |"
    }
    Set-Content (Join-Path $histDir 'index.md') (@('# Archived test runs (newest first)', '', '| Release | Run type | Date (UTC) | Commit | Passed | Report |', '|---|---|---|---|---|---|') + $lines) -Encoding utf8
    $msg += "`nArchived: $(Join-Path $histDir "$id.html")  (commit history/ so the record travels with the code)"
}
Write-Host $msg
if ($shotsByKey.Count) { Write-Host ("Screenshots: {0} tests, {1:N0} KB embedded" -f $shotsByKey.Count, ($shotBytes / 1KB)) }
Write-Host "$passed/$total passed; new=$cNew removed=$($removed.Count) regressed=$cReg fixed=$cFix"
if (-not $NoOpen -and -not $env:CI -and -not $env:TF_BUILD) {
    # Open even when tests failed: the report is how a reader sees what failed.
    try { Invoke-Item (Resolve-Path (Join-Path $OutDir 'latest.html')).Path } catch { Write-Warning "Couldn't open the report in a browser: $($_.Exception.Message)" }
}
if ($failed -gt 0 -or $other -gt 0) { exit 1 }
