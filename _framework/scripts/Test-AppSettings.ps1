<#
.SYNOPSIS
    Checks that every appsettings file in this repo follows the framework's configuration rules,
    so setup and deployment can work out on their own what to ask and what to fill in.

.DESCRIPTION
    The rules (_framework/docs/CONFIGURATION.md has the full explanation):

      appsettings.json                   the shape of the configuration. Values that are the same
                                         everywhere are written in full. Values that differ per
                                         environment are "__ENV__". Secrets are "__SECRET_<NAME>__".
      appsettings.<Environment>.json     the real value of every "__ENV__" setting for that
                                         environment (Development, Test, Staging, Production).
                                         A secret may be declared here as "__SECRET_<NAME>__" when
                                         it exists in only that environment, but never as a real value.
                                         Staging is required once the project declares it (a
                                         Staging section in the manifest, or an appsettings.Staging.json).
      appsettings.Development.json       may use "__ASK_<NAME>__" (whole value or part of one) for
                                         values that differ per developer, such as their SQL Server.

    Same placeholder name = one question: every setting that holds __SECRET_SVC_PASSWORD__ gets the
    single value typed for it.

    Runs automatically before every push (_framework/githooks/pre-push) and in CI. Run it yourself, or have
    Claude run it, after any change to an appsettings file.

    ERRORs fail the check (exit code 1). WARNINGs are shown but don't fail it, except that
    -Environment turns "this environment still needs values" into an error: the deploy wizard uses
    that before installing to an environment.

.PARAMETER Path
    Repo root to search for appsettings.json files. Defaults to the repo this script is in.

.PARAMETER Environment
    Also require that this environment's settings are complete (errors, not warnings).

