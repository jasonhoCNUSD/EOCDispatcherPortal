<#
.SYNOPSIS
    One-time per-machine setup: installs Git, the GitHub CLI (gh), the .NET SDK, VS Code, and the VS Code
    extensions this project's workflow depends on, then fills in this PC's local settings.
    Safe to re-run - every step checks whether it's already done before doing it.

.DESCRIPTION
    Part of this project's onboarding scripts (see _framework/docs/ADVANCED.md).
    This script does NOT clone this project (it lives inside it - _framework/docs/1-setup-computer.md covers
    installing Git by hand and cloning). It clones the framework repos beside it, and never handles
    secrets itself - setup-secrets.ps1 does. verify-setup.ps1 is the next step.

    Requires winget (ships with Windows 10 2004+ / Windows 11) and must run from an elevated
    or non-elevated PowerShell - winget installs per-user by default, no admin needed for
    any of these packages.

    At the end it runs _framework\scripts\setup-secrets.ps1, which asks for this PC's own values (such as which
    SQL Server you develop against) and the app's secrets - whatever the appsettings files mark with
    __ASK_ and __SECRET_ placeholders (_framework/docs/CONFIGURATION.md).

.PARAMETER SkipLocalSettings
    Don't run _framework\scripts\setup-secrets.ps1 at the end.
#>
param(
    [switch]$SkipLocalSettings,
    [switch]$SkipGitHubSignIn   # the 1-Setup-Computer wizard signs in itself, showing the code
)

$ErrorActionPreference = 'Stop'

function Write-Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Write-Ok($msg)   { Write-Host "    OK: $msg" -ForegroundColor Green }
function Write-Skip($msg) { Write-Host "    skip: $msg" -ForegroundColor DarkGray }
function Write-Warn($msg) { Write-Host "    WARNING: $msg" -ForegroundColor Yellow }

function Install-WingetPackage {
    param([string]$Id, [string]$DisplayName)
    $installed = winget list --id $Id --source winget 2>$null | Select-String -SimpleMatch $Id
    if ($installed) {
        Write-Skip "$DisplayName already installed"
        return
    }
    Write-Step "Installing $DisplayName ($Id)..."
    winget install --id $Id -e --source winget --accept-package-agreements --accept-source-agreements
    Write-Ok "$DisplayName installed"
}

Write-Step "Checking winget is available"
if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    throw "winget not found. Install 'App Installer' from the Microsoft Store, then re-run this script."
}
Write-Ok "winget found"

# --- Git ---------------------------------------------------------------------------------
Install-WingetPackage -Id "Git.Git" -DisplayName "Git"

# --- GitHub CLI --------------------------------------------------------------------------
# `gh` opens pull requests and checks their status from the terminal (and lets Claude Code do it when asked).
Install-WingetPackage -Id "GitHub.cli" -DisplayName "GitHub CLI"

# --- .NET SDK (version this repo targets - see global.json) ------------------------------
# Check global.json rather than hardcoding, so this script stays correct if the project's
# target framework moves. CLAUDE.md's "Tech stack" line is the human-readable twin of this.
$globalJsonPath = Join-Path $PSScriptRoot "..\..\global.json"
$sdkMajor = "10"
if (Test-Path $globalJsonPath) {
    $sdkVersion = (Get-Content $globalJsonPath -Raw | ConvertFrom-Json).sdk.version
    if ($sdkVersion) { $sdkMajor = ($sdkVersion -split '\.')[0] }
}
Install-WingetPackage -Id "Microsoft.DotNet.SDK.$sdkMajor" -DisplayName ".NET $sdkMajor SDK"

# --- VS Code -------------------------------------------------------------------------------
Install-WingetPackage -Id "Microsoft.VisualStudioCode" -DisplayName "Visual Studio Code"

# --- VS Code extensions --------------------------------------------------------------------
# `code` needs a fresh shell/PATH after a brand-new VS Code install; if this is the very
# first run on this machine, re-run the script once if the extension installs below fail.
Write-Step "Installing VS Code extensions"
if (-not (Get-Command code -ErrorAction SilentlyContinue)) {
    Write-Host "    'code' command not found yet (new install needs a fresh terminal)." -ForegroundColor Yellow
    Write-Host "    Close this terminal, open a new one, and re-run this script to finish extension setup." -ForegroundColor Yellow
}
else {
    $extensions = @(
        @{ Id = "anthropic.claude-code";              Name = "Claude Code" }
        @{ Id = "ms-dotnettools.csdevkit";             Name = "C# Dev Kit" }
        @{ Id = "GitHub.vscode-pull-request-github";   Name = "GitHub Pull Requests and Issues" }
    )
    foreach ($ext in $extensions) {
        code --install-extension $ext.Id --force | Out-Null
        Write-Ok "$($ext.Name) extension installed/updated"
    }
}

