# Claude Code hook (Stop: runs each time Claude finishes answering): appends what the person asked and Claude's
# final answer to the project's prompt log, _framework\prompts\<date> - <session title>.md (one file per Claude session; the title is the one on the editor tab).
# Only the prompt and the final answer are kept, not the tool calls and intermediate steps in between.
# Anything that looks like a secret is replaced with [REDACTED:kind] on the way in (rules: _framework\scripts\Test-PromptLogs.ps1),
# and the pre-commit hook refuses to commit a log that still holds one.
#
# This hook must never get in Claude's way: whatever happens it exits 0 and prints nothing.

$ErrorActionPreference = 'Stop'
try {
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [Console]::InputEncoding = $utf8
    $raw = [Console]::In.ReadToEnd()
    if (-not $raw) { exit 0 }
    $data = $raw | ConvertFrom-Json
    $transcript = [string]$data.transcript_path
    $sid = [string]$data.session_id
    if (-not $transcript -or -not (Test-Path -LiteralPath $transcript) -or -not $sid) { exit 0 }

    $root = $env:CLAUDE_PROJECT_DIR
    if (-not $root) { $root = (Get-Location).Path }
    $root = [IO.Path]::GetFullPath($root).TrimEnd('\', '/')
    $rules = Join-Path $root '_framework\scripts\Test-PromptLogs.ps1'
    if (-not (Test-Path -LiteralPath $rules)) { exit 0 }   # a project without the framework scripts: nothing to log into
    . $rules -Library

    # ---- the last thing the person typed (not tool results, not text Claude Code injected) ----
    $promptText = $null; $promptId = $null; $promptTime = $null
    foreach ($line in [IO.File]::ReadLines($transcript, $utf8)) {
        if ($line -notmatch '"type"\s*:\s*"user"' -or $line -match '"type"\s*:\s*"tool_result"') { continue }
        $e = $line | ConvertFrom-Json
        if ($e.type -ne 'user' -or $e.isMeta -or $e.isSidechain -or -not $e.message) { continue }
        $c = $e.message.content
        $text = if ($c -is [string]) { $c } else {
            (@($c) | ForEach-Object { if ($_.type -eq 'text') { $_.text } elseif ($_.type -eq 'image') { '[image]' } }) -join "`n"
        }
        if (-not $text) { continue }
        $text = $text.Trim()
        if ($text -match '^<(local-command|system-reminder|command-stdout)' -or $text -match '^\[Request interrupted') { continue }
        if ($text -match '(?s)^<command-message>.*?</command-message>\s*<command-name>(?<n>.*?)</command-name>(?:\s*<command-args>(?<a>.*?)</command-args>)?') {
            $text = (($Matches['n'] + ' ' + $Matches['a']).Trim())
        }
        $promptText = $text; $promptId = [string]$e.uuid; $promptTime = [string]$e.timestamp
    }
    if (-not $promptText -or -not $promptId) { exit 0 }

    # ---- Claude's final answer to it ----
    $answer = [string]$data.last_assistant_message
    if (-not $answer) {
        foreach ($line in [IO.File]::ReadLines($transcript, $utf8)) {
            if ($line -notmatch '"type"\s*:\s*"assistant"') { continue }
            $e = $line | ConvertFrom-Json
            if ($e.type -ne 'assistant' -or $e.isSidechain -or -not $e.message) { continue }
            $t = (@($e.message.content) | Where-Object { $_.type -eq 'text' } | ForEach-Object { $_.text }) -join "`n"
            if ($t.Trim()) { $answer = $t }
        }
    }
    $answer = $answer.Trim()
    if (-not $answer) { $answer = '(no written answer: the work was done with tool calls only)' }

    # ---- which file ----
    $gitDir = (& git -C $root rev-parse --git-dir) | Out-String
    $gitDir = $gitDir.Trim()
    if (-not $gitDir) { $gitDir = Join-Path $env:TEMP 'claude-prompt-log' } elseif (-not [IO.Path]::IsPathRooted($gitDir)) { $gitDir = Join-Path $root $gitDir }
    $indexDir = Join-Path $gitDir 'prompt-log-sessions'
    New-Item -ItemType Directory -Force -Path $indexDir | Out-Null
    $safeSid = $sid -replace '[^A-Za-z0-9-]', ''
    $indexFile = Join-Path $indexDir "$safeSid.txt"

    $now = Get-Date
    $file = $null
    if (Test-Path -LiteralPath $indexFile) { $file = (Get-Content -LiteralPath $indexFile -Raw).Trim() }
    $isNew = (-not $file) -or (-not (Test-Path -LiteralPath $file))
    if (-not $isNew -and ([IO.File]::ReadAllText($file, $utf8)).Contains("<!-- turn:$promptId -->")) { exit 0 }   # already logged (Stop fired twice)

    $branch = (& git -C $root branch --show-current) | Out-String
    $branch = $branch.Trim()

    $p = Protect-PromptText $promptText
    $a = Protect-PromptText $answer

    # The session's title is the one Claude Code shows on the editor tab. It keeps it in the transcript (the last
    # ai-title / custom-title entry wins, so a title the person set themselves is used); it can be missing on the first turn.
    $title = ''
    foreach ($line in [IO.File]::ReadLines($transcript, $utf8)) {
        if ($line -notmatch '^\s*\{\s*"type"\s*:\s*"(ai-title|custom-title)"') { continue }
        $e = $line | ConvertFrom-Json
        $t = if ($e.customTitle) { [string]$e.customTitle } elseif ($e.aiTitle) { [string]$e.aiTitle } else { '' }
        if ($t.Trim()) { $title = $t.Trim() }
    }
    if (-not $title) {
        $title = (($promptText.ToLower() -replace '[^a-z0-9 ]', ' ').Split(' ', [StringSplitOptions]::RemoveEmptyEntries) | Select-Object -First 6) -join ' '
    }
    if (-not $title) { $title = 'session' }
    $title = (Protect-PromptText $title).Text
    $fileTitle = ($title -replace '[\/:*?"<>|\[\]
]', ' ' -replace '\s+', ' ').Trim().TrimEnd('.')
    if ($fileTitle.Length -gt 80) { $fileTitle = $fileTitle.Substring(0, 80).TrimEnd() }
    if (-not $fileTitle) { $fileTitle = 'session' }

    $promptDir = Join-Path $root '_framework\prompts'
    New-Item -ItemType Directory -Force -Path $promptDir | Out-Null
    $day = if ($isNew) { $now.ToString('yyyy-MM-dd') } else { ([IO.Path]::GetFileName($file)).Substring(0, 10) }
    $wanted = Join-Path $promptDir "$day - $fileTitle.md"

    if ($isNew) {
        $file = $wanted
        $n = 2
        while (Test-Path -LiteralPath $file) { $file = Join-Path $promptDir "$day - $fileTitle ($n).md"; $n++ }
        $header = "# $title`n`n" +
            "- Started: " + $now.ToString('yyyy-MM-dd HH:mm') + "`n" +
            "- Branch: " + $(if ($branch) { $branch } else { '(none)' }) + "`n" +
            "- Session: $safeSid`n" +
            "- Secrets are replaced with [REDACTED] automatically. Read this log before it is committed and remove anything else that should not be shared.`n"
        [IO.File]::WriteAllText($file, $header, $utf8)
    } elseif (([IO.Path]::GetFileName($file) -ne [IO.Path]::GetFileName($wanted)) -and -not (Test-Path -LiteralPath $wanted)) {
        # The title arrived (or changed) after the file was started: follow it.
        $old = [IO.File]::ReadAllText($file, $utf8)
        $nl = $old.IndexOf("`n")
        if ($nl -gt 0 -and $old.StartsWith('# ')) { [IO.File]::WriteAllText($file, "# $title" + $old.Substring($nl), $utf8) }
        Move-Item -LiteralPath $file -Destination $wanted
        $file = $wanted
    }
    Set-Content -LiteralPath $indexFile -Value $file -Encoding UTF8

    # A fence longer than any run of backticks inside the prompt keeps the prompt exactly as typed.
    $longest = 3
    foreach ($m in [regex]::Matches($p.Text, '`+')) { if ($m.Length -ge $longest) { $longest = $m.Length + 1 } }
    $fence = '`' * $longest
    $redactedNote = ''
    if (($p.Count + $a.Count) -gt 0) { $redactedNote = "`n_$($p.Count + $a.Count) value(s) that looked like secrets were replaced with [REDACTED]._`n" }

    $entry = "`n---`n`n<!-- turn:$promptId -->`n## " + $now.ToString('yyyy-MM-dd HH:mm') + $(if ($branch) { " ($branch)" } else { '' }) +
        "`n`n### Prompt`n`n" + $fence + "text`n" + $p.Text + "`n" + $fence + "`n`n### Outcome`n`n" + $a.Text + "`n" + $redactedNote
    [IO.File]::AppendAllText($file, $entry, $utf8)
} catch {
    # Never block or confuse Claude over a logging problem.
}
exit 0
