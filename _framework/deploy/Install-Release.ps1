#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Installs (or rolls back) a release package on a Test, Staging, or Production server, guiding the
    person running it through every step. Uses only what ships with Windows Server: no internet,
    no Git, no .NET SDK, no PowerShell Gallery modules.

.DESCRIPTION
    Run from inside the unzipped release package, in Windows PowerShell as Administrator:
        Unblock-File .\Install-Release.ps1          (only if the zip arrived via browser or email)
        .\Install-Release.ps1 -Environment Production

    Before the first install on a server, run the same command with -CheckOnly. It changes nothing and
    tells you what is missing and who to ask.

    If this environment's section of app-manifest.json still has __PLACEHOLDERS__ (host name, accounts), the
    script lists them and offers to open environment-values.<Environment>.json, next to this script, in Notepad.
    Fill it in, save, and it checks again; or choose to exit and come back later (the file is picked up on the
    next run). The package itself is never edited. Run it at a keyboard; without one it just reports them.

    Each step checks first, explains what it is about to do, and asks before changing anything.
    Re-running with the same package is safe: completed steps are detected and skipped.

      1. Package     verify every file's SHA-256; show version, test results, and release notes
      2. Server      IIS role; ASP.NET Core Hosting Bundle from prereqs\ (offline installer, the
                     exact version this release was tested with)
      2b. Port       for a site that does not exist yet: if the manifest's port (default 80) is taken, lists the
                     ports in use and what holds them, suggests a free one (from 8080), and asks which to use.
                     Skip the question with -Port. An existing site keeps its binding.
      3. Accounts    each app's service account exists, may run an App Pool (IIS_IUSRS), and - for a
                     normal (non-gMSA) account - the password typed from the password safe is correct
      4. Folders     <installRoot>\<app>\releases\<version>; read access for the app's account,
                     modify access on its logs folder
      5. Databases   for each database in app-manifest.json, found from the app's own
                     appsettings.<Environment>.json connection string:
                       - owned by the app (EF migrations): created if missing and brought up to
                         date, as YOU (Windows auth)
                       - owned by another system: must already exist; the install stops if it doesn't
                     then the app's account gets exactly the roles listed. Without the rights, the
                     SQL is written to a file for the DBA instead.
      6. App Pools   identity, ASPNETCORE_ENVIRONMENT, forwarded-header trust (HTTPS ends at the
                     load balancer; this server speaks HTTP only), and one question per __SECRET_<NAME>__
                     placeholder in the app's appsettings files (typed in; never stored in the package).
                     Every other setting comes from the appsettings files shipped in the package.
      6b. Manual steps  anything app-manifest.json lists under manualSteps for this environment that
                     only a person can do (for example "create the Severity values"). Each is shown,
                     and the install stops until you confirm it's done. Asked once per server.
      7. Switch      point IIS at the new release folder (the previous one stays for rollback)
      8. Check       request each app's health URL; offer an immediate rollback if it fails

    -Rollback points apps back at an earlier release folder. The database is NOT rolled back, which
    is why migrations must stay compatible with the previous release (see POLICY.md).

    Logs are written to .\logs next to this script. Passwords and secrets are never logged.

.PARAMETER Environment
    Which section of app-manifest.json to use: Test, Staging, or Production.

.PARAMETER CheckOnly
    Change nothing. Report every prerequisite the package cannot carry (accounts, SQL access, port, disk,
    load balancer) and everything the install would do, each with who to ask, and exit 0 only when
    nothing blocks the install. Safe to run on a server before the install, by the person installing.

.PARAMETER Rollback
    Switch apps back to an earlier release already on this server, instead of installing.

.PARAMETER Port
    The HTTP port for a new IIS site, instead of the manifest's port. If it is in use the installer still asks.
    The load balancer must forward to this port. Existing sites keep the binding they have.

.PARAMETER AssumeYes
    Accept the default answer for routine confirmations. Production sign-off, elevated database
    roles, and any missing password/secret are still asked for.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Test', 'Staging', 'Production')]
    [string]$Environment,
    [switch]$Rollback,
    [switch]$AssumeYes,
    [switch]$CheckOnly,
    [ValidateRange(0, 65535)]
    [int]$Port = 0
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
$PackageRoot    = $PSScriptRoot
$AllowedDbRoles = 'db_datareader', 'db_datawriter', 'EXECUTE'   # anything else needs explicit sign-off

$script:Sids       = @{}   # identity -> SID string
$script:Passwords  = @{}   # identity -> password typed this run (non-gMSA only); never written anywhere but IIS
$script:SecretValues = @{} # __SECRET_ NAME -> value typed this run, reused for every app that needs it
$script:SettingsCache = @{}
$script:SitePorts  = @{}   # new IIS site name -> port chosen for it this run
$script:Previous   = @{}   # app key -> physical path before this run's switch (for rollback)
$script:PendingDba = $false
$script:Outcome    = 'not finished'

# ===================================================================================================
# Output and prompting
# ===================================================================================================
function Write-Step([string]$m) { Write-Host "`n==> $m" -ForegroundColor Cyan }
function Write-Info([string]$m) { Write-Host "    $m" }
function Write-Ok([string]$m)   { Write-Host "    OK: $m" -ForegroundColor Green }
function Write-Warn([string]$m) { Write-Host "    WARNING: $m" -ForegroundColor Yellow }

function Confirm-Step([string]$Question, [bool]$Default = $true, [switch]$AlwaysAsk) {
    if ($AssumeYes -and -not $AlwaysAsk) { return $Default }
    $hint = if ($Default) { '[Y/n]' } else { '[y/N]' }
    $answer = (Read-Host "    $Question $hint").Trim()
    if (-not $answer) { return $Default }
    return $answer -match '^(y|yes)$'
}

function Read-Choice([string]$Prompt, [int]$Count, [int]$Default) {
    while ($true) {
        $answer = (Read-Host "    $Prompt [1-$Count, Enter for $Default]").Trim()
        if (-not $answer) { return $Default }
        $n = 0
        if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $Count) { return $n }
    }
}

