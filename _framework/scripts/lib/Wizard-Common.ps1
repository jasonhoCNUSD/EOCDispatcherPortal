# Shared helpers for the five step wizards (1-Setup-Computer ... 5-Finish-Project). Dot-source it:
#     . (Join-Path $PSScriptRoot 'lib\Wizard-Common.ps1')
# Not a script to run. Windows PowerShell 5.1 compatible, ASCII only.
#
# For automated tests only: set $env:WIZARD_ANSWERS to answers separated by '|' and the prompts take them
# in order instead of waiting for a person (an empty answer means "take the default").

$script:WizardAnswers = $null

function Get-ScriptedAnswer {
    if ($null -eq $script:WizardAnswers) {
        $script:WizardAnswers = New-Object System.Collections.Generic.Queue[string]
        if ($env:WIZARD_ANSWERS) { foreach ($a in ($env:WIZARD_ANSWERS -split '\|')) { $script:WizardAnswers.Enqueue($a) } }
    }
    if ($script:WizardAnswers.Count -gt 0) { return @{ Used = $true; Value = $script:WizardAnswers.Dequeue() } }
    if ($env:WIZARD_ANSWERS) { throw 'WIZARD_ANSWERS ran out of answers.' }
    return @{ Used = $false }
}

function Write-Title([string]$m) {
    Write-Host ""
    Write-Host ("=" * 64) -ForegroundColor Cyan
    Write-Host " $m" -ForegroundColor Cyan
    Write-Host ("=" * 64) -ForegroundColor Cyan
}
function Write-Step([string]$m) { Write-Host "`n==> $m" -ForegroundColor Cyan }
function Write-Ok([string]$m)   { Write-Host "    OK: $m" -ForegroundColor Green }
function Write-Skip([string]$m) { Write-Host "    already done: $m" -ForegroundColor DarkGray }
function Write-Warn([string]$m) { Write-Host "    WARNING: $m" -ForegroundColor Yellow }
function Write-Next([string]$m) { Write-Host "`nNext: $m" -ForegroundColor Green }

function Stop-Wizard([string]$Why, [string]$Next) {
    Write-Host ""
    Write-Host "STOPPED: $Why" -ForegroundColor Red
    if ($Next) { Write-Host "Next: $Next" -ForegroundColor Yellow }
    exit 1
}

# ---- questions ---------------------------------------------------------------------------------------------
function Read-Text([string]$Prompt, [string]$Default, [scriptblock]$Validate, [string]$Hint) {
    while ($true) {
        $suffix = ''; if ($Default) { $suffix = " [$Default]" }
        $s = Get-ScriptedAnswer
        if ($s.Used) { $v = $s.Value } else { $v = Read-Host "$Prompt$suffix" }
        if ([string]::IsNullOrWhiteSpace($v)) { $v = $Default }
        if ($null -eq $v) { $v = '' }
        $v = $v.Trim()
        if (-not $Validate -or (& $Validate $v)) { return $v }
        if ($Hint) { Write-Host "    $Hint" -ForegroundColor Yellow }
        if ($s.Used) { throw "Scripted answer '$v' was not accepted for: $Prompt" }
    }
}

function Read-YesNo([string]$Prompt, [bool]$DefaultYes = $true) {
    $hint = 'y/N'; if ($DefaultYes) { $hint = 'Y/n' }
    while ($true) {
        $s = Get-ScriptedAnswer
        if ($s.Used) { $v = $s.Value } else { $v = Read-Host "$Prompt ($hint)" }
        if ([string]::IsNullOrWhiteSpace($v)) { return $DefaultYes }
        if ($v -match '^(y|yes)$') { return $true }
        if ($v -match '^(n|no)$')  { return $false }
        Write-Host "    Please answer y or n." -ForegroundColor Yellow
        if ($s.Used) { throw "Scripted answer '$v' is not y or n for: $Prompt" }
    }
}

