<#
.SYNOPSIS
    Looks for passwords, keys and tokens in the prompt log (_framework\prompts\) before it is committed.

.DESCRIPTION
    The prompt log is committed with the project, so it must not carry secrets. Two things use the rules in this file:
      - .claude\hooks\log-prompts.ps1 replaces anything that looks like a secret with [REDACTED:kind] as it writes the log.
      - _framework\githooks\pre-commit runs this script with -Staged and refuses the commit if a prompt log still holds
        something that looks like a secret (for example text someone typed into the log by hand, or a pattern the
        automatic pass did not know). The message names the file, the line and the kind of secret, never the value.

    To fix a block: open the file, replace the value with [REDACTED] (or delete the line), save, `git add` it, commit again.
    A line that is not really a secret can carry the words  prompt-log: ok  and it is skipped.
    To skip the check once, deliberately: git commit --no-verify

    Run by hand:  powershell -NoProfile -ExecutionPolicy Bypass -File _framework\scripts\Test-PromptLogs.ps1
    Exit code 0 = nothing found, 1 = something found.

.PARAMETER Staged
    Check the prompt-log files staged for commit (what the pre-commit hook uses). Without it, every file under _framework\prompts\.

.PARAMETER Library
    Only define the rules (Protect-PromptText, Find-PromptSecrets) and return; used by the logging hook.
#>
[CmdletBinding()]
param([switch]$Staged, [switch]$Library)

# kind, pattern. If a pattern has a group named v, only that part is the secret (the label before it stays readable).
$script:PromptSecretRules = @(
    @{ Kind = 'private-key';     Pattern = '-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|$)' }
    @{ Kind = 'url-credentials'; Pattern = '://[^/\s:@]+:(?<v>(?!\[REDACTED)[^/\s@]+)@' }
    @{ Kind = 'azure-key';       Pattern = '(?i)\b(?:AccountKey|SharedAccessKey|SharedAccessSignature)\s*=\s*(?<v>(?!\[REDACTED)[^;\s"'']+)' }
    @{ Kind = 'password';        Pattern = '(?i)\b(?:password|passwd|pwd)\s*=\s*(?<v>(?!\[REDACTED)[^;"''\s]+)' }
    @{ Kind = 'secret-value';    Pattern = '(?i)\b[\w.-]*(?:password|passwd|pwd|secret|api[_-]?key|access[_-]?key|token|credential)s?["'']?\s*[:=]\s*["'']?(?<v>(?!\[REDACTED)[^\s"'';,]{6,})' }
    @{ Kind = 'github-token';    Pattern = '\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})' }
    @{ Kind = 'api-key';         Pattern = '\bsk-[A-Za-z0-9_-]{20,}' }
    @{ Kind = 'aws-key';         Pattern = '\bAKIA[0-9A-Z]{16}\b' }
    @{ Kind = 'bearer-token';    Pattern = '(?i)\bbearer\s+(?<v>[A-Za-z0-9._~+/=-]{20,})' }
    @{ Kind = 'jwt';             Pattern = '\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{5,}' }
)

# Returns the text with every secret replaced by [REDACTED:kind], and how many were replaced.
function Protect-PromptText([string]$Text) {
    $count = 0
    foreach ($rule in $script:PromptSecretRules) {
        $kind = $rule.Kind
        $eval = [System.Text.RegularExpressions.MatchEvaluator]{
            param($m)
            $script:redactedCount++
            $g = $m.Groups['v']
            if ($g.Success) {
                $off = $g.Index - $m.Index
                return $m.Value.Substring(0, $off) + "[REDACTED:$kind]" + $m.Value.Substring($off + $g.Length)
            }
            return "[REDACTED:$kind]"
        }
        $script:redactedCount = 0
        $Text = [regex]::Replace($Text, $rule.Pattern, $eval)
        $count += $script:redactedCount
    }
    return [pscustomobject]@{ Text = $Text; Count = $count }
}

# Returns one object per line that still looks like it holds a secret: Line (number) and Kind. Never the value.
function Find-PromptSecrets([string]$Text) {
    $lines = $Text -split "`r?`n"
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match 'prompt-log:\s*ok') { continue }
        foreach ($rule in $script:PromptSecretRules) {
            if ([regex]::IsMatch($lines[$i], $rule.Pattern)) { [pscustomobject]@{ Line = $i + 1; Kind = $rule.Kind } }
        }
    }
    # A private key spans lines; the BEGIN line above already catches it, so nothing more is needed here.
}

if ($Library) { return }

$ErrorActionPreference = 'Stop'
$root = (& git rev-parse --show-toplevel)
if ($LASTEXITCODE -ne 0 -or -not $root) { Write-Host 'Test-PromptLogs: not inside a git repository.'; exit 0 }
Set-Location $root

$targets = @()   # @{ Name; Text }
if ($Staged) {
    $names = @(& git diff --cached --name-only --diff-filter=ACM -- '_framework/prompts' | Where-Object { $_ -like '*.md' })
    foreach ($n in $names) { $targets += @{ Name = $n; Text = ((& git show ":$n") -join "`n") } }
} elseif (Test-Path '_framework\prompts') {
    foreach ($f in Get-ChildItem '_framework\prompts' -Recurse -Filter *.md) {
        $targets += @{ Name = $f.FullName.Substring($root.Length + 1).Replace('\', '/'); Text = [IO.File]::ReadAllText($f.FullName) }
    }
}

$found = 0
foreach ($t in $targets) {
    foreach ($hit in @(Find-PromptSecrets $t.Text)) {
        if (-not $found) { Write-Host ''; Write-Host 'The prompt log holds text that looks like a secret:' -ForegroundColor Yellow }
        $found++
        Write-Host ("  {0}, line {1}: looks like a {2}" -f $t.Name, $hit.Line, $hit.Kind)
    }
}
if ($found) {
    Write-Host ''
    Write-Host 'Open the file, replace the value with [REDACTED] (or delete the line), save, git add it, and commit again.'
    Write-Host 'If a line is not really a secret, add  prompt-log: ok  to it. To skip this check once: git commit --no-verify'
    exit 1
}
exit 0
