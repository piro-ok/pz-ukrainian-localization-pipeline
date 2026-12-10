# PostToolUse hook (Claude Code): after a file write, validates translation JSON in b42-core/workspace/staging or the promoted
# override layer (workspace/Promoted_UA) against its EN twin (pz_validator.ps1 -Partial) and feeds the result back to the agent.
# The same for the mod translation projects (localization/mods/<project>/workspace/...) against their EN snapshot. Fails open. ASCII only.
$ErrorActionPreference = 'Stop'

function Out-Context {
    param([string]$Text)
    $o = @{ hookSpecificOutput = @{ hookEventName = 'PostToolUse'; additionalContext = $Text } }
    $json = $o | ConvertTo-Json -Compress -Depth 5
    $json = [regex]::Replace($json, '[^\x00-\x7F]', { param($m) ('\u{0:x4}' -f [int][char]$m.Value) })
    [Console]::Out.Write($json)
}

try {
    $reader = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), (New-Object System.Text.UTF8Encoding($false)))
    $in = $reader.ReadToEnd() | ConvertFrom-Json
    $root = $env:CLAUDE_PROJECT_DIR
    if (-not $root) { $root = (Get-Location).Path }
    # the current dump is named once, in pz_paths.ps1 ($script:PzVanillaBuild)
    $build = 'b42'
    $paths = Join-Path $root 'games\project-zomboid\tools\pz_paths.ps1'
    if (Test-Path -LiteralPath $paths) {
        $m = [regex]::Match([System.IO.File]::ReadAllText($paths), "PzVanillaBuild\s*=\s*'([^']+)'")
        if ($m.Success) { $build = $m.Groups[1].Value }
    }
    $enDir = Join-Path $root ('games\project-zomboid\vanilla\' + $build + '\media\lua\shared\Translate\EN')
    $validator = Join-Path $root 'games\project-zomboid\tools\pz_validator.ps1'
    $messages = @()
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

    $s = [string]$in.tool_input.file_path
    if ($s -and $s -match '\.json$') {
        $full = $s
        if (-not [System.IO.Path]::IsPathRooted($full)) { $full = Join-Path $root $s }
        $norm = $full -replace '/', '\'
        $isStaging = $norm -match '(?i)\\b42-core\\workspace\\staging\\[^\\]+\.json$'
        $isMod = $norm -match '(?i)\\b42-core\\workspace\\Promoted_UA\\[^\\]+\.json$'
        if (($isStaging -or $isMod) -and $norm -notmatch '(?i)\\staging\\promoted\\' -and (Test-Path -LiteralPath $norm)) {
            $leaf = Split-Path $norm -Leaf
            $enPath = Join-Path $enDir ($leaf -replace '\.part\d{3}\.json$', '.json')
            if (Test-Path -LiteralPath $enPath) {
                $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $validator -EnFile $enPath -UaFile $norm -Partial -MaxIssues 12 2>&1 | Out-String
                $lines = @($out -split "`r?`n" | Where-Object { $_ -match '\S' } | Select-Object -First 30)
                $messages += ("pz_validator (-Partial) for {0}: exit={1}`n{2}" -f $leaf, $LASTEXITCODE, ($lines -join "`n"))
            }
        }
        # translations of third-party mods: localization\mods\<project>\workspace\{staging,Promoted_UA}, validated against
        # the project's EN snapshot with its rules (pz_validator -Project)
        $mm = [regex]::Match($norm, '(?i)\\localization\\mods\\([a-z0-9-]+)\\workspace\\(staging|Promoted_UA)\\[^\\]+\.json$')
        if ($mm.Success -and $norm -notmatch '(?i)\\staging\\promoted\\' -and (Test-Path -LiteralPath $norm)) {
            $project = $mm.Groups[1].Value
            . (Join-Path $root 'games\project-zomboid\tools\pz_paths.ps1')
            $modEn = (Get-PzLayout -Project $project).EnDir
            $leaf = Split-Path $norm -Leaf
            if ($modEn) {
                $enPath = Join-Path $modEn ($leaf -replace '\.part\d{3}\.json$', '.json')
                if (Test-Path -LiteralPath $enPath) {
                    $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $validator -EnFile $enPath -UaFile $norm -Partial -MaxIssues 12 -Project $project 2>&1 | Out-String
                    $lines = @($out -split "`r?`n" | Where-Object { $_ -match '\S' } | Select-Object -First 30)
                    $messages += ("pz_validator (-Partial -Project {0}) for {1}: exit={2}`n{3}" -f $project, $leaf, $LASTEXITCODE, ($lines -join "`n"))
                }
            }
        }
    }

    if ($messages.Count -gt 0) { Out-Context ($messages -join "`n`n") }
    exit 0
}
catch {
    exit 0
}