function Read-Secret([string]$Prompt) {
    $secure = Read-Host "    $Prompt" -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

# ===================================================================================================
# General helpers
# ===================================================================================================
function ConvertTo-Version([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $core = (($Text.Trim() -replace '^v', '') -split '[-+\s]')[0]
    $nums = @([regex]::Matches($core, '\d+') | ForEach-Object { $_.Value } | Select-Object -First 4)
    if ($nums.Count -eq 0) { return $null }
    if ($nums.Count -eq 1) { $nums += '0' }
    return [version]($nums -join '.')
}

function Get-Props($Object) {
    if ($null -eq $Object) { return @() }
    return @($Object.PSObject.Properties)
}

function Test-PackageIntegrity([string]$Root) {
    $sums = Join-Path $Root 'SHA256SUMS.txt'
    if (-not (Test-Path $sums)) { throw 'SHA256SUMS.txt is missing - this is not a complete release package.' }
    $bad = @(); $count = 0
    foreach ($line in Get-Content $sums) {
        if ($line -notmatch '^([0-9a-fA-F]{64})\s+\*?(.+)$') { continue }
        $count++
        $file = Join-Path $Root $Matches[2].Trim()
        if (-not (Test-Path -LiteralPath $file) -or (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $Matches[1]) {
            $bad += $Matches[2].Trim()
        }
    }
    if ($count -eq 0) { throw 'SHA256SUMS.txt lists no files.' }
    return [pscustomobject]@{ Checked = $count; Bad = $bad }
}

function Test-BroadWriteAccess([string]$Path) {
    # True if Everyone, Authenticated Users, or Users can write/modify at $Path.
    $broadSids = 'S-1-1-0', 'S-1-5-11', 'S-1-5-32-545'
    $writeMask = 0x2 -bor 0x4 -bor 0x10000 -bor 0x40000 -bor 0x80000 -bor 0x40000000 -bor 0x10000000
    foreach ($ace in (Get-Acl $Path).Access) {
        if ($ace.AccessControlType -ne 'Allow') { continue }
        try { $sid = $ace.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } catch { continue }
        if ($broadSids -contains $sid -and (([int64]$ace.FileSystemRights) -band $writeMask)) { return $true }
    }
    return $false
}

function Invoke-Icacls([string[]]$Arguments) {
    & icacls.exe @Arguments | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls $($Arguments -join ' ') failed (exit $LASTEXITCODE)." }
}

# ===================================================================================================
# IIS helpers (Microsoft.Web.Administration ships with IIS - no PowerShell module needed)
# ===================================================================================================
function Get-ServerManager {
    if (-not ('Microsoft.Web.Administration.ServerManager' -as [type])) {
        Add-Type -Path (Join-Path $env:windir 'System32\inetsrv\Microsoft.Web.Administration.dll')
    }
    return New-Object Microsoft.Web.Administration.ServerManager
}

function Get-CurrentPhysicalPath($App) {
    $sm = Get-ServerManager
    $site = $sm.Sites[$App.Site]
    if (-not $site) { return $null }
    $iisApp = $site.Applications[$App.Path]
    if (-not $iisApp) { return $null }
    return [Environment]::ExpandEnvironmentVariables($iisApp.VirtualDirectories['/'].PhysicalPath)
}

function Set-AppPhysicalPath($App, [string]$Path) {
    $sm = Get-ServerManager
    $sm.Sites[$App.Site].Applications[$App.Path].VirtualDirectories['/'].PhysicalPath = $Path
    $sm.CommitChanges()
}

function Get-PoolEnvVar($Pool, [string]$Name) {
    foreach ($e in $Pool.GetCollection('environmentVariables')) { if ($e['name'] -eq $Name) { return $e['value'] } }
    return $null
}

function Set-PoolEnvVar($Pool, [string]$Name, [string]$Value) {
    $coll = $Pool.GetCollection('environmentVariables')
    foreach ($e in $coll) {
        if ($e['name'] -eq $Name) {
            if ($e['value'] -eq $Value) { return 'unchanged' }
            $e['value'] = $Value
            return 'updated'
        }
    }
    $new = $coll.CreateElement('add')
    $new['name'] = $Name
    $new['value'] = $Value
    [void]$coll.Add($new)
    return 'added'
}

function Get-InstalledHostingBundleVersions {
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    return @(Get-ItemProperty $keys -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match 'Windows Server Hosting' } |
        ForEach-Object { if ($_.DisplayName -match '(\d+\.\d+\.\d+)') { $Matches[1] } } | Select-Object -Unique)
}

function Test-AncmRegistered {
    $dll = Join-Path $env:ProgramFiles 'IIS\Asp.Net Core Module\V2\aspnetcorev2.dll'
    $cfg = Join-Path $env:windir 'System32\inetsrv\config\applicationHost.config'
    return (Test-Path $dll) -and (Test-Path $cfg) -and [bool](Select-String -Path $cfg -Pattern 'AspNetCoreModuleV2' -SimpleMatch -Quiet)
}

function Test-AppUrl([string]$Url, [string]$HostHeader = '') {
    # Any status below 400 counts as up - including a redirect to the Entra sign-in page, which a
    # server without internet access couldn't follow anyway.
    $last = $null
    for ($i = 1; $i -le 6; $i++) {
        try {
            $req = [Net.WebRequest]::Create($Url)
            $req.AllowAutoRedirect = $false
            if ($HostHeader) { $req.Host = $HostHeader }
            $req.UseDefaultCredentials = $true
            $req.Timeout = 60000
            $resp = $req.GetResponse()
            $code = [int]$resp.StatusCode
            $resp.Close()
            return [pscustomobject]@{ Ok = ($code -lt 400); Status = $code; Error = $null }
        }
        catch {
            $ex = $_.Exception
            while ($ex -and -not ($ex -is [Net.WebException])) { $ex = $ex.InnerException }
            if ($ex -and $ex.Response) {
                $code = [int]$ex.Response.StatusCode
                $ex.Response.Close()
                $last = "HTTP $code"
                if ($code -lt 500) { return [pscustomobject]@{ Ok = $false; Status = $code; Error = $last } }
            }
            else { $last = $_.Exception.Message }
        }
        Start-Sleep -Seconds 5   # first request after a switch can take a few seconds while the app starts
    }
    return [pscustomobject]@{ Ok = $false; Status = $null; Error = $last }
}

# ===================================================================================================
# SQL helpers (System.Data.SqlClient is part of .NET Framework - no SqlServer module needed)
# ===================================================================================================
function Format-SqlName([string]$Name)   { return '[' + $Name.Replace(']', ']]') + ']' }
function Format-SqlString([string]$Text) { return "N'" + $Text.Replace("'", "''") + "'" }

function Read-SettingsFile([string]$File) {
    # Flattens an appsettings file to configuration keys (Section:Key, List:0) the way ASP.NET Core
    # reads it, after removing the // and /* */ comments and trailing commas it allows.
    $text = [IO.File]::ReadAllText($File)
    $sb = New-Object Text.StringBuilder
    $i = 0; $n = $text.Length; $inString = $false
    while ($i -lt $n) {
        $c = $text[$i]
        if ($inString) {
            [void]$sb.Append($c)
            if ($c -eq '\' -and $i + 1 -lt $n) { [void]$sb.Append($text[$i + 1]); $i += 2; continue }
            if ($c -eq '"') { $inString = $false }
            $i++; continue
        }
        if ($c -eq '"') { $inString = $true; [void]$sb.Append($c); $i++; continue }
        if ($c -eq '/' -and $i + 1 -lt $n -and $text[$i + 1] -eq '/') { while ($i -lt $n -and $text[$i] -ne "`n") { $i++ }; continue }
        if ($c -eq '/' -and $i + 1 -lt $n -and $text[$i + 1] -eq '*') { $end = $text.IndexOf('*/', $i + 2); $i = if ($end -lt 0) { $n } else { $end + 2 }; continue }
        if ($c -eq ',') {
            $j = $i + 1
            while ($j -lt $n -and [char]::IsWhiteSpace($text[$j])) { $j++ }
            if ($j -lt $n -and ($text[$j] -eq '}' -or $text[$j] -eq ']')) { $i++; continue }
        }
        [void]$sb.Append($c); $i++
    }
    $flat = New-Object System.Collections.Specialized.OrderedDictionary([StringComparer]::OrdinalIgnoreCase)
    Add-FlatSettings ($sb.ToString() | ConvertFrom-Json) '' $flat
    return $flat
}

function Add-FlatSettings($Node, [string]$Prefix, $Out) {
    if ($null -eq $Node) { if ($Prefix) { $Out[$Prefix] = $null }; return }
    if ($Node -is [System.Management.Automation.PSCustomObject]) {
        foreach ($p in $Node.PSObject.Properties) { Add-FlatSettings $p.Value $(if ($Prefix) { "$Prefix`:$($p.Name)" } else { $p.Name }) $Out }
        return
    }
    if ($Node -is [array]) { for ($i = 0; $i -lt $Node.Count; $i++) { Add-FlatSettings $Node[$i] "$Prefix`:$i" $Out }; return }
    $Out[$Prefix] = $Node
}

function Get-EffectiveSettings($App) {
    # What the app will actually see on this server: appsettings.json overlaid with
    # appsettings.<ASPNETCORE_ENVIRONMENT>.json (secrets still as placeholders).
    if ($script:SettingsCache.ContainsKey($App.Key)) { return $script:SettingsCache[$App.Key] }
    $dir = Join-Path $PackageRoot "app\$($App.Key)"
    $flat = Read-SettingsFile (Join-Path $dir 'appsettings.json')
    $envFile = Join-Path $dir "appsettings.$aspEnv.json"
    if (Test-Path $envFile) { $over = Read-SettingsFile $envFile; foreach ($k in $over.Keys) { $flat[$k] = $over[$k] } }
    $script:SettingsCache[$App.Key] = $flat
    return $flat
}

function Get-DatabaseTarget([string]$DbKey) {
    # The manifest's database key IS the connection string name; the server and database come from
    # the app's own appsettings for this environment.
    $def = $manifest.databases.$DbKey
    $appKeys = @(Get-Props $def.access | ForEach-Object { $_.Name })
    if ($def.startupApp) { $appKeys = @($def.startupApp) + $appKeys }
    foreach ($key in $appKeys) {
        $app = $apps | Where-Object { $_.Key -eq $key } | Select-Object -First 1
        if (-not $app) { continue }
        $cs = (Get-EffectiveSettings $app)["ConnectionStrings:$DbKey"]
        if ($cs -and "$cs" -notmatch '^__') {
            $b = New-Object System.Data.SqlClient.SqlConnectionStringBuilder("$cs")
            return [pscustomobject]@{ ConnectionString = "$cs"; Server = $b.PSBase.DataSource; Name = $b.PSBase.InitialCatalog }
        }
    }
    throw "app-manifest.json lists database '$DbKey', but no app has a $aspEnv value for ConnectionStrings:$DbKey in its appsettings files."
}

function Remove-PoolEnvVar($Pool, [string]$Name) {
    $coll = $Pool.GetCollection('environmentVariables')
    $hit = $null
    foreach ($e in $coll) { if ($e['name'] -eq $Name) { $hit = $e } }
    if ($hit) { $coll.Remove($hit) }
}

function Open-SqlConnection([string]$ConnectionString, [string]$Database) {
    $b = New-Object System.Data.SqlClient.SqlConnectionStringBuilder($ConnectionString)
    # .PSBase: PowerShell otherwise treats the builder as a dictionary and sets keys, not properties.
    if ($Database) { $b.PSBase.InitialCatalog = $Database }
    $b.PSBase.ConnectTimeout = 15
    $cn = New-Object System.Data.SqlClient.SqlConnection($b.PSBase.ConnectionString)
    $cn.Open()
    return $cn
}

function Invoke-SqlCommand($Connection, [string]$Sql, [hashtable]$Parameters = @{}, [switch]$Row) {
    $cmd = $Connection.CreateCommand()
    $cmd.CommandText = $Sql
    $cmd.CommandTimeout = 0
    foreach ($k in $Parameters.Keys) { [void]$cmd.Parameters.AddWithValue("@$k", $Parameters[$k]) }
    if (-not $Row) { [void]$cmd.ExecuteNonQuery(); return }
    $r = $cmd.ExecuteReader()
    try {
        if (-not $r.Read()) { return $null }
        $h = @{}
        for ($i = 0; $i -lt $r.FieldCount; $i++) { $h[$r.GetName($i)] = if ($r.IsDBNull($i)) { $null } else { $r.GetValue($i) } }
        return $h
    }
    finally { $r.Close() }
}

function Split-SqlBatches([string]$Sql) {
    # sqlcmd-style GO separators (used by EF's idempotent scripts); SqlClient can't run them itself.
    return @([regex]::Split($Sql, '^\s*GO\s*(?:--.*)?$', 'Multiline, IgnoreCase') | Where-Object { $_.Trim() })
}

function New-GrantSql([string]$Login, [string]$Database, [string[]]$Roles) {
    $L  = Format-SqlName $Login
    $Ls = Format-SqlString $Login
    $lines = @(
        "-- Access for $Login on $Database (generated by Install-Release.ps1; safe to run more than once)"
        "IF NOT EXISTS (SELECT 1 FROM sys.server_principals WHERE name = $Ls)"
        "    CREATE LOGIN $L FROM WINDOWS;"
        "USE $(Format-SqlName $Database);"
        "IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = $Ls)"
        "    CREATE USER $L FOR LOGIN $L;"
    )
    foreach ($role in $Roles) {
        if ($role -eq 'EXECUTE') { $lines += "GRANT EXECUTE TO $L;" }
        else { $lines += "IF IS_ROLEMEMBER($(Format-SqlString $role), $Ls) = 0 ALTER ROLE $(Format-SqlName $role) ADD MEMBER $L;" }
    }
    return ($lines -join "`r`n")
}

# ===================================================================================================
# Steps
# ===================================================================================================
function Step-Package {
    Write-Step '1. Release package'
    $check = Test-PackageIntegrity $PackageRoot
    if ($check.Bad.Count) { throw "These files are missing or don't match their checksum - the package is damaged or was modified: $($check.Bad -join ', ')" }
    Write-Ok "All $($check.Checked) files match their checksums"

    $checker = Join-Path $PackageRoot 'Test-AppSettings.ps1'
    if (Test-Path $checker) {
        $problems = @(& $checker -Path (Join-Path $PackageRoot 'app') -ManifestPath (Join-Path $PackageRoot 'app-manifest.json') -Environment $aspEnv -PassThru |
            Where-Object { $_.Severity -eq 'ERROR' })
        if ($problems) {
            foreach ($p in $problems) { Write-Warn "$($p.File) > $($p.Key): $($p.Message)" }
            throw "The $aspEnv configuration isn't complete. Fix the appsettings files in the repo, then build a new package."
        }
        Write-Ok "Configuration for $aspEnv is complete"
    }

    Write-Info "Application : $($manifest.name)   Version: $version   Commit: $($release.commit)"
    Write-Info "Built       : $($release.builtAt) on $($release.builtOn) by $($release.builtBy)"
    Write-Info "Target      : $Environment on $env:COMPUTERNAME, install folder $($envCfg.installRoot)"
    if ($release.testsRun) {
        foreach ($t in $release.testResults) { Write-Ok "Tests passed before packaging: $($t.project)" }
    }
    else {
        Write-Warn 'This package was built with -SkipTests: the unit and integration tests were NOT run.'
        if ($Environment -eq 'Production' -and -not (Confirm-Step 'Install an untested package to PRODUCTION anyway?' $false -AlwaysAsk)) { throw 'Stopped: untested package.' }
    }
    $notes = Join-Path $PackageRoot 'RELEASE-NOTES.md'
    if (Test-Path $notes) {
        Write-Host "`n    ---- What's in this release ----" -ForegroundColor DarkCyan
        Get-Content $notes | Select-Object -First 40 | ForEach-Object { Write-Host "    $_" }
        Write-Host '    --------------------------------' -ForegroundColor DarkCyan
    }
    $ask = "Install $($manifest.name) $version to $($Environment.ToUpper()) on $env:COMPUTERNAME?"
    if (-not (Confirm-Step $ask $true -AlwaysAsk:($Environment -eq 'Production'))) { throw 'Stopped at your request.' }
}

function Step-Server {
    Write-Step '2. Server prerequisites'
    $iis = Get-WindowsFeature Web-Server
    if ($iis.Installed) { Write-Ok 'IIS is installed' }
    else {
        Write-Info 'IIS (the Web Server role) is not installed. It installs from Windows itself - no download.'
        if (-not (Confirm-Step 'Install IIS now?')) { throw 'IIS is required.' }
        try { $r = Install-WindowsFeature Web-Server -IncludeManagementTools }
        catch { throw "Installing IIS failed: $($_.Exception.Message). On hardened servers the feature files may have been removed; the server team can install it with Install-WindowsFeature -Source <path to Windows media\sources\sxs>." }
        if ("$($r.RestartNeeded)" -eq 'Yes') { Write-Warn 'Windows says a restart is needed to finish installing IIS. Restart, then run this script again.'; throw 'Restart required.' }
        Write-Ok 'IIS installed'
    }

    $hb = $release.hostingBundle
    if (-not $hb) {
        if (Test-AncmRegistered) { Write-Ok 'ASP.NET Core Module is registered (package carries no Hosting Bundle to compare against)' }
        else { throw 'The ASP.NET Core Hosting Bundle is not installed and this package does not include it. Rebuild the package without -NoHostingBundle, or have the server team install it.' }
        return
    }
    $required  = ConvertTo-Version $hb.version
    $installed = @(Get-InstalledHostingBundleVersions | Where-Object { $_ -like "$($hb.channel).*" } |
        ForEach-Object { ConvertTo-Version $_ } | Sort-Object -Descending)[0]
    $ancmOk = Test-AncmRegistered
    if ($installed -and $installed -ge $required -and $ancmOk) {
        Write-Ok "ASP.NET Core Hosting Bundle $installed installed (this release was tested with $required)"
        return
    }
    $exe = Join-Path $PackageRoot "prereqs\$($hb.file)"
    if ($installed -and $installed -ge $required) { Write-Info "Hosting Bundle $installed is installed but not registered with IIS (IIS was probably added afterwards) - it needs a repair." }
    else { Write-Info "This release needs the ASP.NET Core Hosting Bundle $required (installed: $(if ($installed) { $installed } else { 'none' }))." }

    $sig = Get-AuthenticodeSignature $exe
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
        Write-Warn "Signature check on $($hb.file): $($sig.Status) ($($sig.SignerCertificate.Subject)). Its checksum matched the package, but Windows could not fully verify the signature (common offline)."
        if (-not (Confirm-Step 'Run it anyway?' $false -AlwaysAsk)) { throw 'Stopped before installing the Hosting Bundle.' }
    }
    $otherSites = @((Get-ServerManager).Sites | Where-Object { $_.Name -notin @($apps | ForEach-Object { $_.Site }) })
    if ($otherSites) { Write-Warn "IIS will be restarted afterwards, briefly interrupting the other sites on this server: $(($otherSites | ForEach-Object { $_.Name }) -join ', ')" }
    if (-not (Confirm-Step "Install the Hosting Bundle from the package now?")) { throw 'The Hosting Bundle is required.' }

    $verb = if ($installed -and $installed -ge $required) { '/repair' } else { '/install' }
    $p = Start-Process -FilePath $exe -ArgumentList $verb, '/quiet', '/norestart' -Wait -PassThru
    if ($p.ExitCode -in 3010, 1641) { Write-Warn 'The installer asks for a Windows restart. Restart, then run this script again.'; throw 'Restart required.' }
    if ($p.ExitCode -ne 0) { throw "Hosting Bundle installer failed (exit $($p.ExitCode))." }
    Stop-Service WAS -Force
    Start-Service W3SVC
    Write-Ok "Hosting Bundle $required installed and IIS restarted"
}

function Step-Accounts {
    Write-Step '3. Service accounts'
    Add-Type -AssemblyName System.DirectoryServices.AccountManagement
    $sm = Get-ServerManager
    foreach ($identity in @($apps | ForEach-Object { $_.Identity } | Select-Object -Unique)) {
        $users = @($apps | Where-Object { $_.Identity -eq $identity } | ForEach-Object { $_.Key }) -join ', '
        Write-Info "$identity  (runs: $users)"
        try { $script:Sids[$identity] = (New-Object Security.Principal.NTAccount($identity)).Translate([Security.Principal.SecurityIdentifier]).Value }
        catch { throw "$identity doesn't exist (or this server can't see it). It's a prerequisite: ask the AD admins to create it, as listed in app-manifest.json." }
        Write-Ok 'Account exists'

        $isGmsa = $identity.EndsWith('$')
        if ($isGmsa) {
            if (Get-Command Test-ADServiceAccount -ErrorAction SilentlyContinue) {
                $name = ($identity.Split('\')[-1]).TrimEnd('$')
                if (Test-ADServiceAccount $name) { Write-Ok 'This server is allowed to use the managed service account' }
                else { throw "This server can't retrieve $identity's password. AD admins must add $env:COMPUTERNAME`$ to its PrincipalsAllowedToRetrieveManagedPassword." }
            }
            else { Write-Info '(AD PowerShell tools not installed - if the App Pool fails to start, check that this server may use this gMSA.)' }
        }
        else {
            $configured = @($apps | Where-Object { $_.Identity -eq $identity } | ForEach-Object { $sm.ApplicationPools[$_.Pool] } |
                Where-Object { $_ -and $_.ProcessModel.UserName -eq $identity })
            $needPassword = -not $configured -or (Confirm-Step 'Its password is already set in IIS. Re-enter it (only needed if it changed)?' $false)
            if ($needPassword) {
                $domain, $user = $identity.Split('\')
                $ctx = New-Object System.DirectoryServices.AccountManagement.PrincipalContext('Domain', $domain)
                for ($attempt = 1; $attempt -le 3; $attempt++) {
                    $pw = Read-Secret "Password for $identity (from the password safe)"
                    if ($ctx.ValidateCredentials($user, $pw)) { $script:Passwords[$identity] = $pw; Write-Ok 'Password verified with the domain'; break }
                    Write-Warn 'The domain rejected that password.'
                }
                if (-not $script:Passwords.ContainsKey($identity)) { throw "Could not verify the password for $identity." }
            }
            else { Write-Ok 'Keeping the password already configured' }
        }

        try { Add-LocalGroupMember -SID 'S-1-5-32-568' -Member $identity; Write-Ok 'Added to IIS_IUSRS (allowed to run an App Pool)' }
        catch {
            if ($_.FullyQualifiedErrorId -like 'MemberExists*') { Write-Ok 'Already in IIS_IUSRS' }
            else { throw "Couldn't add $identity to IIS_IUSRS: $($_.Exception.Message)" }
        }
    }
}

function Step-Folders {
    Write-Step '4. Folders and file permissions'
    $root = $envCfg.installRoot
    if (-not (Test-Path $root)) { New-Item -ItemType Directory -Path $root | Out-Null; Write-Ok "Created $root" }
    if (Test-BroadWriteAccess $root) {
        Write-Info "$root is writable by all users (inherited from the drive). Only administrators should be able to change deployed code."
        if (Confirm-Step 'Restrict it to Administrators and SYSTEM (service accounts get read access below)?') {
            Invoke-Icacls @($root, '/inheritance:r', '/grant:r', '*S-1-5-32-544:(OI)(CI)F', '*S-1-5-18:(OI)(CI)F')
            Write-Ok 'Permissions tightened'
        }
    }
    foreach ($app in $apps) {
        $sid = $script:Sids[$app.Identity]
        $logs = Join-Path $app.AppRoot 'logs'
        New-Item -ItemType Directory -Force -Path (Join-Path $app.AppRoot 'releases'), $logs | Out-Null
        Invoke-Icacls @($app.AppRoot, '/grant', "*${sid}:(OI)(CI)RX")
        Invoke-Icacls @($logs, '/grant', "*${sid}:(OI)(CI)M")
        Write-Ok "$($app.Key): $($app.Identity) can read $($app.AppRoot) and write to its logs folder"

        if ((Get-CurrentPhysicalPath $app) -eq $app.ReleaseDir) {
            Write-Ok "$($app.Key): $version is already the live release here - not copying over files in use"
            continue
        }
        $source = Join-Path $PackageRoot "app\$($app.Key)"
        & robocopy.exe $source $app.ReleaseDir /MIR /R:2 /W:2 /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "Copying $($app.Key) to $($app.ReleaseDir) failed (robocopy exit $LASTEXITCODE)." }
        Write-Ok "$($app.Key): files copied to $($app.ReleaseDir)"
    }
}

function Step-Databases {
    if (-not $databases) { return }
    Write-Step '5. Databases'
    $mode = if ($envCfg.migrationMode) { $envCfg.migrationMode } else { 'bundle' }
    foreach ($db in $databases) {
        $target = Get-DatabaseTarget $db.Key
        Write-Info "$($db.Key): $($target.Name) on $($target.Server)"
        try { $cn = Open-SqlConnection $target.ConnectionString 'master' }
        catch {
            $msg = $_.Exception.Message
            Write-Warn "Can't connect as $env:USERDOMAIN\$env:USERNAME`: $msg"
            if ($msg -match 'certificate') { Write-Info 'The SQL Server''s TLS certificate isn''t trusted by this server. The fix is a certificate from the district CA on the SQL Server.' }
            throw "Database step for $($db.Key) could not connect."
        }
        try {
            $info = Invoke-SqlCommand $cn "SELECT SUSER_SNAME() AS LoginName, IS_SRVROLEMEMBER('sysadmin') AS IsSysadmin, IS_SRVROLEMEMBER('dbcreator') AS IsDbCreator, DB_ID(@db) AS DbId" @{ db = $target.name } -Row
            $exists = $null -ne $info.DbId
            Write-Ok "Connected as $($info.LoginName)$(if (-not $exists) { " - database $($target.name) doesn't exist yet" })"

            # Owned by another system: never created here, so it has to be there already.
            if (-not $db.Def.migrations -and -not $exists) {
                throw "$($target.Name) isn't on $($target.Server). It belongs to another system - this app doesn't create it - so point ConnectionStrings:$($db.Key) in appsettings.$aspEnv.json at a server that has it, build a new package, and run this again."
            }

            # Owned by this app, through EF Core migrations.
            if ($db.Def.migrations) {
                if ($mode -eq 'bundle') {
                    $bundle = Join-Path $PackageRoot "db\$($db.Key)\efbundle.exe"
                    $what = if ($exists) { "Apply this release's database changes to $($target.name)" } else { "Create $($target.name) and apply all database changes" }
                    if (Confirm-Step "$what, as $($info.LoginName)?") {
                        & $bundle --connection $target.ConnectionString
                        if ($LASTEXITCODE -ne 0) { throw "Database changes for $($db.Key) failed (exit $LASTEXITCODE). Nothing was switched; the site is still on its previous release." }
                        Write-Ok 'Database is up to date'
                    }
                    else { Write-Warn 'Skipped. The new release may not work until its database changes are applied.'; $script:PendingDba = $true }
                }
                else {
                    $sqlFile = Join-Path $PackageRoot "db\$($db.Key)\$($db.Key).sql"
                    if (-not $exists) {
                        if (($info.IsSysadmin -eq 1 -or $info.IsDbCreator -eq 1) -and (Confirm-Step "Create the empty database $($target.name) now (server defaults)?" $false)) {
                            Invoke-SqlCommand $cn "CREATE DATABASE $(Format-SqlName $target.name);"
                            $exists = $true
                            Write-Ok "Created $($target.name)"
                        }
                    }
                    Write-Info "Database change script for review: $sqlFile (safe to run more than once)"
                    if ($exists -and (Confirm-Step "Run it now as $($info.LoginName)? Choose No if a DBA runs it." $false)) {
                        $dbConn = Open-SqlConnection $target.ConnectionString $target.Name
                        try { foreach ($batch in Split-SqlBatches (Get-Content $sqlFile -Raw)) { Invoke-SqlCommand $dbConn $batch } }
                        finally { $dbConn.Dispose() }
                        Write-Ok 'Database is up to date'
                    }
                    elseif (-not (Confirm-Step 'Has a DBA already run it against this database?' $false -AlwaysAsk)) {
                        Write-Warn "Waiting on the DBA: create $($target.name) if needed, then run $sqlFile."
                        $script:PendingDba = $true
                    }
                }
            }

            foreach ($grant in Get-Props $db.Def.access) {
                $app = $apps | Where-Object { $_.Key -eq $grant.Name } | Select-Object -First 1
                if (-not $app) { Write-Warn "access lists '$($grant.Name)', which isn't an app in the manifest - skipped."; continue }
                $roles = @($grant.Value)
                $elevated = @($roles | Where-Object { $AllowedDbRoles -notcontains $_ })
                if ($elevated) {
                    Write-Warn "The manifest gives $($app.Identity) more than read/write/execute on $($target.name): $($elevated -join ', ')"
                    if (-not (Confirm-Step 'Grant those elevated roles too?' $false -AlwaysAsk)) { $roles = @($roles | Where-Object { $AllowedDbRoles -contains $_ }) }
                }
                $sql = New-GrantSql $app.Identity $target.name $roles
                try {
                    Invoke-SqlCommand $cn $sql
                    Write-Ok "$($app.Identity): $($roles -join ', ') on $($target.name)"
                }
                catch {
                    $file = Join-Path $script:LogDir "for-DBA-grant-$($db.Key)-$($app.Key).sql"
                    Set-Content -Path $file -Value $sql -Encoding UTF8
                    Write-Warn "Couldn't grant access ($($_.Exception.GetBaseException().Message)). Give this file to the DBA: $file"
                    $script:PendingDba = $true
                }
            }
        }
        finally { $cn.Dispose() }
    }
    if ($script:PendingDba -and -not (Confirm-Step 'Some database work is still with the DBA. Switch to the new release anyway?' $false -AlwaysAsk)) {
        throw 'Stopped before switching: re-run this script once the DBA has finished (completed steps will be skipped).'
    }
}

function Step-AppPools {
    Write-Step '6. App Pools and environment variables'
    $sm = Get-ServerManager
    $warnedPlaintext = $false
    foreach ($app in $apps) {
        $pool = $sm.ApplicationPools[$app.Pool]
        if (-not $pool) { $pool = $sm.ApplicationPools.Add($app.Pool); Write-Ok "Created App Pool $($app.Pool)" }
        $pool.ManagedRuntimeVersion = ''                      # 'No Managed Code' - ASP.NET Core runs its own runtime
        $pool.ProcessModel.IdentityType = 'SpecificUser'
        $pool.ProcessModel.UserName = $app.Identity
        if ($app.Identity.EndsWith('$')) { $pool.ProcessModel.Password = '' }
        elseif ($script:Passwords.ContainsKey($app.Identity)) { $pool.ProcessModel.Password = $script:Passwords[$app.Identity] }
        $pool.ProcessModel.LoadUserProfile = $true            # keeps ASP.NET Core's data-protection keys across restarts
        Write-Ok "$($app.Pool) runs as $($app.Identity)"

        $result = Set-PoolEnvVar $pool 'ASPNETCORE_ENVIRONMENT' $aspEnv
        if ($result -ne 'unchanged') { Write-Ok "ASPNETCORE_ENVIRONMENT=$aspEnv ($result)" }

        # The load balancer ends HTTPS and forwards plain HTTP. This makes the app honour its
        # X-Forwarded-Proto/-For headers, so links, redirects and cookies use https. Safe because the
        # server's firewall only lets the load balancer reach this port (see APP-MANIFEST.md).
        $result = Set-PoolEnvVar $pool 'ASPNETCORE_FORWARDEDHEADERS_ENABLED' 'true'
        if ($result -ne 'unchanged') { Write-Ok "ASPNETCORE_FORWARDEDHEADERS_ENABLED=true ($result)" }

        # Secrets: each __SECRET_<NAME>__ in this app's appsettings becomes an App Pool environment
        # variable, which replaces the placeholder at runtime. One question per NAME, even when several
        # settings (or several apps) share it.
        # (Declared in appsettings.json, or in this environment's own file when the secret exists only there.)
        $base = Get-EffectiveSettings $app
        $secretKeys = [ordered]@{}
        foreach ($k in $base.Keys) {
            if ("$($base[$k])" -cmatch '^__SECRET_([A-Z0-9_]+)__$') {
                if (-not $secretKeys.Contains($Matches[1])) { $secretKeys[$Matches[1]] = @() }
                $secretKeys[$Matches[1]] += $k
            }
        }
        $known = @('ASPNETCORE_ENVIRONMENT', 'ASPNETCORE_FORWARDEDHEADERS_ENABLED') + @(foreach ($keys in $secretKeys.Values) { foreach ($k in $keys) { $k.Replace(':', '__') } })
        foreach ($name in $secretKeys.Keys) {
            $keys = @($secretKeys[$name])
            $envNames = @($keys | ForEach-Object { $_.Replace(':', '__') })
            if (-not $warnedPlaintext) {
                Write-Info 'Note: IIS stores App Pool environment variables unencrypted in applicationHost.config, readable by local administrators.'
                $warnedPlaintext = $true
            }
            $value = $null
            if ($script:SecretValues.ContainsKey($name)) { $value = $script:SecretValues[$name] }
            else {
                $allSet = -not @($envNames | Where-Object { -not (Get-PoolEnvVar $pool $_) })
                if ($allSet -and (Confirm-Step "$name is already set on this server. Keep it?")) { Write-Ok "$name kept"; continue }
                Write-Info "$name - used by: $($keys -join ', '). Get the $Environment value from the password safe."
                $value = Read-Secret "Value for $name (Enter to skip)"
                if ($value) { $script:SecretValues[$name] = $value }
            }
            if ($value) {
                foreach ($e in $envNames) { [void](Set-PoolEnvVar $pool $e $value) }
                Write-Ok "$name set ($($keys.Count) setting(s))"
            }
            else { Write-Warn "$name not set - the app will see the placeholder text where it needs that secret." }
            $value = $null
        }

        # Anything else set on the App Pool silently overrides the appsettings files (for example
        # values left by an older installer). Offer to remove it.
        $stale = @(foreach ($e in $pool.GetCollection('environmentVariables')) { if ($known -notcontains $e['name']) { $e['name'] } })
        if ($stale) {
            Write-Warn "$($app.Pool) has other environment variables that override its appsettings files: $($stale -join ', ')"
            if (Confirm-Step 'Remove them, so the appsettings files apply?' $false) {
                foreach ($n in $stale) { Remove-PoolEnvVar $pool $n }
                Write-Ok 'Removed'
            }
        }
    }
    $sm.CommitChanges()
    $script:Passwords.Clear()
    $script:SecretValues.Clear()
}

function Get-ConfiguredPort {
    # -Port beats the manifest's environments.<Env>.port, which beats the default (80).
    if ($script:Port) { return [int]$script:Port }
    if ($envCfg.port) { return [int]$envCfg.port }
    return 80
}

function Get-ExistingSiteNames {
    if (-not (Test-Path (Join-Path $env:windir 'System32\inetsrv\Microsoft.Web.Administration.dll'))) { return @() }
    try { return @((Get-ServerManager).Sites | ForEach-Object { $_.Name }) }
    catch { return @() }
}

function Get-PortsInUse {
    # One row per port something already uses on this server: every IIS binding (with its site and host name)
    # and every other program that listens. (IIS itself shows as System, process 4, and is covered by its bindings.)
    $rows = New-Object System.Collections.ArrayList
    if (Test-Path (Join-Path $env:windir 'System32\inetsrv\Microsoft.Web.Administration.dll')) {
        try {
            foreach ($site in (Get-ServerManager).Sites) {
                foreach ($b in $site.Bindings) {
                    if (-not $b.EndPoint) { continue }
                    $label = "IIS site '$($site.Name)' ($(if ($b.Host) { 'host name ' + $b.Host } else { 'any host name' }))"
                    [void]$rows.Add([pscustomobject]@{ Port = [int]$b.EndPoint.Port; Kind = 'IIS'; Site = $site.Name; HostName = [string]$b.Host; Label = $label })
                }
            }
        }
        catch { Write-Warn "Could not read the IIS bindings: $($_.Exception.Message)" }
    }
    try {
        foreach ($l in @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue)) {
            if ($l.OwningProcess -in 0, 4) { continue }
            $p = Get-Process -Id $l.OwningProcess -ErrorAction SilentlyContinue
            $who = if ($p) { $p.ProcessName } else { "process $($l.OwningProcess)" }
            [void]$rows.Add([pscustomobject]@{ Port = [int]$l.LocalPort; Kind = 'Program'; Site = ''; HostName = ''; Label = "program $who" })
        }
    }
    catch { Write-Warn "Could not list the programs listening on ports: $($_.Exception.Message)" }
    return @($rows)
}

function Get-PortConflicts([int]$PortNumber, $InUse) {
    # What would stop a new site for this environment from using the port: any program listening on it, or
    # another IIS site bound to it with no host name or the same host name. Our own sites are not conflicts
    # (an existing site keeps its binding).
    $mine = @($apps | ForEach-Object { $_.Site })
    $hostName = [string]$envCfg.hostName
    return @($InUse | Where-Object {
        $_.Port -eq $PortNumber -and ($_.Kind -eq 'Program' -or ($mine -notcontains $_.Site -and (-not $_.HostName -or $_.HostName -ieq $hostName)))
    })
}

function Get-SuggestedPort($InUse) {
    $used = @($InUse | ForEach-Object { $_.Port })
    foreach ($p in 8080..8999) { if ($used -notcontains $p) { return $p } }
    return $null
}

function Show-PortsInUse($InUse) {
    # Windows hands ports 49152 and up to programs on demand; listing those only adds noise (they are still
    # counted as in use when checking a port).
    $shown = @($InUse | Where-Object { $_.Kind -eq 'IIS' -or $_.Port -lt 49152 })
    Write-Info 'Ports already in use on this server:'
    foreach ($g in ($shown | Sort-Object Port | Group-Object Port)) {
        $what = (@($g.Group | ForEach-Object { $_.Label } | Select-Object -Unique)) -join '; '
        Write-Info ("  {0,5}  {1}" -f $g.Name, $what)
    }
    $hidden = @($InUse | Where-Object { $_.Kind -ne 'IIS' -and $_.Port -ge 49152 } | ForEach-Object { $_.Port } | Select-Object -Unique).Count
    if ($hidden) { Write-Info "  (plus $hidden dynamic port(s) from 49152 up, used by Windows services)" }
}

function Step-Port {
    # Runs before any site is created. Sites that already exist keep their binding; each new site gets the
    # configured port if it is free, otherwise the person installing sees what uses which port and chooses one.
    Write-Step '2b. Port for the new IIS site(s)'
    $existing = Get-ExistingSiteNames
    $new = @($apps | ForEach-Object { $_.Site } | Select-Object -Unique | Where-Object { $existing -notcontains $_ })
    if (-not $new) { Write-Ok 'The IIS site(s) already exist; their current bindings are kept'; return }
    $inUse = @(Get-PortsInUse)
    foreach ($site in $new) {
        $want = Get-ConfiguredPort
        $conflicts = @(Get-PortConflicts $want $inUse)
        if (-not $conflicts) {
            $script:SitePorts[$site] = $want
            $inUse += [pscustomobject]@{ Port = $want; Kind = 'IIS'; Site = "(this install) $site"; HostName = [string]$envCfg.hostName; Label = "site '$site' (this install)" }
            Write-Ok "Site '$site' will answer HTTP on port $want"
            continue
        }
        Write-Warn "Port $want is already used by: $((@($conflicts | ForEach-Object { $_.Label } | Select-Object -Unique)) -join '; ')"
        Write-Info ''
        Show-PortsInUse $inUse
        $suggest = Get-SuggestedPort $inUse
        Write-Info ''
        Write-Info "The site '$site' needs a port of its own. HTTPS ends at the load balancer, so any free port works, but the"
        Write-Info 'network team must point the load balancer (and the firewall rule) at the port you choose here.'
        while ($true) {
            $prompt = if ($suggest) { "Port for site '$site' [Enter for $suggest]" } else { "Port for site '$site'" }
            $answer = (Read-Host "    $prompt").Trim()
            if (-not $answer -and $suggest) { $answer = "$suggest" }
            $n = 0
            if (-not [int]::TryParse($answer, [ref]$n) -or $n -lt 1 -or $n -gt 65535) { Write-Warn 'Enter a port number between 1 and 65535.'; continue }
            $clash = @(Get-PortConflicts $n $inUse)
            if ($clash) { Write-Warn "Port $n is already used by: $((@($clash | ForEach-Object { $_.Label } | Select-Object -Unique)) -join '; '). Choose another."; continue }
            break
        }
        $script:SitePorts[$site] = $n
        $inUse += [pscustomobject]@{ Port = $n; Kind = 'IIS'; Site = "(this install) $site"; HostName = [string]$envCfg.hostName; Label = "site '$site' (this install)" }
        Write-Ok "Site '$site' will answer HTTP on port $n"
        Write-Info "Tell the network team: forward $($envCfg.hostName) to $env:COMPUTERNAME port $n. Next time, run with -Port $n or set `"port`": $n in app-manifest.json to skip this question."
    }
}

function Select-Binding([string]$SiteName) {
    # Servers speak plain HTTP only. HTTPS ends at the load balancer (POLICY.md section 8), which
    # forwards to this server's port and sets X-Forwarded-Proto; the app trusts that header.
    $hostName = $envCfg.hostName
    $port = if ($script:SitePorts.ContainsKey($SiteName)) { $script:SitePorts[$SiteName] } else { Get-ConfiguredPort }
    return [pscustomobject]@{ Protocol = 'http'; Info = "*:${port}:$hostName" }
}

function Step-ManualSteps {
    # Things the package can't do for the person installing (data to enter by hand, a group to create in
    # another system). They're decided during development and travel in app-manifest.json, so whoever
    # installs needs no knowledge of the app. Confirmed ids are remembered per server so a step is asked
    # about once, not on every release.
    $steps = @($manifest.manualSteps | Where-Object { $_ -and $_.id -and ((-not $_.environments) -or ($_.environments -contains $Environment)) })
    if (-not $steps) { return }
    $logPath = Join-Path $envCfg.installRoot 'manual-steps-confirmed.log'
    $doneIds = @()
    if (Test-Path $logPath) {
        $doneIds = @(Get-Content $logPath | ForEach-Object { $f = $_ -split "`t"; if ($f.Count -ge 3 -and $f[1] -eq $Environment) { $f[2] } })
    }
    $pending = @($steps | Where-Object { $doneIds -notcontains $_.id })
    Write-Step '6b. Steps only a person can do'
    if (-not $pending) { Write-Ok "All $($steps.Count) manual step(s) for $Environment were already confirmed on this server."; return }
    foreach ($s in $pending) {
        Write-Info ''
        Write-Info "Step '$($s.id)'$(if ($s.addedIn) { " (added in $($s.addedIn))" }):"
        Write-Info "  $($s.text)"
        if (-not (Confirm-Step "Is this done on $Environment now?" $false -AlwaysAsk)) {
            throw "Stopped: do the step above ($($s.id)), then run the installer again. It will ask again."
        }
        $line = "{0:yyyy-MM-dd HH:mm:ss}`t{1}`t{2}`t{3}" -f (Get-Date), $Environment, $s.id, "$env:USERDOMAIN\$env:USERNAME"
        Add-Content -Path $logPath -Value $line
        Write-Ok "$($s.id) confirmed"
    }
}

function Step-Switch {
    Write-Step '7. Switch IIS to the new release'
    foreach ($app in $apps) {   # root apps first, so a new site is created with its own folder
        $sm = Get-ServerManager
        $site = $sm.Sites[$app.Site]
        if (-not $site) {
            Write-Info "Creating IIS site $($app.Site)"
            $binding = Select-Binding $app.Site
            $sitePath = $app.ReleaseDir
            if ($app.Path -ne '/') { $sitePath = Join-Path $envCfg.installRoot '_siteroot'; New-Item -ItemType Directory -Force -Path $sitePath | Out-Null }
            $site = $sm.Sites.Add($app.Site, $binding.Protocol, $binding.Info, $sitePath)
            $site.ServerAutoStart = $true
            $site.Applications['/'].ApplicationPoolName = $app.Pool
            $script:Previous[$app.Key] = $null
        }
        $iisApp = $site.Applications[$app.Path]
        if (-not $iisApp) {
            $iisApp = $site.Applications.Add($app.Path, $app.ReleaseDir)
            $script:Previous[$app.Key] = $null
        }
        elseif (-not $script:Previous.ContainsKey($app.Key)) {
            $script:Previous[$app.Key] = [Environment]::ExpandEnvironmentVariables($iisApp.VirtualDirectories['/'].PhysicalPath)
        }
        $iisApp.ApplicationPoolName = $app.Pool
        $iisApp.VirtualDirectories['/'].PhysicalPath = $app.ReleaseDir
        $sm.CommitChanges()
        $from = if ($script:Previous[$app.Key]) { Split-Path $script:Previous[$app.Key] -Leaf } else { 'new' }
        Write-Ok "$($app.Key): $from -> $version"
    }
}

function Get-AppUrl($App, [switch]$Local) {
    # The address users will use, or (-Local) this server's own address, which works before DNS and the
    # load balancer exist; pair it with Get-AppHost as the Host header so IIS picks the right site.
    $b = (Get-ServerManager).Sites[$App.Site].Bindings[0]
    $hostName = if ($Local) { '127.0.0.1' } elseif ($b.Host) { $b.Host } else { 'localhost' }
    $port = $b.EndPoint.Port
    $portPart = if ($port -eq 80) { '' } else { ":$port" }
    $base = $App.Path.TrimEnd('/')
    return "$($b.Protocol)://$hostName$portPart$base$($App.HealthPath)"
}

function Get-AppHost($App) {
    return [string](Get-ServerManager).Sites[$App.Site].Bindings[0].Host
}

function Step-Check {
    Write-Step '8. Check the new release responds'
    $failed = @()
    foreach ($app in $apps) {
        $url = Get-AppUrl $app
        $r = Test-AppUrl (Get-AppUrl $app -Local) (Get-AppHost $app)
        if ($r.Ok) { Write-Ok "$($app.Key): $url answered HTTP $($r.Status) (asked from this server, so it works before DNS and the load balancer do)" ; continue }
        Write-Warn "$($app.Key): $url did not respond correctly ($($r.Error))."
        Write-Info 'Details: Event Viewer > Windows Logs > Application (source "IIS AspNetCore Module V2").'
        Write-Info 'This was asked from the server itself, so DNS and the load balancer are not the cause.'
        $prev = $script:Previous[$app.Key]
        if ($prev -and (Test-Path $prev) -and (Confirm-Step "Roll $($app.Key) back to $(Split-Path $prev -Leaf) now?" $true -AlwaysAsk)) {
            Set-AppPhysicalPath $app $prev
            Write-Ok "$($app.Key) rolled back to $(Split-Path $prev -Leaf)"
        }
        $failed += $app.Key
    }
    return $failed
}

function Step-Cleanup {
    $keep = if ($envCfg.keepReleases) { [int]$envCfg.keepReleases } else { 5 }
    foreach ($app in $apps) {
        $current = Get-CurrentPhysicalPath $app
        $old = @(Get-ChildItem (Join-Path $app.AppRoot 'releases') -Directory | Sort-Object CreationTime -Descending |
            Select-Object -Skip $keep | Where-Object { $_.FullName -ne $current -and $_.FullName -ne $script:Previous[$app.Key] })
        if ($old -and (Confirm-Step "Remove $($old.Count) old release folder(s) of $($app.Key), keeping the newest $keep?")) {
            $old | Remove-Item -Recurse -Force
            Write-Ok "Removed: $(($old | ForEach-Object { $_.Name }) -join ', ')"
        }
    }
}

function Invoke-Rollback {
    Write-Step "Roll back $($manifest.name) on $Environment"
    Write-Warn 'This switches the app files only. The database stays as it is.'
    foreach ($app in $apps) {
        $current = Get-CurrentPhysicalPath $app
        $releases = @(Get-ChildItem (Join-Path $app.AppRoot 'releases') -Directory -ErrorAction SilentlyContinue | Sort-Object CreationTime -Descending)
        if ($releases.Count -lt 2) { Write-Warn "$($app.Key): no earlier release on this server to go back to."; continue }
        Write-Info "$($app.Key) releases on this server:"
        $currentIndex = 0
        for ($i = 0; $i -lt $releases.Count; $i++) {
            $mark = if ($releases[$i].FullName -eq $current) { '   <- live now'; $currentIndex = $i } else { '' }
            Write-Info "  $($i + 1). $($releases[$i].Name)  ($($releases[$i].CreationTime.ToString('yyyy-MM-dd HH:mm')))$mark"
        }
        $default = [Math]::Min($currentIndex + 2, $releases.Count)
        $target = $releases[(Read-Choice "Switch $($app.Key) to which release?" $releases.Count $default) - 1]
        if ($target.FullName -eq $current) { Write-Ok 'That release is already live.'; continue }
        if (-not (Confirm-Step "Switch $($app.Key) from $(Split-Path $current -Leaf) to $($target.Name)?" $true -AlwaysAsk)) { continue }
        $script:Previous[$app.Key] = $current
        Set-AppPhysicalPath $app $target.FullName
        Write-Ok "$($app.Key) is now on $($target.Name)"
    }
    return (Step-Check)
}

# ===================================================================================================
# -CheckOnly: a read-only readiness report. Changes nothing on the server (apart from this run's log).
# Every finding is OK, INFO, WARN (someone must act or confirm, but the install can run) or FAIL
# (the install would stop). WARN and FAIL name who to ask.
# ===================================================================================================
$script:Findings = New-Object System.Collections.ArrayList

function Add-Finding([string]$Status, [string]$Area, [string]$Message, [string]$Who = '') {
    [void]$script:Findings.Add([pscustomobject]@{ Status = $Status; Area = $Area; Message = $Message; Who = $Who })
    switch ($Status) {
        'OK'   { Write-Ok $Message }
        'FAIL' { Write-Host "    FAIL: $Message" -ForegroundColor Red;      if ($Who) { Write-Host "          Ask: $Who" -ForegroundColor Red } }
        'WARN' { Write-Warn $Message;                                       if ($Who) { Write-Host "          Ask: $Who" -ForegroundColor Yellow } }
        default { Write-Info $Message }
    }
}

function Get-FolderSize([string]$Path) {
    if (-not (Test-Path $Path)) { return 0 }
    $sum = (Get-ChildItem $Path -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    if ($sum) { return [int64]$sum } else { return 0 }
}

function Check-Package {
    Write-Step 'Package'
    $who = 'The developer who built the package (a new package is needed)'
    try {
        $c = Test-PackageIntegrity $PackageRoot
        if ($c.Bad.Count) { Add-Finding 'FAIL' 'Package' "These files are missing or don't match their checksum: $($c.Bad -join ', ')" $who }
        else { Add-Finding 'OK' 'Package' "All $($c.Checked) files match their checksums" }
    }
    catch { Add-Finding 'FAIL' 'Package' $_.Exception.Message $who }

    $checker = Join-Path $PackageRoot 'Test-AppSettings.ps1'
    if (Test-Path $checker) {
        $problems = @(& $checker -Path (Join-Path $PackageRoot 'app') -ManifestPath (Join-Path $PackageRoot 'app-manifest.json') -Environment $aspEnv -PassThru)
        $errs = @($problems | Where-Object { $_.Severity -eq 'ERROR' })
        foreach ($p in $errs) { Add-Finding 'FAIL' 'Configuration' "$($p.File) > $($p.Key): $($p.Message)" 'The developer (fix the appsettings files in the repo, then build a new package)' }
        # Warnings about the other environments' files (e.g. "No Production value yet") aren't this install's business.
        $others = @($problems | Where-Object { $_.Severity -ne 'ERROR' -and "$($_.File)" -match 'appsettings\.([A-Za-z]+)\.json' -and $Matches[1] -ne $aspEnv })
        foreach ($p in @($problems | Where-Object { $_.Severity -ne 'ERROR' -and $others -notcontains $_ })) { Add-Finding 'WARN' 'Configuration' "$($p.File) > $($p.Key): $($p.Message)" 'The developer' }
        if (-not $errs) { Add-Finding 'OK' 'Configuration' "The $aspEnv configuration in the package is complete" }
    }
    else { Add-Finding 'WARN' 'Configuration' 'The package has no Test-AppSettings.ps1, so its configuration was not checked.' 'The developer (rebuild with the current framework)' }

    if ($script:PlaceholderList) {
        Add-Finding 'FAIL' 'Manifest' "app-manifest.json's $Environment section still has placeholders to fill in: $($script:PlaceholderList -join ', ')" 'The app owner/developer. Host name: the network team. Account names: the AD admins (see APP-MANIFEST.md)'
    }
    else { Add-Finding 'OK' 'Manifest' "app-manifest.json's $Environment section is filled in" }

    Add-Finding 'INFO' 'Package' "Application $($manifest.name), version $version, commit $($release.commit), built $($release.builtAt) on $($release.builtOn) by $($release.builtBy)"
    if ($release.testsRun) {
        foreach ($t in @($release.testResults)) { Add-Finding 'OK' 'Evidence' "Tests passed before packaging: $($t.project)" }
    }
    else {
        $st = if ($Environment -eq 'Production') { 'FAIL' } else { 'WARN' }
        Add-Finding $st 'Evidence' 'This package was built with -SkipTests: the unit and integration tests were NOT run.' 'The developer (build a package with the tests run)'
    }
    if ("$version" -like '*-dirty') {
        $st = if ($Environment -eq 'Production') { 'FAIL' } else { 'WARN' }
        Add-Finding $st 'Evidence' 'This package was built from uncommitted changes (-AllowDirty). It is for rehearsals only and cannot be traced to a commit.' 'The developer (build from a clean checkout of a release tag)'
    }
}

function Check-Server {
    Write-Step 'This server'
    $cs = $null
    try { $cs = Get-CimInstance Win32_ComputerSystem } catch { }
    if ($cs -and -not $cs.PartOfDomain) { Add-Finding 'FAIL' 'Server' "$env:COMPUTERNAME is not joined to a domain, so the CNUSD service accounts cannot be used here." 'The server team' }
    elseif ($cs) { Add-Finding 'OK' 'Server' "$env:COMPUTERNAME is joined to $($cs.Domain)" }

    $iisInstalled = $false
    try {
        $iisInstalled = [bool](Get-WindowsFeature Web-Server -ErrorAction Stop).Installed
        if ($iisInstalled) { Add-Finding 'OK' 'Server' 'IIS is installed' }
        else { Add-Finding 'INFO' 'Server' 'IIS is not installed yet. The installer adds it from Windows itself (no download); a restart may be needed.' }
    }
    catch { Add-Finding 'WARN' 'Server' 'This does not look like a Windows Server, so IIS could not be checked (the installer needs Windows Server).' 'The server team (is this the right machine?)' }

    $hb = $release.hostingBundle
    if (-not $hb) {
        if (Test-AncmRegistered) { Add-Finding 'OK' 'Server' 'ASP.NET Core Module is registered (the package carries no Hosting Bundle to compare against)' }
        else { Add-Finding 'FAIL' 'Server' 'The ASP.NET Core Hosting Bundle is not installed and the package does not include it.' 'The developer (rebuild without -NoHostingBundle) or the server team (install it)' }
    }
    else {
        $required  = ConvertTo-Version $hb.version
        $installed = @(Get-InstalledHostingBundleVersions | Where-Object { $_ -like "$($hb.channel).*" } | ForEach-Object { ConvertTo-Version $_ } | Sort-Object -Descending)[0]
        if ($installed -and $installed -ge $required -and (Test-AncmRegistered)) { Add-Finding 'OK' 'Server' "ASP.NET Core Hosting Bundle $installed is installed (this release was tested with $required)" }
        else {
            $exe = Join-Path $PackageRoot "prereqs\$($hb.file)"
            if (Test-Path $exe) { Add-Finding 'INFO' 'Server' "The installer will install the Hosting Bundle $required from the package (installed now: $(if ($installed) { $installed } else { 'none' })). IIS restarts briefly." }
            else { Add-Finding 'FAIL' 'Server' "The Hosting Bundle $required is needed but prereqs\$($hb.file) is not in the package." 'The developer (rebuild the package)' }
        }
    }

    if ($iisInstalled -and (Test-Path (Join-Path $env:windir 'System32\inetsrv\Microsoft.Web.Administration.dll'))) {
        $mine = @($apps | ForEach-Object { $_.Site })
        $others = @((Get-ServerManager).Sites | Where-Object { $mine -notcontains $_.Name } | ForEach-Object { $_.Name })
        if ($others) { Add-Finding 'INFO' 'Server' "Other IIS sites already on this server: $($others -join ', ')" }
    }

    $root = [IO.Path]::GetPathRoot($envCfg.installRoot)
    try {
        $drive = New-Object IO.DriveInfo($root)
        $need = ((Get-FolderSize (Join-Path $PackageRoot 'app')) * 2) + (Get-FolderSize (Join-Path $PackageRoot 'db')) + 1GB
        $freeGb = [math]::Round($drive.AvailableFreeSpace / 1GB, 1)
        $needGb = [math]::Round($need / 1GB, 1)
        if ($drive.AvailableFreeSpace -lt $need) { Add-Finding 'FAIL' 'Server' "Drive $root has $freeGb GB free; the install wants about $needGb GB (two copies of the app plus 1 GB spare)." 'The server team (more disk space)' }
        else { Add-Finding 'OK' 'Server' "Drive $root has $freeGb GB free (needs about $needGb GB)" }
    }
    catch { Add-Finding 'WARN' 'Server' "Could not read the free space of $root`: $($_.Exception.Message)" 'The server team' }
}

function Check-Accounts {
    Write-Step 'Service accounts'
    foreach ($identity in @($apps | ForEach-Object { $_.Identity } | Select-Object -Unique)) {
        $users = @($apps | Where-Object { $_.Identity -eq $identity } | ForEach-Object { $_.Key }) -join ', '
        if ($identity -match '__') { Add-Finding 'INFO' 'Accounts' "$identity ($users): waiting for the real account name (see the manifest finding above)"; continue }
        try { [void](New-Object Security.Principal.NTAccount($identity)).Translate([Security.Principal.SecurityIdentifier]) }
        catch { Add-Finding 'FAIL' 'Accounts' "$identity ($users) does not exist, or this server cannot see it." 'The AD admins (create the account, as listed in app-manifest.json)'; continue }
        Add-Finding 'OK' 'Accounts' "$identity exists (runs: $users)"
        if ($identity.EndsWith('$')) {
            if (Get-Command Test-ADServiceAccount -ErrorAction SilentlyContinue) {
                $name = ($identity.Split('\')[-1]).TrimEnd('$')
                if (Test-ADServiceAccount $name) { Add-Finding 'OK' 'Accounts' "This server may use the managed service account $identity" }
                else { Add-Finding 'FAIL' 'Accounts' "This server cannot retrieve $identity's password." "The AD admins (add $env:COMPUTERNAME`$ to its PrincipalsAllowedToRetrieveManagedPassword)" }
            }
            else { Add-Finding 'INFO' 'Accounts' "$identity is a gMSA, but the AD PowerShell tools are not installed, so this server's right to use it was not checked." }
        }
        else {
            Add-Finding 'WARN' 'Accounts' "$identity is a normal account: the installer will ask for its password, which this check cannot verify without you typing it." "Whoever holds $identity's password-safe entry"
        }
    }
}

function Check-Databases {
    if (-not $databases) { return }
    Write-Step 'Databases'
    $mode = if ($envCfg.migrationMode) { $envCfg.migrationMode } else { 'bundle' }
    foreach ($db in $databases) {
        try { $target = Get-DatabaseTarget $db.Key }
        catch { Add-Finding 'FAIL' 'Database' "$($db.Key): $($_.Exception.Message)" 'The developer (fix the appsettings file and build a new package)'; continue }
        Add-Finding 'INFO' 'Database' "$($db.Key): database $($target.Name) on $($target.Server), changes applied by: $(if ($db.Def.migrations) { $mode } else { 'nobody (owned by another system)' })"

        if ($db.Def.migrations) {
            $file = if ($mode -eq 'bundle') { "db\$($db.Key)\efbundle.exe" } else { "db\$($db.Key)\$($db.Key).sql" }
            if (-not (Test-Path (Join-Path $PackageRoot $file))) { Add-Finding 'FAIL' 'Database' "$file is not in the package." 'The developer (rebuild the package)' }
        }

        $cn = $null
        try { $cn = Open-SqlConnection $target.ConnectionString 'master' }
        catch {
            $msg = $_.Exception.GetBaseException().Message
            if ($msg -match 'certificate') { Add-Finding 'FAIL' 'Database' "$($db.Key): this server does not trust $($target.Server)'s TLS certificate." 'The DBA (a certificate from the district CA on the SQL Server)' }
            elseif ($msg -match 'Login failed') { Add-Finding 'FAIL' 'Database' "$($db.Key): $($target.Server) refused the login of $env:USERDOMAIN\$env:USERNAME ($msg)" 'The DBA (a login for the person running the install)' }
            else { Add-Finding 'FAIL' 'Database' "$($db.Key): cannot connect to $($target.Server): $msg" 'The DBA (is the name right, is SQL running) and the network team (firewall to the SQL port)' }
            continue
        }
        try {
            $info = Invoke-SqlCommand $cn "SELECT SUSER_SNAME() AS LoginName, IS_SRVROLEMEMBER('sysadmin') AS IsSysadmin, IS_SRVROLEMEMBER('dbcreator') AS IsDbCreator, DB_ID(@db) AS DbId, HAS_PERMS_BY_NAME(NULL, NULL, 'ALTER ANY LOGIN') AS CanLogin, ISNULL(HAS_PERMS_BY_NAME(@db, 'DATABASE', 'ALTER ANY USER'), 0) AS CanUser" @{ db = $target.Name } -Row
            $exists = $null -ne $info.DbId
            Add-Finding 'OK' 'Database' "$($db.Key): connected to $($target.Server) as $($info.LoginName)"
            $canCreate = ($info.IsSysadmin -eq 1 -or $info.IsDbCreator -eq 1)
            $canGrant  = ($info.IsSysadmin -eq 1 -or ($info.CanLogin -eq 1 -and $info.CanUser -eq 1))

            if ($exists) { Add-Finding 'OK' 'Database' "$($db.Key): database $($target.Name) exists" }
            elseif (-not $db.Def.migrations) { Add-Finding 'FAIL' 'Database' "$($target.Name) is not on $($target.Server). It belongs to another system, so this app does not create it." "The owner of that system (or the developer, if ConnectionStrings:$($db.Key) points at the wrong server)" }
            elseif ($canCreate) { Add-Finding 'INFO' 'Database' "$($db.Key): $($target.Name) does not exist yet; $($info.LoginName) may create it (the installer creates it)." }
            else { Add-Finding 'WARN' 'Database' "$($target.Name) does not exist on $($target.Server), and $($info.LoginName) may not create databases." 'The DBA (create the empty database, or give the person installing the dbcreator role)' }

            if ($db.Def.migrations -and $mode -eq 'script') { Add-Finding 'WARN' 'Database' "$($db.Key): migrationMode is 'script', so the database changes in db\$($db.Key)\$($db.Key).sql are run by a DBA (or by you, if you choose to when asked)." 'The DBA (run the script before the install, or be on hand during it)' }
            if ($db.Def.access -and (Get-Props $db.Def.access).Count) {
                if ($canGrant -and ($exists -or $canCreate)) { Add-Finding 'OK' 'Database' "$($db.Key): $($info.LoginName) can create the logins and grant the roles in the manifest" }
                else { Add-Finding 'WARN' 'Database' "$($db.Key): $($info.LoginName) cannot grant the service accounts their roles; the installer writes a script instead." 'The DBA (run the generated for-DBA-grant file, or grant the rights to the person installing)' }
            }
        }
        finally { if ($cn) { $cn.Dispose() } }
    }
}

function Check-Network {
    Write-Step 'Network, host name and load balancer'
    $port = Get-ConfiguredPort
    $hostName = $envCfg.hostName
    Add-Finding 'INFO' 'Network' "The sites will answer HTTP on port $port for host name $hostName (HTTPS ends at the load balancer)."

    $existing = Get-ExistingSiteNames
    $new = @($apps | ForEach-Object { $_.Site } | Select-Object -Unique | Where-Object { $existing -notcontains $_ })
    if (-not $new) { Add-Finding 'OK' 'Network' 'The IIS site(s) already exist; the installer keeps their current bindings, so the port is not an issue' }
    else {
        $inUse = @(Get-PortsInUse)
        $conflicts = @(Get-PortConflicts $port $inUse)
        if ($conflicts) {
            $suggest = Get-SuggestedPort $inUse
            Add-Finding 'WARN' 'Network' "Port $port is already used by $((@($conflicts | ForEach-Object { $_.Label } | Select-Object -Unique)) -join '; '). The installer will list the ports in use and ask which port to use$(if ($suggest) { " (suggested: $suggest)" }); or run it with -Port <number>. The load balancer must forward to whichever port is used." 'Whoever installs (choose a port); the network team (point the load balancer and firewall rule at it)'
            Show-PortsInUse $inUse
        }
        else { Add-Finding 'OK' 'Network' "Port $port is free on this server" }
    }

    if ($hostName -and $hostName -notmatch '__') {
        try {
            $resolved = @([Net.Dns]::GetHostAddresses($hostName) | ForEach-Object { $_.IPAddressToString })
            $local = @([Net.Dns]::GetHostAddresses($env:COMPUTERNAME) | ForEach-Object { $_.IPAddressToString })
            if (@($resolved | Where-Object { $local -contains $_ }).Count) { Add-Finding 'OK' 'Network' "$hostName resolves to this server ($($resolved -join ', '))" }
            else { Add-Finding 'INFO' 'Network' "$hostName resolves to $($resolved -join ', '), which is not this server. That is expected when it points at the load balancer; the installer's own health check uses this server directly." }
        }
        catch { Add-Finding 'WARN' 'Network' "$hostName does not resolve in DNS from this server. The installer's health check does not need it, but users will." 'The network team (DNS record and load balancer entry)' }
    }

    if ($Environment -ne 'Test') {
        Add-Finding 'WARN' 'Network' "Cannot be checked from this server: the load balancer entry for $hostName forwarding to $env:COMPUTERNAME port $port (or the port chosen at install), passing the Host and X-Forwarded-Proto headers, probing $(@($apps | ForEach-Object { $_.HealthPath })[0]), and a firewall rule admitting only the load balancer." 'The network team (confirm each item)'
    }
}

function Check-Secrets {
    Write-Step 'Values the installer will ask for'
    $names = [ordered]@{}
    foreach ($app in $apps) {
        try {
            $s = Get-EffectiveSettings $app
            foreach ($k in $s.Keys) { if ("$($s[$k])" -cmatch '^__SECRET_([A-Z0-9_]+)__$') { $names[$Matches[1]] = $true } }
        }
        catch { Add-Finding 'FAIL' 'Secrets' "Could not read the appsettings files for $($app.Key): $($_.Exception.Message)" 'The developer (rebuild the package)' }
    }
    if ($names.Count) { Add-Finding 'WARN' 'Secrets' "The installer will ask you to type $($names.Count) secret value(s) for ${Environment}: $($names.Keys -join ', '). Have each ready." 'Whoever manages the password safe (which entry holds each value)' }
    else { Add-Finding 'OK' 'Secrets' 'The app needs no secret values typed in' }

    $steps = @($manifest.manualSteps | Where-Object { $_ -and $_.id -and ((-not $_.environments) -or ($_.environments -contains $Environment)) })
    $logPath = Join-Path $envCfg.installRoot 'manual-steps-confirmed.log'
    $doneIds = @()
    if (Test-Path $logPath) { $doneIds = @(Get-Content $logPath | ForEach-Object { $f = $_ -split "`t"; if ($f.Count -ge 3 -and $f[1] -eq $Environment) { $f[2] } }) }
    foreach ($s in @($steps | Where-Object { $doneIds -notcontains $_.id })) {
        Add-Finding 'WARN' 'Manual step' "Step '$($s.id)': $($s.text) The installer stops until a person confirms it is done." 'The app owner (who does this step)'
    }
    if ($steps -and -not @($steps | Where-Object { $doneIds -notcontains $_.id })) { Add-Finding 'OK' 'Manual step' 'Every manual step for this environment was already confirmed on this server' }
}

function Invoke-CheckOnly {
    Write-Host "`nCHECK ONLY: nothing on this server will be changed. $($manifest.name) $version -> $Environment on $env:COMPUTERNAME" -ForegroundColor Cyan
    foreach ($check in 'Check-Package', 'Check-Server', 'Check-Accounts', 'Check-Databases', 'Check-Network', 'Check-Secrets') {
        try { & $check }
        catch { Add-Finding 'FAIL' $check "The check itself failed: $($_.Exception.Message)" 'The framework maintainer (this is a bug in Install-Release.ps1)' }
    }

    $fails = @($script:Findings | Where-Object { $_.Status -eq 'FAIL' })
    $warns = @($script:Findings | Where-Object { $_.Status -eq 'WARN' })
    Write-Step 'Summary'
    $todo = @($fails) + @($warns)
    if ($todo.Count) {
        Write-Info 'Before you install, these need someone:'
        foreach ($g in ($todo | Group-Object { if ($_.Who) { $_.Who } else { '(anyone)' } })) {
            Write-Host "`n    Ask: $($g.Name)" -ForegroundColor Cyan
            foreach ($f in $g.Group) { Write-Host "      [$($f.Status)] $($f.Message)" -ForegroundColor $(if ($f.Status -eq 'FAIL') { 'Red' } else { 'Yellow' }) }
        }
    }
    Write-Host ''
    Write-Info 'Not checked by this report (nothing on this server can see them):'
    Write-Info '  - that a typed-in password or secret is right (the installer verifies a service-account password with the domain when you type it)'
    Write-Info '  - the load balancer, its health probe, DNS on the network, and the firewall in front of this server'
    Write-Info '  - that users can sign in through the load balancer'
    $script:CheckBlockers = $fails.Count
    if ($fails.Count) { return "check complete: NOT READY, $($fails.Count) blocker(s) and $($warns.Count) item(s) needing a person" }
    elseif ($warns.Count) { return "check complete: no blockers; $($warns.Count) item(s) need a person (listed above)" }
    return 'check complete: ready to install'
}

# ===================================================================================================
# Main
# ===================================================================================================
# ---------------------------------------------------------------------------------------------------
# Values the developer left as __PLACEHOLDERS__ in this environment's manifest section (host name, accounts).
# The package must not be edited (every file is checked against SHA256SUMS.txt), so they are filled in a separate
# file next to this script, environment-values.<Environment>.json, and substituted in memory.
# ---------------------------------------------------------------------------------------------------
function Get-PlaceholderTokens($Cfg) {
    return @([regex]::Matches(($Cfg | ConvertTo-Json -Depth 10), '__[A-Z0-9_]+__') | ForEach-Object { $_.Value } | Select-Object -Unique)
}

function Read-EnvironmentValues([string]$Path) {
    $values = @{}
    if (-not (Test-Path $Path)) { return $values }
    try { $json = Get-Content $Path -Raw | ConvertFrom-Json }
    catch { Write-Warn "$Path is not valid JSON (usually a missing quote or an extra comma); fix it in Notepad."; return $values }
    foreach ($p in Get-Props $json) { if ($p.Name -match '^__[A-Z0-9_]+__$') { $values[$p.Name] = [string]$p.Value } }
    return $values
}

function Get-ValueProblem([string]$Token, [string]$Value, [string]$CfgJson) {
    # $null when the value is usable, otherwise what is wrong with it.
    $v = "$Value".Trim()
    if (-not $v) { return 'not filled in yet' }
    if ($v -match '__' -or $v -match '\s') { return 'must not contain spaces or "__"' }
    if ($Token -match 'HOSTNAME__$' -and $v -notmatch '^[A-Za-z0-9][A-Za-z0-9.\-]*$') { return 'must be a plain host name such as app.cnusd.k12.ca.us (no http://, no port, no slash)' }
    if ($CfgJson.Contains('\\' + $Token) -and $v -match '[\\/]') { return 'enter the account name only; the domain before the backslash is already in the manifest' }
    return $null
}

function Get-UnfilledValues($Tokens, $Values, [string]$CfgJson) {
    return @(foreach ($t in $Tokens) {
        $problem = Get-ValueProblem $t $Values[$t] $CfgJson
        if ($problem) { [pscustomobject]@{ Token = $t; Problem = $problem } }
    })
}

function Write-EnvironmentValuesFile([string]$Path, $Tokens, $Values) {
    # Creates the file, or adds the names it lacks; values already typed are kept.
    $o = [ordered]@{
        _instructions = "Put each value between the empty quotes, save, close Notepad. Host name: the DNS name people use, from the network team. Account: the name only, WITHOUT the domain (the manifest already adds CNUSD\), from the AD admins. Do not put passwords here. Keep the quotes and commas."
    }
    foreach ($t in $Tokens) { $o[$t] = $(if ($Values.ContainsKey($t)) { $Values[$t] } else { '' }) }
    Set-Content -Path $Path -Value ($o | ConvertTo-Json) -Encoding UTF8
}

function Merge-EnvironmentValues($Cfg, $Values) {
    $json = $Cfg | ConvertTo-Json -Depth 10
    foreach ($t in @($Values.Keys)) {
        $enc = ConvertTo-Json -InputObject ([string]$Values[$t].Trim())
        $json = $json.Replace($t, $enc.Substring(1, $enc.Length - 2))
    }
    return $json | ConvertFrom-Json
}

function Invoke-EnvironmentValuesPrompt([string]$ValuesPath, $Tokens, [string]$CfgJson) {
    # Loops until every value is usable. Returns the values, or throws if the person chooses to exit.
    $default = 1
    while ($true) {
        $values = Read-EnvironmentValues $ValuesPath
        $problems = @(Get-UnfilledValues $Tokens $values $CfgJson)
        if (-not $problems) { return $values }
        Write-Warn "These $Environment values from app-manifest.json still need filling in:"
        foreach ($p in $problems) { Write-Info ("  {0}  - {1}" -f $p.Token, $p.Problem) }
        Write-Info ''
        Write-Info 'The package itself must not be edited (the installer checks it against checksums), so the values go in a'
        Write-Info "separate file next to this script:  $ValuesPath"
        Write-Info '  1. Open that file in Notepad and fill them in'
        Write-Info '  2. Check again (I have filled them in)'
        Write-Info '  3. Exit the installer (nothing has been changed on this server)'
        $pick = Read-Choice 'Which?' 3 $default
        if ($pick -eq 3) { throw "Stopped at your request: the $Environment values are not filled in yet ($ValuesPath). Fill them in, then run the same command again; it picks the file up." }
        if ($pick -eq 1) {
            Write-EnvironmentValuesFile $ValuesPath $Tokens $values
            Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$ValuesPath`""
            Read-Host '    Save the file, close Notepad, then press Enter to check it again' | Out-Null
            $default = 2
        }
    }
}

$script:LogDir = Join-Path $PackageRoot 'logs'
New-Item -ItemType Directory -Force -Path $script:LogDir | Out-Null
$logFile = Join-Path $script:LogDir (($(if ($CheckOnly) { 'Check-Release-' } else { 'Install-Release-' }) + "$Environment-") + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
Start-Transcript -Path $logFile | Out-Null
$exitCode = 0
try {
    foreach ($f in 'app-manifest.json', 'release.json') {
        if (-not (Test-Path (Join-Path $PackageRoot $f))) { throw "$f not found next to this script - run it from inside an unzipped release package." }
    }
    try { $manifest = Get-Content (Join-Path $PackageRoot 'app-manifest.json') -Raw | ConvertFrom-Json }
    catch { throw "app-manifest.json isn't valid JSON - usually a missing } or an extra comma. Open it in VS Code, which underlines the exact spot in red." }
    $release  = Get-Content (Join-Path $PackageRoot 'release.json') -Raw | ConvertFrom-Json
    $envCfg   = $manifest.environments.$Environment
    if (-not $envCfg) { throw "app-manifest.json has no '$Environment' section." }
    $placeholders = Get-PlaceholderTokens $envCfg
    if ($placeholders) {
        $valuesPath = Join-Path $PackageRoot "environment-values.$Environment.json"
        $cfgJson = $envCfg | ConvertTo-Json -Depth 10
        $values = Read-EnvironmentValues $valuesPath
        $unfilled = @(Get-UnfilledValues $placeholders $values $cfgJson)
        if ($unfilled -and [Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
            $values = Invoke-EnvironmentValuesPrompt $valuesPath $placeholders $cfgJson
            $unfilled = @()
        }
        if ($unfilled) {
            $names = @($unfilled | ForEach-Object { $_.Token })
            if ($CheckOnly) { $script:PlaceholderList = $names }   # reported by the check, together with everything else
            else { throw "app-manifest.json's $Environment section still has placeholders to fill in: $($names -join ', '). Run this in a normal PowerShell window and it offers to open Notepad for them (see INSTALL-RUNBOOK.md)." }
        }
        else {
            $envCfg = Merge-EnvironmentValues $envCfg $values
            Write-Info "Using these $Environment values from ${valuesPath}:"
            foreach ($t in $placeholders) { Write-Info ("  {0} = {1}" -f $t, $values[$t].Trim()) }
        }
    }
    if (-not $envCfg.installRoot) { throw "app-manifest.json: environments.$Environment needs 'installRoot'." }
    $version  = $release.version
    # Usually the environment's own name; aspnetcoreEnvironment overrides it for projects whose
    # files use another name (e.g. appsettings.Testing.json for "Test").
    $aspEnv   = if ($envCfg.aspnetcoreEnvironment) { $envCfg.aspnetcoreEnvironment } else { $Environment }

    $apps = @(foreach ($p in Get-Props $manifest.apps) {
        $a = $p.Value
        $path = if ($a.path) { $a.path } else { '/' }
        $health = if ($a.healthPath) { $a.healthPath } else { '/' }
        $identity = $envCfg.identities.($p.Name)
        if (-not $identity) {
            if (-not $CheckOnly) { throw "app-manifest.json: environments.$Environment.identities has no account for app '$($p.Name)'." }
            Add-Finding 'FAIL' 'Manifest' "environments.$Environment.identities has no account for app '$($p.Name)'." 'The developer (app-manifest.json)'
            $identity = '__MISSING__'
        }
        $appRoot = Join-Path $envCfg.installRoot $p.Name
        [pscustomobject]@{
            Key = $p.Name; Site = $a.site; Path = $path; HealthPath = $health
            Pool = "$($manifest.name)-$($p.Name)"; Identity = $identity
            AppRoot = $appRoot; ReleaseDir = Join-Path $appRoot "releases\$version"
        }
    }) | Sort-Object { $_.Path.Length }
    $apps = @($apps)
    $databases = @(foreach ($p in Get-Props $manifest.databases) { [pscustomobject]@{ Key = $p.Name; Def = $p.Value } })

    if ($CheckOnly -and $Rollback) { throw '-CheckOnly and -Rollback cannot be combined.' }
    if ($CheckOnly) {
        $script:Outcome = Invoke-CheckOnly
        if ($script:CheckBlockers) { $exitCode = 1 }
    }
    elseif ($Rollback) {
        $failed = Invoke-Rollback
        $script:Outcome = if ($failed) { "rollback done; check failed for: $($failed -join ', ')" } else { 'rolled back' }
    }
    else {
        Step-Package
        Step-Server
        Step-Port
        Step-Accounts
        Step-Folders
        Step-Databases
        Step-AppPools
        Step-ManualSteps
        Step-Switch
        $failed = Step-Check
        if ($failed) { $script:Outcome = "installed, but the check failed for: $($failed -join ', ')"; $exitCode = 2 }
        else { $script:Outcome = 'installed and responding'; Step-Cleanup }
    }
}
catch {
    $script:Outcome = "STOPPED: $($_.Exception.Message)"
    Write-Host "`n$($script:Outcome)" -ForegroundColor Red
    $exitCode = 1
}
finally {
    $script:Passwords.Clear()
    $script:SecretValues.Clear()
    if (-not $CheckOnly -and $envCfg -and $envCfg.installRoot -and (Test-Path $envCfg.installRoot)) {
        $record = "{0:yyyy-MM-dd HH:mm:ss}`t{1}`t{2}`t{3}`t{4}`t{5}" -f (Get-Date), $Environment, $(if ($Rollback) { 'rollback' } else { $version }), $release.commit, "$env:USERDOMAIN\$env:USERNAME", $script:Outcome
        Add-Content -Path (Join-Path $envCfg.installRoot 'deployments.log') -Value $record
    }
    Write-Host "`nResult: $($script:Outcome)" -ForegroundColor $(if ($exitCode -eq 0) { 'Green' } else { 'Yellow' })
    Write-Host "Log: $logFile"
    Stop-Transcript | Out-Null
}
exit $exitCode