.PARAMETER ManifestPath
    _framework\deploy\app-manifest.json to cross-check databases against (default: the repo's, if present).

.PARAMETER PassThru
    Return the findings as objects instead of printing them (used by other scripts).

.EXAMPLE
    .\_framework\scripts\Test-AppSettings.ps1
.EXAMPLE
    .\_framework\scripts\Test-AppSettings.ps1 -Environment Production
#>
[CmdletBinding()]
param(
    [string]$Path,
    [string]$Environment,
    [string]$ManifestPath,
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
if (-not $Path) { $Path = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path }

$SecretKeyPattern = '(?i)(password|passwd|pwd|secret|apikey|accesskey|privatekey|token)$'
$EnvWordPattern   = '(?i)(^|[^a-z])(test|tst|stage|staging|dev|prod|production)([^a-z]|$)'
$StandardEnvs     = 'Development', 'Test', 'Production'
$NoiseSections    = '^(Logging|Serilog):'   # commonly tuned per environment; not worth warning about
$AccountKeyNames  = 'ServiceAccountUser', 'ServiceAccount', 'AccountName', 'UserName', 'User', 'UserId', 'Account'

# ---------------------------------------------------------------------------------------------------
# Reading JSON the way ASP.NET Core does (it allows // and /* */ comments and trailing commas;
# Windows PowerShell's ConvertFrom-Json doesn't, so strip them first, outside of strings).
# ---------------------------------------------------------------------------------------------------
function Read-SettingsFile([string]$File) {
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
        if ($c -eq '/' -and $i + 1 -lt $n -and $text[$i + 1] -eq '*') {
            $end = $text.IndexOf('*/', $i + 2)
            $i = if ($end -lt 0) { $n } else { $end + 2 }
            continue
        }
        if ($c -eq ',') {
            $j = $i + 1
            while ($j -lt $n -and [char]::IsWhiteSpace($text[$j])) { $j++ }
            if ($j -lt $n -and ($text[$j] -eq '}' -or $text[$j] -eq ']')) { $i++; continue }
        }
        [void]$sb.Append($c); $i++
    }
    try { $json = $sb.ToString() | ConvertFrom-Json }
    catch { throw "$File is not valid JSON: $($_.Exception.Message)" }
    $flat = New-Object System.Collections.Specialized.OrderedDictionary([StringComparer]::OrdinalIgnoreCase)
    Add-FlatSettings $json '' $flat
    return $flat
}

function Add-FlatSettings($Node, [string]$Prefix, $Out) {
    # Flattens to configuration keys exactly as ASP.NET Core sees them: Section:Key, Array:0, ...
    if ($null -eq $Node) { if ($Prefix) { $Out[$Prefix] = $null }; return }
    if ($Node -is [System.Management.Automation.PSCustomObject]) {
        foreach ($p in $Node.PSObject.Properties) {
            $key = if ($Prefix) { "$Prefix`:$($p.Name)" } else { $p.Name }
            Add-FlatSettings $p.Value $key $Out
        }
        return
    }
    if ($Node -is [array]) {
        for ($i = 0; $i -lt $Node.Count; $i++) { Add-FlatSettings $Node[$i] "$Prefix`:$i" $Out }
        return
    }
    $Out[$Prefix] = $Node
}

# ---------------------------------------------------------------------------------------------------
# Findings
# ---------------------------------------------------------------------------------------------------
$findings = New-Object System.Collections.Generic.List[object]
function Add-Finding([string]$Severity, [string]$Project, [string]$File, [string]$Key, [string]$Message, [string]$Fix = '') {
    $findings.Add([pscustomobject]@{ Severity = $Severity; Project = $Project; File = $File; Key = $Key; Message = $Message; Fix = $Fix })
}

function Get-Leaf([string]$Key) { return ($Key -split ':')[-1] }
function Test-IsSecretKey([string]$Key, $Value) {
    if ($Value -is [bool] -or $Value -is [int] -or $Value -is [long] -or $Value -is [double]) { return $false }
    return (Get-Leaf $Key) -match $SecretKeyPattern
}
function Get-AccountFor($Flat, [string]$Key) {
    # The account a secret belongs to: a sibling setting such as ServiceAccountUser, if it holds a real name.
    $parent = if ($Key.Contains(':')) { $Key.Substring(0, $Key.LastIndexOf(':')) } else { '' }
    foreach ($n in $AccountKeyNames) {
        $sibling = if ($parent) { "$parent`:$n" } else { $n }
        if ($Flat.Contains($sibling)) {
            $v = "$($Flat[$sibling])"
            if ($v -and $v -notmatch '^__') { return (($v -split '\\')[-1] -split '@')[0] }
        }
    }
    return $null
}
function ConvertTo-PlaceholderName([string]$Text) { return (($Text -replace '[^A-Za-z0-9]+', '_').Trim('_')).ToUpperInvariant() }
function Get-SuggestedName($Flat, [string]$Key) {
    # Rule: name a secret after what it belongs to - the account for a password, the system otherwise -
    # so every setting holding the same secret gets the same name, and it's asked once.
    $leaf = Get-Leaf $Key
    $account = Get-AccountFor $Flat $Key
    if ($account -and $leaf -match '(?i)(password|passwd|pwd)$') { return "$(ConvertTo-PlaceholderName $account)_PASSWORD" }
    $parts = $Key -split ':'
    $owner = if ($parts.Count -ge 2) { ConvertTo-PlaceholderName $parts[-2] } else { '' }
    $what = ConvertTo-PlaceholderName ($leaf -creplace '([a-z0-9])([A-Z])', '$1_$2')
    return (@($owner, $what) | Where-Object { $_ }) -join '_'
}
function Test-HasValueFor($Flat, [string]$Key) {
    # A key counts as set if it has a real value, or if it has children (an object or array).
    if ($Flat.Contains($Key) -and "$($Flat[$Key])" -ne '__ENV__') { return $true }
    foreach ($k in $Flat.Keys) { if ($k.StartsWith("$Key`:", [StringComparison]::OrdinalIgnoreCase)) { return $true } }
    return $false
}
function Test-IsDeclared($Base, [string]$Key) {
    if ($Base.Contains($Key)) { return $true }
    $parts = $Key -split ':'
    for ($i = $parts.Count - 1; $i -ge 1; $i--) {
        $ancestor = ($parts[0..($i - 1)]) -join ':'
        if ($Base.Contains($ancestor)) { return $true }   # e.g. "AccessGroupDns": "__ENV__" declared, env sets AccessGroupDns:0
    }
    return $false
}
function Get-ArrayLengths($Flat) {
    $lengths = @{}
    foreach ($k in $Flat.Keys) {
        $parts = $k -split ':'
        for ($i = 1; $i -lt $parts.Count; $i++) {
            if ($parts[$i] -match '^\d+$') {
                $prefix = ($parts[0..($i - 1)]) -join ':'
                $len = [int]$parts[$i] + 1
                if (-not $lengths.ContainsKey($prefix) -or $lengths[$prefix] -lt $len) { $lengths[$prefix] = $len }
            }
        }
    }
    return $lengths
}

function Test-ConnectionString([string]$Project, [string]$File, [string]$Key, [string]$Value, [string]$EnvName) {
    if ($Value -match '^__[A-Z0-9_]+__$') { return }
    if ($Value -match '(?i)(^|;)\s*(password|pwd)\s*=') {
        Add-Finding 'ERROR' $Project $File $Key 'This connection string contains a password (a SQL login). The framework uses Windows authentication only.' 'Use "Integrated Security=True" and remove User ID/Password; the app connects as its service account.'
    }
    elseif ($Value -match '(?i)(^|;)\s*(user id|uid|user)\s*=') {
        Add-Finding 'ERROR' $Project $File $Key 'This connection string signs in with a SQL user name. The framework uses Windows authentication only.' 'Use "Integrated Security=True" and remove User ID.'
    }
    if ($Value -notmatch '(?i)(^|;)\s*(integrated security|trusted_connection)\s*=\s*(true|sspi|yes)') {
        Add-Finding 'ERROR' $Project $File $Key 'This connection string doesn''t use Windows authentication.' 'Add "Integrated Security=True".'
    }
    if ($EnvName -eq 'Production' -and $Value -match '(?i)trustservercertificate\s*=\s*true') {
        Add-Finding 'WARNING' $Project $File $Key 'Production skips checking the SQL Server''s certificate (TrustServerCertificate=True).' 'Ask for a district-CA certificate on that SQL Server, then remove TrustServerCertificate=True.'
    }
}

# ---------------------------------------------------------------------------------------------------
# Check one project folder
# ---------------------------------------------------------------------------------------------------
function Test-ProjectSettings([string]$Dir) {
    $project = Split-Path $Dir -Leaf
    $baseFile = Join-Path $Dir 'appsettings.json'
    $base = Read-SettingsFile $baseFile
    $envFiles = @(Get-ChildItem $Dir -Filter 'appsettings.*.json' | Where-Object { $_.Name -match '^appsettings\.([^.]+)\.json$' })
    $envs = [ordered]@{}
    foreach ($f in $envFiles) { $null = $f.Name -match '^appsettings\.([^.]+)\.json$'; $envs[$Matches[1]] = Read-SettingsFile $f.FullName }

    # --- every file: placeholders spelled right and in the right file
    $all = [ordered]@{ 'appsettings.json' = $base }
    foreach ($e in $envs.Keys) { $all["appsettings.$e.json"] = $envs[$e] }
    foreach ($fileName in $all.Keys) {
        $isDev  = $fileName -eq 'appsettings.Development.json'
        $flat = $all[$fileName]
        foreach ($key in $flat.Keys) {
            $value = $flat[$key]
            if (-not ($value -is [string])) { continue }
            foreach ($m in [regex]::Matches($value, '__[A-Za-z0-9_]+?__')) {
                $token = $m.Value
                if ($token -ceq '__ENV__') {
                    if ($value -cne '__ENV__') { Add-Finding 'ERROR' $project $fileName $key '__ENV__ must be the whole value, not part of one.' 'Make the whole value "__ENV__" in appsettings.json and put the full value in each environment file.' }
                }
                elseif ($token -cmatch '^__SECRET_[A-Z0-9_]+__$') {
                    if ($value -cne $token) { Add-Finding 'ERROR' $project $fileName $key 'A __SECRET_ placeholder must be the whole value, not part of one.' "Make the value exactly `"$token`"." }
                }
                elseif ($token -cmatch '^__ASK_[A-Z0-9_]+__$') {
                    if (-not $isDev) { Add-Finding 'ERROR' $project $fileName $key '__ASK_ placeholders are only for appsettings.Development.json (values that differ per developer).' 'Servers get real values: put them in the environment file instead.' }
                }
                else {
                    Add-Finding 'ERROR' $project $fileName $key "'$token' isn't one of the framework's placeholders." 'Use __ENV__, __SECRET_<NAME>__ or __ASK_<NAME>__, with the NAME in capitals (letters, digits, underscores).'
                }
            }
        }
    }

    # --- appsettings.json: secrets must be placeholders; flag values that look environment-specific
    foreach ($key in $base.Keys) {
        $value = $base[$key]
        if (Test-IsSecretKey $key $value) {
            $s = "$value"
            if ($s -cmatch '^__SECRET_[A-Z0-9_]+__$') { }
            elseif ($s -eq '') {
                Add-Finding 'ERROR' $project 'appsettings.json' $key 'This is a secret setting with no placeholder, so setup won''t know to ask for it.' "Set it to `"__SECRET_$(Get-SuggestedName $base $key)__`". Where several settings hold the SAME secret, give them the same name so it's asked once."
            }
            elseif ($s -notmatch '^__') {
                Add-Finding 'ERROR' $project 'appsettings.json' $key 'This looks like a real secret value saved in the repo.' "Replace it with `"__SECRET_$(Get-SuggestedName $base $key)__`", and have the secret changed: it's now in git history."
            }
        }
        elseif ($value -is [string] -and $value -notmatch '^__' -and $value -match $EnvWordPattern -and $key -notmatch $NoiseSections) {
            Add-Finding 'WARNING' $project 'appsettings.json' $key "This value looks environment-specific ('$($Matches[2])'), but appsettings.json applies everywhere." 'If it differs between environments, make it "__ENV__" here and set the real value in each appsettings.<Environment>.json.'
        }
        if ($key -like 'ConnectionStrings:*' -and $value -is [string]) { Test-ConnectionString $project 'appsettings.json' $key $value '' }
    }

    # --- one account's password should be one placeholder (asked once)
    $byAccount = @{}
    foreach ($key in $base.Keys) {
        if ("$($base[$key])" -cmatch '^__SECRET_([A-Z0-9_]+)__$') {
            $name = $Matches[1]
            $account = Get-AccountFor $base $key
            if ($account -and (Get-Leaf $key) -match '(?i)(password|passwd|pwd)$') {
                if (-not $byAccount[$account]) { $byAccount[$account] = @{} }
                $byAccount[$account][$name] = $true
            }
        }
    }
    foreach ($account in $byAccount.Keys) {
        if ($byAccount[$account].Count -gt 1) {
            Add-Finding 'WARNING' $project 'appsettings.json' '' "The password for $account is under $($byAccount[$account].Count) different names ($(@($byAccount[$account].Keys) -join ', ')), so setup will ask for it more than once." "Use one name everywhere: __SECRET_$(ConvertTo-PlaceholderName $account)_PASSWORD__."
        }
    }

    # --- each environment file
    $declared = @($base.Keys | Where-Object { "$($base[$_])" -ceq '__ENV__' })
    $baseArrays = Get-ArrayLengths $base
    foreach ($e in $envs.Keys) {
        $flat = $envs[$e]; $fileName = "appsettings.$e.json"
        foreach ($key in $flat.Keys) {
            $value = $flat[$key]
            if (Test-IsSecretKey $key $value) {
                if ("$value" -cnotmatch '^__SECRET_[A-Z0-9_]+__$') {
                    Add-Finding 'ERROR' $project $fileName $key 'A real secret value in an environment file (they''re committed to git).' "Use a placeholder here, `"__SECRET_$(Get-SuggestedName $flat $key)__`" (or leave the setting to appsettings.json's placeholder), and have the secret changed if it was ever pushed."
                }
                continue
            }
            if (-not (Test-IsDeclared $base $key) -and $key -notmatch $NoiseSections) {
                Add-Finding 'WARNING' $project $fileName $key 'This setting isn''t in appsettings.json. A typo, or a setting that should be declared there?' 'Declare it in appsettings.json ("__ENV__" if it differs per environment), or fix the spelling.'
            }
            if ($key -like 'ConnectionStrings:*' -and $value -is [string]) { Test-ConnectionString $project $fileName $key $value $e }
        }
        $envArrays = Get-ArrayLengths $flat
        foreach ($prefix in $envArrays.Keys) {
            if ($baseArrays.ContainsKey($prefix) -and $envArrays[$prefix] -lt $baseArrays[$prefix]) {
                Add-Finding 'WARNING' $project $fileName $prefix "This list has $($envArrays[$prefix]) item(s) here but $($baseArrays[$prefix]) in appsettings.json. Lists merge by position, so the extra items from appsettings.json still apply." 'Make the list "__ENV__" in appsettings.json and give the full list in every environment file.'
            }
        }
    }

    # --- completeness: every __ENV__ setting has a value in every environment
    # Staging is checked like the others once the project declares it (a file, or a manifest section).
    $toCheck = @($StandardEnvs) + @($envs.Keys) + @($ManifestEnvs) | Select-Object -Unique
    if ($Environment) { $toCheck = @($toCheck) + $Environment | Select-Object -Unique }
    foreach ($e in $toCheck) {
        $severity = if ($Environment -and $e -eq $Environment) { 'ERROR' } else { 'WARNING' }
        if (-not $envs.Contains($e)) {
            if ($declared.Count -and ($e -in $StandardEnvs -or $e -in $ManifestEnvs -or $e -eq $Environment)) {
                Add-Finding $severity $project "appsettings.$e.json" '' "There's no appsettings.$e.json, so $($declared.Count) setting(s) marked __ENV__ have no $e value." "Create appsettings.$e.json with a value for each __ENV__ setting."
            }
            continue
        }
        $missing = @($declared | Where-Object { -not (Test-HasValueFor $envs[$e] $_) })
        foreach ($key in $missing) {
            Add-Finding $severity $project "appsettings.$e.json" $key "No $e value yet." "Set it in appsettings.$e.json."
        }
    }

    # --- what setup will ask for (summary, not findings)
    $secrets = @{}
    foreach ($key in $base.Keys) {
        $v = "$($base[$key])"
        if ($v -cmatch '^__SECRET_([A-Z0-9_]+)__$') { if (-not $secrets[$Matches[1]]) { $secrets[$Matches[1]] = @() }; $secrets[$Matches[1]] += $key }
    }
    foreach ($e in $envs.Keys) {
        foreach ($key in $envs[$e].Keys) {
            $v = "$($envs[$e][$key])"
            if ($v -cmatch '^__SECRET_([A-Z0-9_]+)__$') { if (-not $secrets[$Matches[1]]) { $secrets[$Matches[1]] = @() }; $secrets[$Matches[1]] += "$key ($e)" }
        }
    }
    $asks = @{}
    if ($envs.Contains('Development')) {
        foreach ($key in $envs['Development'].Keys) {
            foreach ($m in [regex]::Matches("$($envs['Development'][$key])", '__ASK_([A-Z0-9_]+)__')) {
                $n = $m.Groups[1].Value; if (-not $asks[$n]) { $asks[$n] = @() }; $asks[$n] += $key
            }
        }
    }
    $connections = @($base.Keys | Where-Object { $_ -like 'ConnectionStrings:*' } | ForEach-Object { $_.Substring('ConnectionStrings:'.Length) } | Where-Object { $_ -notmatch ':' })
    return [pscustomobject]@{ Project = $project; Secrets = $secrets; Asks = $asks; Environments = @($envs.Keys); Connections = $connections }
}

# ---------------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------------
$projectDirs = @(Get-ChildItem $Path -Recurse -Filter 'appsettings.json' -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notmatch '[\\/](bin|obj|node_modules|templates)[\\/]' -and $_.DirectoryName -notmatch '\.(Tests|UnitTests|IntegrationTests|E2E)$' } |
    ForEach-Object { $_.DirectoryName } | Select-Object -Unique)

if (-not $ManifestPath) { $ManifestPath = Join-Path (Join-Path $Path 'deploy') 'app-manifest.json' }
$ManifestEnvs = @()   # environments the manifest declares (so a declared Staging must have its values)
if (Test-Path $ManifestPath) {
    try { $ManifestEnvs = @((Get-Content $ManifestPath -Raw | ConvertFrom-Json).environments.PSObject.Properties | ForEach-Object { $_.Name }) }
    catch { $ManifestEnvs = @() }   # reported below
}

$summaries = @()
foreach ($dir in $projectDirs) {
    try { $summaries += Test-ProjectSettings $dir }
    catch { Add-Finding 'ERROR' (Split-Path $dir -Leaf) '' '' $_.Exception.Message 'Fix the file so it is valid JSON.' }
}

# --- databases: every connection string the apps use vs. _framework\deploy\app-manifest.json
if (Test-Path $ManifestPath) {
    try {
        $manifestDbs = @((Get-Content $ManifestPath -Raw | ConvertFrom-Json).databases.PSObject.Properties | ForEach-Object { $_.Name })
        $used = @($summaries | ForEach-Object { $_.Connections } | Where-Object { $_ } | Select-Object -Unique)
        foreach ($c in $used) {
            if ($manifestDbs -notcontains $c) {
                Add-Finding 'WARNING' '' '_framework\deploy\app-manifest.json' "databases:$c" "The app uses ConnectionStrings:$c, but the manifest doesn't list it, so installing won't give the app's account access to it." "Add `"$c`": { `"migrations`": false, `"access`": { `"web`": [`"db_datareader`"] } } under databases - or ignore this if access is granted some other way."
            }
        }
        foreach ($d in $manifestDbs) {
            if ($used -notcontains $d) {
                Add-Finding 'ERROR' '' '_framework\deploy\app-manifest.json' "databases:$d" "The manifest lists database '$d', but no appsettings.json has ConnectionStrings:$d." "Database entries are named after the connection string. Rename the entry, or add the connection string."
            }
        }
        # manualSteps: things only a person can do on a server. The installer shows each one and asks for
        # confirmation, so each needs a stable id and plain-English text, for environments that exist.
        $manifestObj = Get-Content $ManifestPath -Raw | ConvertFrom-Json
        $seenIds = @{}
        foreach ($s in @($manifestObj.manualSteps)) {
            if (-not $s) { continue }
            $label = if ($s.id) { "manualSteps:$($s.id)" } else { 'manualSteps' }
            if (-not $s.id) { Add-Finding 'ERROR' '' '_framework\deploy\app-manifest.json' $label 'A manual step has no "id".' 'Give it a short, unchanging id such as "severity-values". The installer remembers confirmed steps by id.'; continue }
            if ($seenIds.ContainsKey("$($s.id)")) { Add-Finding 'ERROR' '' '_framework\deploy\app-manifest.json' $label "Two manual steps share the id '$($s.id)'." 'Ids must be unique.' }
            $seenIds["$($s.id)"] = $true
            if (-not "$($s.text)".Trim()) { Add-Finding 'ERROR' '' '_framework\deploy\app-manifest.json' $label 'This manual step has no "text".' 'Say in plain English what the person must do, and where.' }
            foreach ($en in @($s.environments)) {
                if ($en -and ($ManifestEnvs -notcontains $en)) { Add-Finding 'ERROR' '' '_framework\deploy\app-manifest.json' $label "It names environment '$en', which the manifest doesn't declare." "Use one of: $($ManifestEnvs -join ', ')." }
            }
        }
    }
    catch { Add-Finding 'ERROR' '' '_framework\deploy\app-manifest.json' '' "Couldn't read it: $($_.Exception.Message)" 'Fix it so it is valid JSON.' }
}

