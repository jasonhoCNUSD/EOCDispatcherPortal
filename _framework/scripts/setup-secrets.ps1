<#
.SYNOPSIS
    Fills in this PC's local settings: the per-developer values and the secrets the app needs to run.
    Safe to re-run; press Enter to keep anything already set.

.DESCRIPTION
    Part of this project's onboarding scripts (see _framework/docs/GETTING-STARTED.md at the repo root).
    What it asks comes from the appsettings files themselves (_framework/docs/CONFIGURATION.md):

      __ASK_<NAME>__     in appsettings.Development.json - a value that differs per developer, such
                         as which SQL Server you develop against. Asked once per NAME, shown as you type.
      __SECRET_<NAME>__  in appsettings.json (or appsettings.Development.json) - a secret. Asked once per NAME (even if several settings
                         use it), hidden as you type. Paste it from the enterprise password safe.

    Answers are stored with `dotnet user-secrets`: on this PC only, for this project only, never in
    the repo, and only used when the app runs in Development. Values are never printed.

    Afterwards it tests each database connection with your Windows login and says whether the
    database exists and whether you can create it.

    The test suite (_framework\scripts\verify-setup.ps1) needs none of this; it's for running the app itself.

.PARAMETER SkipConnectionTest
    Don't test database connections.
#>
param([switch]$SkipConnectionTest)

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function Write-Ok($msg)   { Write-Host "    OK: $msg" -ForegroundColor Green }
function Write-Skip($msg) { Write-Host "    $msg" -ForegroundColor DarkGray }
function Write-Warn($msg) { Write-Host "    WARNING: $msg" -ForegroundColor Yellow }