# Shows a numbered menu and returns the chosen 0-based index. Each option is a string, or "label|explanation".
function Read-Choice([string]$Prompt, [string[]]$Options, [int]$Default = 0) {
    Write-Host ""
    Write-Host $Prompt -ForegroundColor White
    for ($i = 0; $i -lt $Options.Count; $i++) {
        $parts = $Options[$i] -split '\|', 2
        $mark = ' '; if ($i -eq $Default) { $mark = '*' }
        Write-Host ("  {0} {1,2}. {2}" -f $mark, ($i + 1), $parts[0])
        if ($parts.Count -gt 1) { Write-Host ("          {0}" -f $parts[1]) -ForegroundColor DarkGray }
    }
    while ($true) {
        $s = Get-ScriptedAnswer
        if ($s.Used) { $v = $s.Value } else { $v = Read-Host "Type a number and press Enter (Enter = $($Default + 1))" }
        if ([string]::IsNullOrWhiteSpace($v)) { return $Default }
        $n = 0
        if ([int]::TryParse($v, [ref]$n) -and $n -ge 1 -and $n -le $Options.Count) { return ($n - 1) }
        Write-Host "    Choose a number from 1 to $($Options.Count)." -ForegroundColor Yellow
        if ($s.Used) { throw "Scripted answer '$v' is not a valid choice for: $Prompt" }
    }
}

# ---- git / gh / PowerShell -----------------------------------------------------------------------------------
function Update-SessionPath {
    # A tool installed after this window opened is not on its PATH yet.
    $have = @($env:Path -split ';' | Where-Object { $_ })
    foreach ($scope in 'Machine', 'User') {
        foreach ($d in ([Environment]::GetEnvironmentVariable('Path', $scope) -split ';')) { if ($d -and ($have -notcontains $d)) { $env:Path += ';' + $d; $have += $d } }
    }
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        foreach ($d in @("$env:ProgramFiles\GitHub CLI", "${env:ProgramFiles(x86)}\GitHub CLI", "$env:LOCALAPPDATA\Programs\GitHub CLI")) {
            if (Test-Path (Join-Path $d 'gh.exe')) { $env:Path += ';' + $d; break }
        }
    }
}

# Runs a program, returns its output lines, throws with the exit code if it fails. Windows PowerShell 5.1 turns a
# native command's error text into a crash under 'Stop', so relax that while it runs.
function Invoke-Native([string]$Exe, [string[]]$CmdArgs) {
    $saved = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $out = & $Exe @CmdArgs; $code = $LASTEXITCODE } finally { $ErrorActionPreference = $saved }
    if ($code -ne 0) { throw "$Exe $($CmdArgs -join ' ') failed (exit $code)." }
    return $out
}
function GitDo([string[]]$a)   { Invoke-Native 'git' $a }
function GhDo([string[]]$a)    { Invoke-Native 'gh' $a }
function GitText([string[]]$a) { ((GitDo $a) | Out-String).Trim() }
function GhText([string[]]$a)  { ((GhDo $a) | Out-String).Trim() }
function GitOk([string[]]$a) {
    $saved = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & git @a *> $null; return ($LASTEXITCODE -eq 0) } finally { $ErrorActionPreference = $saved }
}
function Get-PwshExe { if (Get-Command pwsh -ErrorAction SilentlyContinue) { return 'pwsh' } else { return 'powershell' } }

function Test-GhSignedIn {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { return $false }
    $saved = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $null = & gh auth status --hostname github.com 2>&1; return ($LASTEXITCODE -eq 0) } finally { $ErrorActionPreference = $saved }
}

# Signs in to GitHub. gh prints a one-time code and opens the browser on its own, but not every window lets it, so this
# starts gh, reads the code from its output, shows it, opens the page, and waits for the sign-in to finish.
function Connect-GitHub {
    if (Test-GhSignedIn) { return $true }
    $ghExe = (Get-Command gh -ErrorAction Stop).Source
    $out = Join-Path ([IO.Path]::GetTempPath()) ('gh-login-' + [guid]::NewGuid().ToString('N'))
    $url = 'https://github.com/login/device'
    Write-Host ''
    Write-Host '    Signing in to GitHub. A one-time code appears below; the sign-in page opens in your browser.' -ForegroundColor Yellow
    New-Item "$out.in" -ItemType File -Force | Out-Null
    $proc = Start-Process $ghExe -ArgumentList @('auth', 'login', '--hostname', 'github.com', '--git-protocol', 'https', '--web', '--skip-ssh-key') `
        -RedirectStandardInput "$out.in" -RedirectStandardOutput "$out.out" -RedirectStandardError "$out.err" -PassThru -WindowStyle Hidden
    $code = $null
    for ($i = 0; $i -lt 60 -and -not $code -and -not $proc.HasExited; $i++) {
        Start-Sleep -Milliseconds 500
        $text = ((Get-Content "$out.out", "$out.err" -Raw -ErrorAction SilentlyContinue) -join "`n")
        if ($text -match '(?i)one-time code \(([A-Z0-9]{4}-[A-Z0-9]{4})\)') { $code = $Matches[1] }
    }
    if ($code) {
        Write-Host ''
        Write-Host "    Your one-time code:  $code" -ForegroundColor Green
        Write-Host "    Go to $url (opening it now), type the code, and click Authorize." -ForegroundColor Green
        try { Set-Clipboard -Value $code } catch { }
        try { Start-Process $url } catch { Write-Host "    Open $url yourself." -ForegroundColor Yellow }
    }
    $waited = $proc.WaitForExit(840000)   # just under the 15 minutes the code is valid
    if (-not $waited) { try { Stop-Process -Id $proc.Id -Force } catch { } }
    Remove-Item "$out.in", "$out.out", "$out.err" -ErrorAction SilentlyContinue
    $global:LASTEXITCODE = 0
    return (Test-GhSignedIn)
}