# --- Git identity ----------------------------------------------------------------------
Write-Step "Checking Git identity (git config user.name / user.email)"
$gitName  = git config --global user.name  2>$null
$gitEmail = git config --global user.email 2>$null
if (-not $gitName)  { $gitName  = Read-Host "Git user.name not set. Enter your full name" ; git config --global user.name "$gitName" }
else                { Write-Skip "user.name already set: $gitName" }
if (-not $gitEmail) { $gitEmail = Read-Host "Git user.email not set. Enter your CNUSD email" ; git config --global user.email "$gitEmail" }
else                { Write-Skip "user.email already set: $gitEmail" }

# --- CNUSD network TLS fix ---------------------------------------------------------------
# See ENVIRONMENT-SETUP.md section 7 (org-wide AI-Development-Standards template) for why this is
# needed: CNUSD's TLS-inspecting proxy presents its own cert, which Git's bundled CA list
# doesn't trust but Windows' own trust store does.
Write-Step "Applying CNUSD network TLS fix (git config http.sslBackend schannel)"
git config --global http.sslBackend schannel
Write-Ok "Git will now use the Windows certificate store"

# --- GitHub CLI sign-in ---------------------------------------------------------------------
# One browser sign-in per computer. A new install is not on this window's PATH yet, so refresh it first.
# Never stops the setup: without it everything still works, you just cannot open pull requests from the terminal.
Write-Step "Signing in to the GitHub CLI (gh auth login)"
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
if ($SkipGitHubSignIn) { Write-Skip 'left to the caller' }
elseif (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    Write-Warn "gh is not available in this window yet. Close this terminal, open a new one, and re-run this script to finish the GitHub CLI sign-in."
}
else {
    # Windows PowerShell 5.1 turns a native command's error text into a crash under 'Stop', so relax it for gh.
    $savedEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $null = & gh auth status --hostname github.com 2>&1
        if ($LASTEXITCODE -eq 0) { Write-Skip "already signed in to GitHub" }
        else {
            Write-Host "    A browser window opens: sign in to GitHub and approve the GitHub CLI." -ForegroundColor Yellow
            & gh auth login --hostname github.com --git-protocol https --web --skip-ssh-key
            if ($LASTEXITCODE -eq 0) { Write-Ok "Signed in to the GitHub CLI" }
            else { Write-Warn "GitHub CLI sign-in did not finish. Everything else still works. Run 'gh auth login' yourself when you want to open pull requests from the terminal." }
        }
    }
    finally { $ErrorActionPreference = $savedEap }
    $global:LASTEXITCODE = 0
}

# --- Standard local working folder -------------------------------------------------------
# Fixed, predictable, no-spaces path for every project's working copy. Avoids two real
# problems: OneDrive-synced folders can hold file locks that block renames/moves mid-task,
# and paths with spaces (e.g. under "OneDrive - Corona-Norco...") trip up some POSIX-style
# tools (MSYS/Git Bash flag parsing, Node/npm). Every project clones under here from now on.
Write-Step "Setting up standard working folder C:\CNUSDCode"
if (-not (Test-Path "C:\CNUSDCode")) {
    New-Item -ItemType Directory -Path "C:\CNUSDCode" | Out-Null
    Write-Ok "Created C:\CNUSDCode"
}
else {
    Write-Skip "C:\CNUSDCode already exists"
}

# --- Framework repos ---------------------------------------------------------------------
# /framework-sync, Update-ProjectTools.ps1 and verify-setup.ps1 expect project-template and .github
# to sit next to this project in C:\CNUSDCode. A failed clone (no access yet, or no sign-in) only warns.
Write-Step "Making sure the framework repos are cloned next to this project"
foreach ($repo in 'project-template', '.github') {
    $dest = Join-Path 'C:\CNUSDCode' $repo
    if (Test-Path (Join-Path $dest '.git')) { Write-Skip "$repo already cloned"; continue }
    git clone "https://github.com/jasonhoCNUSD/$repo.git" $dest
    if ($LASTEXITCODE -eq 0) { Write-Ok "$repo cloned to $dest" }
    else { Write-Warn "Could not clone $repo. Ask to be added as a collaborator, then run: git clone https://github.com/jasonhoCNUSD/$repo.git $dest" }
}

# --- This PC's local settings ------------------------------------------------------------------
# The per-developer values (__ASK_) and secrets (__SECRET_) the app needs, read from its appsettings
# files - see _framework/docs/CONFIGURATION.md. setup-secrets.ps1 does the asking; re-run it any time.
Write-Step "Your local settings (per-developer values and secrets)"
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
if ($SkipLocalSettings) { Write-Skip 'Skipped (-SkipLocalSettings). Run _framework\scripts\setup-secrets.ps1 when ready.' }
elseif (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    Write-Host '    dotnet not found yet (the SDK was just installed). Open a new terminal and run _framework\scripts\setup-secrets.ps1.' -ForegroundColor Yellow
}
else { & (Join-Path $PSScriptRoot 'setup-secrets.ps1') }

Write-Host "`nMachine bootstrap complete." -ForegroundColor Cyan
Write-Host "Next: get added as a GitHub collaborator (see _framework/docs/1-setup-computer.md), then clone the repo into C:\CNUSDCode and run _framework\scripts\verify-setup.ps1."