# --- reading appsettings the way ASP.NET Core does (comments and trailing commas allowed) ----------
function Read-SettingsFile([string]$File) {
    $flat = New-Object System.Collections.Specialized.OrderedDictionary([StringComparer]::OrdinalIgnoreCase)
    if (-not (Test-Path $File)) { return $flat }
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

function Get-UserSecretNames([string]$Project) {
    # Names only. (No 2>$null: on Windows PowerShell 5.1 redirected stderr from a native command
    # becomes a terminating error.)
    $names = @()
    foreach ($line in @(& dotnet user-secrets list --project $Project)) { if ($line -match '^(.+?) = ') { $names += $Matches[1] } }
    return $names
}

function Get-CurrentAskValue([string]$Name, $Uses) {
    # The value you gave for __ASK_<Name>__ last time, recovered from the stored setting by matching it against
    # its template (for example "Server=__ASK_SQLSERVER__;Database=..." gives back just the server name).
    # Only ever used for __ASK_ values, which are not secret; secrets are never read back or shown.
    foreach ($use in $Uses) {
        $pattern = '^' + [regex]::Escape($use.Template) + '$'
        foreach ($t in @([regex]::Matches($use.Template, '__ASK_([A-Z0-9_]+)__') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)) {
            $pattern = $pattern.Replace([regex]::Escape("__ASK_$($t)__"), "(?<$t>.+?)")
        }
        foreach ($line in @(& dotnet user-secrets list --project $use.Project.Csproj)) {
            if ($line -match '^(.+?) = (.*)$' -and $Matches[1] -eq $use.Key) {
                $m = [regex]::Match($Matches[2], $pattern)
                if ($m.Success -and $m.Groups[$Name].Success) { return $m.Groups[$Name].Value }
            }
        }
    }
    return $null
}

function Test-DevSqlConnection([string]$ConnectionString) {
    # Connects to master as YOU (Windows auth) and reports what you're allowed to do.
    try { $b = New-Object System.Data.SqlClient.SqlConnectionStringBuilder($ConnectionString) }
    catch { return [pscustomobject]@{ Ok = $false; Error = "can't be tested here ($($_.Exception.Message))" } }
    # .PSBase: PowerShell otherwise treats the builder as a dictionary and reads/writes keys, not properties.
    $database = $b.PSBase.InitialCatalog
    $b.PSBase.InitialCatalog = 'master'
    $b.PSBase.ConnectTimeout = 10
    $cn = New-Object System.Data.SqlClient.SqlConnection($b.PSBase.ConnectionString)
    try {
        $cn.Open()
        $cmd = $cn.CreateCommand()
        $cmd.CommandText = "SELECT SUSER_SNAME(), IS_SRVROLEMEMBER('sysadmin'), IS_SRVROLEMEMBER('dbcreator'), DB_ID(@db), HAS_PERMS_BY_NAME(@db, 'DATABASE', 'ALTER')"
        [void]$cmd.Parameters.AddWithValue('@db', $database)
        $r = $cmd.ExecuteReader(); [void]$r.Read()
        $result = [pscustomobject]@{ Ok = $true; Error = $null; Server = $b.PSBase.DataSource; Database = $database; Login = $r.GetString(0)
            CanCreate = ($r.GetValue(1) -eq 1) -or ($r.GetValue(2) -eq 1); Exists = -not $r.IsDBNull(3); CanAlter = ($r.GetValue(4) -eq 1) }
        $r.Close()
        return $result
    }
    catch {
        $msg = $_.Exception.GetBaseException().Message
        if ($msg -match 'certificate') { $msg += ' (the SQL Server''s certificate isn''t trusted by this PC; for development, adding TrustServerCertificate=True to the Development connection string is acceptable)' }
        return [pscustomobject]@{ Ok = $false; Error = $msg }
    }
    finally { $cn.Dispose() }
}

# --- which projects, and what they ask for -----------------------------------------------------------
$projects = @(Get-ChildItem $repoRoot -Recurse -Filter '*.csproj' |
    Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' -and (Get-Content $_.FullName -Raw) -match 'Sdk="Microsoft\.NET\.Sdk\.Web"' -and (Test-Path (Join-Path $_.DirectoryName 'appsettings.json')) } |
    ForEach-Object {
        $base = Read-SettingsFile (Join-Path $_.DirectoryName 'appsettings.json')
        $dev  = Read-SettingsFile (Join-Path $_.DirectoryName 'appsettings.Development.json')
        $effective = New-Object System.Collections.Specialized.OrderedDictionary([StringComparer]::OrdinalIgnoreCase)
        foreach ($k in $base.Keys) { $effective[$k] = $base[$k] }
        foreach ($k in $dev.Keys)  { $effective[$k] = $dev[$k] }
        [pscustomobject]@{ Csproj = $_.FullName; Name = $_.BaseName; Effective = $effective
            HasSecretsId = (Get-Content $_.FullName -Raw) -match '<UserSecretsId>' }
    })

$askKeys = [ordered]@{}      # NAME -> list of @{Project; Key; Template}
$secretKeys = [ordered]@{}   # NAME -> list of @{Project; Key}
foreach ($p in $projects) {
    foreach ($k in $p.Effective.Keys) {
        $v = "$($p.Effective[$k])"
        foreach ($m in [regex]::Matches($v, '__ASK_([A-Z0-9_]+)__')) {
            if (-not $askKeys.Contains($m.Groups[1].Value)) { $askKeys[$m.Groups[1].Value] = @() }
            $askKeys[$m.Groups[1].Value] += [pscustomobject]@{ Project = $p; Key = $k; Template = $v }
        }
        if ($v -cmatch '^__SECRET_([A-Z0-9_]+)__$') {
            if (-not $secretKeys.Contains($Matches[1])) { $secretKeys[$Matches[1]] = @() }
            $secretKeys[$Matches[1]] += [pscustomobject]@{ Project = $p; Key = $k }
        }
    }
}
if (-not $askKeys.Count -and -not $secretKeys.Count) {
    Write-Host 'This project has no __ASK_ or __SECRET_ settings - nothing to fill in.' -ForegroundColor Green
    return
}
foreach ($p in $projects) {
    if (-not $p.HasSecretsId) { throw "$($p.Name) has no UserSecretsId. One-time project fix: dotnet user-secrets init --project `"$($p.Csproj)`" (then commit the .csproj change)." }
}
$alreadySet = @{}
foreach ($p in $projects) { $alreadySet[$p.Csproj] = Get-UserSecretNames $p.Csproj }

# --- per-developer values (__ASK_) --------------------------------------------------------------------
$answers = @{}
# Plain-English help for the per-developer values every project uses. Other names just show where they are used.
$askHelp = @{
    SQLSERVER = @(
        'The host name of the SQL Server you develop against (just the name, no "Server=" or database).',
        'Examples:  localhost   .\SQLEXPRESS   (localdb)\MSSQLLocalDB   DO-SQL-1',
        'Not sure? Use localhost if SQL Server is installed on this PC, otherwise ask your DBA which server to use.'
    )
}
if ($askKeys.Count) { Write-Host "`nValues for this PC (shown as you type):" -ForegroundColor Cyan }
foreach ($name in $askKeys.Keys) {
    $uses = @($askKeys[$name])
    $allSet = -not @($uses | Where-Object { $alreadySet[$_.Project.Csproj] -notcontains $_.Key })
    Write-Host "`n  $name" -ForegroundColor White
    if ($askHelp.ContainsKey($name)) { foreach ($line in $askHelp[$name]) { Write-Host "    $line" -ForegroundColor Gray } }
    Write-Skip "used by: $(($uses | ForEach-Object { $_.Key } | Select-Object -Unique) -join ', ')"
    $hint = if ($allSet) { 'already set - Enter keeps it' } else { 'Enter skips it for now' }
    $current = Get-CurrentAskValue $name $uses
    if ($current) { Write-Host "    Current value: " -NoNewline -ForegroundColor Gray; Write-Host $current -ForegroundColor Yellow }
    $answer = (Read-Host "    Value ($hint)").Trim()
    if ($answer) { $answers[$name] = $answer }
}
$tested = @{}
foreach ($name in $askKeys.Keys) {
    foreach ($use in $askKeys[$name]) {
        # A setting can hold several __ASK_ tokens; it's written once all of them were answered this run.
        $tokens = @([regex]::Matches($use.Template, '__ASK_([A-Z0-9_]+)__') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
        if (@($tokens | Where-Object { -not $answers.ContainsKey($_) }).Count) { continue }
        $id = "$($use.Project.Csproj)|$($use.Key)"
        if ($tested.ContainsKey($id)) { continue }
        $value = $use.Template
        foreach ($t in $tokens) { $value = $value.Replace("__ASK_$($t)__", $answers[$t]) }
        & dotnet user-secrets set $use.Key $value --project $use.Project.Csproj | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "dotnet user-secrets set failed for $($use.Key)." }
        $tested[$id] = $value
        Write-Ok "$($use.Project.Name): $($use.Key) set"
    }
}

# --- secrets (__SECRET_) ------------------------------------------------------------------------------
if ($secretKeys.Count) {
    Write-Host "`nSecrets (hidden as you type) - pull each from the enterprise password safe:" -ForegroundColor Cyan
}
foreach ($name in $secretKeys.Keys) {
    $uses = @($secretKeys[$name])
    $allSet = -not @($uses | Where-Object { $alreadySet[$_.Project.Csproj] -notcontains $_.Key })
    Write-Host "`n  $name" -ForegroundColor White
    Write-Skip "used by: $(($uses | ForEach-Object { $_.Key } | Select-Object -Unique) -join ', ')"
    $hint = if ($allSet) { 'already set - Enter keeps it' } else { 'Enter skips it for now' }
    $secure = Read-Host -Prompt "    Value ($hint)" -AsSecureString
    $plain = [System.Net.NetworkCredential]::new('', $secure).Password
    if ([string]::IsNullOrWhiteSpace($plain)) { Write-Skip $(if ($allSet) { 'kept' } else { 'skipped' }); continue }
    foreach ($use in $uses) {
        & dotnet user-secrets set $use.Key $plain --project $use.Project.Csproj | Out-Null
        if ($LASTEXITCODE -ne 0) { $plain = $null; throw "dotnet user-secrets set failed for $($use.Key)." }
    }
    $plain = $null
    Write-Ok "$name set ($($uses.Count) setting(s))"
}

# --- database connections ---------------------------------------------------------------------------
if (-not $SkipConnectionTest) {
    $connections = @()
    foreach ($p in $projects) {
        foreach ($k in $p.Effective.Keys) {
            if ($k -notlike 'ConnectionStrings:*') { continue }
            $id = "$($p.Csproj)|$k"
            $value = if ($tested.ContainsKey($id)) { $tested[$id] } else { "$($p.Effective[$k])" }
            if ($value -match '__[A-Z0-9_]+__') { continue }   # not filled in yet
            $connections += [pscustomobject]@{ Key = $k; Value = $value }
        }
    }
    $connections = @($connections | Sort-Object Value -Unique)
    if ($connections) { Write-Host "`nChecking database connections with your Windows login:" -ForegroundColor Cyan }
    foreach ($c in $connections) {
        $r = Test-DevSqlConnection $c.Value
        $label = $c.Key.Substring('ConnectionStrings:'.Length)
        if (-not $r.Ok) { Write-Warn "$label - $($r.Error)"; continue }
        if ($r.Exists -and $r.CanAlter) { Write-Ok "$label - $($r.Database) on $($r.Server): connected as $($r.Login); you can apply database changes" }
        elseif ($r.Exists)              { Write-Ok "$label - $($r.Database) on $($r.Server): connected as $($r.Login) (read/write only; that's fine unless you change its schema)" }
        elseif ($r.CanCreate)           { Write-Ok "$label - $($r.Database) doesn't exist yet on $($r.Server); 'dotnet ef database update' will create it" }
        else { Write-Warn "$label - $($r.Database) doesn't exist on $($r.Server) and you can't create databases. Ask the DBA for dbcreator, or for an empty $($r.Database) with you as db_owner." }
    }
}

Write-Host "`nStored on this PC (names only):" -ForegroundColor Cyan
foreach ($p in $projects) {
    Write-Host "  $($p.Name)"
    foreach ($n in Get-UserSecretNames $p.Csproj) { Write-Host "    $n" }
}