# Makes sure git and gh are installed and signed in, or stops saying which wizard fixes it.
function Assert-ToolsReady([string]$SetupWizardHint) {
    Update-SessionPath
    foreach ($t in 'git', 'gh') {
        if (-not (Get-Command $t -ErrorAction SilentlyContinue)) {
            Stop-Wizard "$t is not installed (or this window was opened before it was)." "close this window and open a new one; if it is still missing, run $SetupWizardHint"
        }
    }
    if (-not (Test-GhSignedIn)) {
        if (-not (Connect-GitHub)) { Stop-Wizard 'GitHub sign-in did not finish.' 'run this wizard again (or: gh auth login)' }
    }
}

# The framework-wide settings (GitHub owner, working folder). Lives in project-template\framework-settings.json so
# moving to a new GitHub account is a one-line change. Falls back to the built-in defaults if the file is missing.
function Get-FrameworkSettings([string]$TemplateRoot) {
    $s = [pscustomobject]@{ githubOwner = 'jasonhoCNUSD'; workFolder = 'C:\CNUSDCode' }
    $f = $null
    if ($TemplateRoot) { $f = Join-Path $TemplateRoot 'framework-settings.json' }
    if ($f -and (Test-Path $f)) {
        $j = Get-Content $f -Raw | ConvertFrom-Json
        if ($j.githubOwner) { $s.githubOwner = $j.githubOwner }
        if ($j.workFolder)  { $s.workFolder  = $j.workFolder }
    }
    return $s
}

# Finds the project folder: the folder two levels above _framework\scripts.
function Get-ProjectRoot {
    # Walk up from this file (_framework\scripts\lib) to the folder that holds _framework\deploy.
    $d = $PSScriptRoot
    while ($d -and -not (Test-Path (Join-Path $d '_framework\deploy'))) { $d = Split-Path $d -Parent }
    if (-not $d) { throw 'Could not find the project folder (the one that contains _framework\deploy).' }
    return $d
}

function Get-CurrentBranch { return (GitText @('branch', '--show-current')) }

# True if there are uncommitted changes other than the auto-written prompt logs.
function Test-WorkingTreeDirty {
    return [bool](GitText @('status', '--porcelain', '--', '.', ':(exclude)_framework/prompts'))
}

# The environment names this project's app-manifest.json defines, with the placeholders still unfilled in each.
function Get-ManifestPlaceholders([string]$ProjectRoot, [string]$Environment) {
    $path = Join-Path $ProjectRoot '_framework\deploy\app-manifest.json'
    if (-not (Test-Path $path)) { return @() }
    $m = Get-Content $path -Raw | ConvertFrom-Json
    $found = New-Object System.Collections.Generic.List[string]
    $envEntry = $null
    if ($m.environments) { $envEntry = $m.environments.PSObject.Properties | Where-Object { $_.Name -ieq $Environment } | Select-Object -First 1 }
    if ($envEntry) {
        $json = $envEntry.Value | ConvertTo-Json -Depth 20
        foreach ($mt in [regex]::Matches($json, '__[A-Z0-9_]+__')) { if (-not $found.Contains($mt.Value)) { $found.Add($mt.Value) } }
    }
    return @($found)
}