if ($PassThru) { return $findings }

Write-Host "`nConfiguration check ($(if ($Environment) { "including $Environment" } else { 'all environments' }))" -ForegroundColor Cyan
if (-not $projectDirs) { Write-Host '  No appsettings.json found.'; exit 0 }
foreach ($sev in 'ERROR', 'WARNING') {
    foreach ($f in @($findings | Where-Object { $_.Severity -eq $sev })) {
        $color = if ($sev -eq 'ERROR') { 'Red' } else { 'Yellow' }
        $where = (@($f.Project, $f.File, $f.Key) | Where-Object { $_ }) -join ' > '
        Write-Host "`n  $sev  $where" -ForegroundColor $color
        Write-Host "         $($f.Message)"
        if ($f.Fix) { Write-Host "         Fix: $($f.Fix)" -ForegroundColor DarkGray }
    }
}
foreach ($s in $summaries) {
    Write-Host "`n  $($s.Project): setup will ask for" -ForegroundColor Cyan
    if (-not $s.Secrets.Count -and -not $s.Asks.Count) { Write-Host '    nothing (no __SECRET_ or __ASK_ placeholders)' }
    foreach ($name in ($s.Secrets.Keys | Sort-Object)) { Write-Host "    secret  $name  -> used by $($s.Secrets[$name].Count) setting(s): $($s.Secrets[$name] -join ', ')" }
    foreach ($name in ($s.Asks.Keys | Sort-Object)) { Write-Host "    on dev PCs  $name  -> used by $($s.Asks[$name].Count) setting(s)" }
}
$errors = @($findings | Where-Object { $_.Severity -eq 'ERROR' }).Count
$warnings = @($findings | Where-Object { $_.Severity -eq 'WARNING' }).Count
Write-Host ''
if ($errors) { Write-Host "FAILED: $errors error(s), $warnings warning(s)." -ForegroundColor Red; exit 1 }
Write-Host "PASSED with $warnings warning(s)." -ForegroundColor $(if ($warnings) { 'Yellow' } else { 'Green' })
exit 0
