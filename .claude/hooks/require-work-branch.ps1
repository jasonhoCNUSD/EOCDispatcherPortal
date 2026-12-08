# Claude Code hook (PreToolUse on Edit/Write/NotebookEdit): refuses to change project files while the
# repo is on main, and tells Claude how to start a proper branch instead. Claude then runs
# _framework\scripts\New-FeatureBranch.ps1 and retries, so the person never has to think about branches.
# Exit 0 = allow, exit 2 = block (the message on stderr goes to Claude).

$ErrorActionPreference = 'Stop'
try {
    $raw = [Console]::In.ReadToEnd()
    $data = if ($raw) { $raw | ConvertFrom-Json } else { $null }
    $file = $null
    if ($data -and $data.tool_input) {
        if ($data.tool_input.file_path) { $file = [string]$data.tool_input.file_path }
        elseif ($data.tool_input.notebook_path) { $file = [string]$data.tool_input.notebook_path }
    }

    $root = $env:CLAUDE_PROJECT_DIR
    if (-not $root) { $root = (Get-Location).Path }
    $root = [IO.Path]::GetFullPath($root).TrimEnd('\', '/')

    # Files outside the project (scratch files, other repos) are not this rule's business.
    if ($file) {
        $full = [IO.Path]::GetFullPath($file)
        if (-not $full.StartsWith($root + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { exit 0 }
    }

    $branch = (& git -C $root branch --show-current) | Out-String
    if ($LASTEXITCODE -ne 0) { exit 0 }   # not a git repo: nothing to protect
    $branch = $branch.Trim()
    if ($branch -notin 'main', 'master') { exit 0 }   # a work branch, or detached HEAD: allowed

    [Console]::Error.WriteLine(@"
Blocked: the project is on '$branch', and nobody changes main directly. Start a branch first, then repeat this edit.
Pick 2-5 plain words from the person's request (no need to ask them), and run, from the project folder:
  powershell -NoProfile -ExecutionPolicy Bypass -File _framework\scripts\New-FeatureBranch.ps1 -Type feature -Description "<those words>"
Use -Type fix for a bug, or chore / docs for upkeep. It updates main, picks the next version for the branch name
(e.g. feature/1.26-new-outage-status) and switches to it. For -Type feature and -Type fix it then runs the baseline
test report by itself (a few minutes: give the command a 10 minute timeout). If it prints BASELINE: NOT GREEN, stop and tell the
person; do not start the change. Do not run the report again yourself. When it is green, explain the baseline to the
person in plain English first (and offer /test-report-tour if the output has a REPORT-TOUR line), as CLAUDE.md says.
"@)
    exit 2
}
catch {
    # A broken hook must never lock the person out of their own project.
    [Console]::Error.WriteLine("require-work-branch hook could not check the branch ($($_.Exception.Message)); allowing the edit.")
    exit 0
}
