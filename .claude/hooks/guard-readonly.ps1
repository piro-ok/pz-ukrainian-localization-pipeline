# PreToolUse hook (Claude Code): blocks writes/deletes/mutating shell commands that target the READ-ONLY layers:
# games/<game>/vanilla/ (Reference Data Layer) and games/<game>/reference-mods/.
# Reading, searching and copying FROM these folders is allowed. Fails open on any parsing problem. ASCII only on purpose.
$ErrorActionPreference = 'Stop'

function Out-Deny {
    param([string]$Reason)
    $o = @{ hookSpecificOutput = @{ hookEventName = 'PreToolUse'; permissionDecision = 'deny'; permissionDecisionReason = $Reason } }
    $json = $o | ConvertTo-Json -Compress -Depth 5
    $json = [regex]::Replace($json, '[^\x00-\x7F]', { param($m) ('\u{0:x4}' -f [int][char]$m.Value) })
    [Console]::Out.Write($json)
}

try {
    $reader = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), (New-Object System.Text.UTF8Encoding($false)))
    $in = $reader.ReadToEnd() | ConvertFrom-Json
    $tool = [string]$in.tool_name
    $ti = $in.tool_input
    $prot = '(^|[\\/])games[\\/][^\\/]+[\\/](vanilla|reference-mods)([\\/]|$)'
    $protLoose = '(vanilla|reference-mods)'
    $deny = $false

    if ($tool -match '^(Write|Edit|MultiEdit|NotebookEdit)$') {
        foreach ($name in 'file_path', 'notebook_path', 'path') {
            $v = [string]$ti.$name
            if ($v -and $v -match $prot) { $deny = $true }
        }
    }
    elseif ($tool -match '^(Bash|PowerShell)$') {
        $cmd = [string]$ti.command
        $verbs = 'Set-Content|Add-Content|Out-File|Remove-Item|Move-Item|Rename-Item|Clear-Content|New-Item|Set-ItemProperty|WriteAllText|WriteAllBytes|\battrib(\.exe)?\b|\bicacls\b|\bdel\b|\brmdir\b|\brm\b|\bmv\b|\bsed\s+-i|\btruncate\b|git\s+(checkout|restore|clean|reset|rm|mv|stash)'
        $mut = "($verbs)[^|;&]*$protLoose"
        $redir = ">{1,2}\s*[`"']?[^|;&\s]*$protLoose"
        $copyTo = "(Copy-Item|\bcp\b|\bcopy\b|xcopy|robocopy)[^|;&]*(-Destination|-Dest)\s+[`"']?[^|;&\s]*$protLoose"
        $copyLast = "(Copy-Item|\bcp\b|\bcopy\b|xcopy|robocopy)\s[^|;&]*\s[`"']?[^|;&\s]*$protLoose[^|;&\s]*[`"']?\s*$"
        if ($cmd -match $mut -or $cmd -match $redir -or $cmd -match $copyTo -or $cmd -match $copyLast) { $deny = $true }
    }

    if ($deny) {
        Out-Deny 'Blocked: games/*/vanilla/ (Reference Data Layer) and games/*/reference-mods/ are READ-ONLY. Read/search/copy FROM them into a workspace; write drafts to games/project-zomboid/localization/b42-core/workspace/staging/ or into your own mod under games/*/mods/.'
    }
    exit 0
}
catch {
    exit 0
}
