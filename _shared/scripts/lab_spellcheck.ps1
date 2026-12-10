<#
.SYNOPSIS
Advisory Ukrainian spelling / grammar check of translation tables with offline LanguageTool and Hunspell uk_UA.

.DESCRIPTION
Read-only. The checkers live OUTSIDE the repo (never copied into it): -ToolsDir, by default $env:LAB_UA_TOOLS, a folder
with this layout (versions are found by wildcard):
  java\<jre>\bin\java.exe
  languagetool\LanguageTool-<ver>\languagetool-commandline.jar
  hunspell\dict\uk_UA.dic, uk_UA.aff
  hunspell\lib\WeCantSpell.Hunspell.dll (+ System.Buffers, System.Memory, System.Numerics.Vectors,
                                          System.Runtime.CompilerServices.Unsafe)
Where they are on this machine and how they were obtained: _shared/tools/pz_spellcheck_README.md.
No tools found -> "SPELLCHECK SKIPPED", exit 0: the check is advisory and never blocks a gate.

Input (-Path, one or more): a flat JSON table {key: text} (translation part, Promoted_UA file) or a .txt file
(one string per line, key = L<line number>). Before checking each string is prepared:
  - markup <...>, [img=...], \n and line breaks -> space; {g:a|b} / {s:a|b} -> two forms (all left sides, all right sides);
  - other tokens ({name}, %1, %s, %d) -> X (a neutral Latin stand-in both checkers skip); %% -> %;
  - slash forms "word/a" (suffix of 1-3 letters) -> the base word; strings without Cyrillic are skipped.
LanguageTool runs once per call (one JVM start; a wave of ~400 strings takes ~10 s), offline, never the public API.
Rules off by default (-DisableRule): UPPERCASE_SENTENCE_START (game strings are often fragments), vulgar (swearing in a
translation is a register decision of the project). Hunspell checks every distinct Cyrillic word.
Not reported: words in the ignore lists (one per line, # comments: _shared/tools/spellcheck_ignore.txt always, plus any
-Ignore files, e.g. a project's own list); a hit equal in both gender forms appears once; drawn-out cries and stutters
in one word (three equal letters, a stretched letter "a-a-", a part repeated inside a word) are only counted.

How to read the hits: every hit is a pointer, not a ruling. Decide by meaning; an approved glossary term changes only
through the project's dispute process (README above, section "How to treat the results").

.EXAMPLE
.\lab_spellcheck.ps1 -Path <wave folder>\IG_UI.part700.json,<wave folder>\IG_UI.part701.json -Out <wave folder>\spell_w20.md
.\lab_spellcheck.ps1 -Path <project>\workspace\Promoted_UA\UI.json -Engine Hunspell
.\lab_spellcheck.ps1 -Path .\lines.txt -ToolsDir <tools folder> -Engine LanguageTool
#>
param(
    [Parameter(Mandatory = $true)][string[]]$Path,
    [ValidateSet('Both', 'LanguageTool', 'Hunspell')][string]$Engine = 'Both',
    [string]$ToolsDir = $env:LAB_UA_TOOLS,
    [string[]]$Ignore,
    [string]$Key,
    [string[]]$DisableRule = @('UPPERCASE_SENTENCE_START', 'vulgar'),
    [string]$Out
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$utf8 = New-Object Text.UTF8Encoding($false)
if (-not $Out) { try { [Console]::OutputEncoding = $utf8 } catch { } }   # Cyrillic report to the console

# ---------- input ----------
$entries = New-Object System.Collections.Generic.List[object]
$files = @()
foreach ($p in $Path) {
    foreach ($one in ($p -split ',')) {
        if (-not $one.Trim()) { continue }
        $full = (Resolve-Path -LiteralPath $one.Trim()).Path
        $files += $full
        $leaf = Split-Path -Leaf $full
        $raw = [IO.File]::ReadAllText($full, $utf8)
        if ($full -match '\.json$') {
            $obj = $raw | ConvertFrom-Json
            foreach ($pr in $obj.PSObject.Properties) {
                if ($pr.Value -isnot [string]) { continue }
                if ($Key -and $pr.Name -notmatch $Key) { continue }
                $entries.Add([pscustomobject]@{ File = $leaf; Key = $pr.Name; Ua = $pr.Value })
            }
        }
        else {
            $n = 0
            foreach ($line in ($raw -split "`r?`n")) {
                $n++
                if (-not $line.Trim()) { continue }
                $k = 'L' + $n
                if ($Key -and $k -notmatch $Key) { continue }
                $entries.Add([pscustomobject]@{ File = $leaf; Key = $k; Ua = $line })
            }
        }
    }
}

function ConvertTo-CheckText([string]$s) {
    $s = $s -replace '\\n', ' ' -replace "`r|`n", ' '
    $s = $s -replace '<[^<>]*>', ' ' -replace '\[img=[^\]]*\]', ' '
    $pair = '\{[gs]:([^{}|]*)\|([^{}|]*)\}'
    $forms = @($s)
    if ($s -match $pair) { $forms = @(($s -replace $pair, '$1'), ($s -replace $pair, '$2')) }
    $res = @()
    foreach ($f in $forms) {
        $f = $f -replace '\{[^{}]*\}', 'X' -replace '%%', '%' -replace '%(\d+|[sdif])', 'X'
        $f = $f -replace '(\p{IsCyrillic}{2,})/\p{IsCyrillic}{1,3}(?!\p{L})', '$1'
        $f = ($f -replace '\s+', ' ').Trim()
        $res += $f
    }
    return , $res
}

$lines = New-Object System.Collections.Generic.List[object]   # one checked string = one line for LanguageTool
foreach ($e in $entries) {
    $forms = ConvertTo-CheckText $e.Ua
    $i = 0
    foreach ($f in $forms) {
        $i++
        if ($f -notmatch '\p{IsCyrillic}') { continue }
        $form = ''
        if ($forms.Count -gt 1) { if ($i -eq 1) { $form = 'm' } else { $form = 'f' } }
        $lines.Add([pscustomobject]@{ Entry = $e; Form = $form; Text = $f })
    }
}

# ---------- ignore list ----------
$ignoreSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$ignoreFiles = @(Join-Path $repo '_shared\tools\spellcheck_ignore.txt')
if ($Ignore) { $ignoreFiles += ($Ignore -split ',') }
foreach ($f in $ignoreFiles) {
    if (-not $f -or -not (Test-Path -LiteralPath $f)) { continue }
    foreach ($w in [IO.File]::ReadAllLines($f, $utf8)) {
        $w = $w.Trim()
        if ($w -and -not $w.StartsWith('#')) { [void]$ignoreSet.Add(($w -replace "[\u02BC\u2019]", "'")) }
    }
}
function Test-Ignored([string]$w) { return $ignoreSet.Contains(($w -replace "[\u02BC\u2019]", "'")) }
# Drawn-out cries and stutters are written on purpose (three equal letters, a stretched letter "a-a-", a part of 2+
# letters repeated inside one word): one word only, reported as a count, not as hits.
$script:expressive = New-Object 'System.Collections.Generic.HashSet[string]'
function Test-Expressive([string]$w) {
    if ($w -match '\s') { return $false }
    return ($w -match '(?i)(\p{L})\1\1' -or $w -match '(?i)(\p{L})-\1-' -or $w -match '(?i)^(\p{L}{2,})(-?\1)+$')
}

# ---------- tools ----------
$notes = @()
$javaExe = $null; $ltJar = $null; $dic = $null; $aff = $null; $libDir = $null
if ($ToolsDir -and (Test-Path -LiteralPath $ToolsDir)) {
    $javaExe = Get-ChildItem -Path (Join-Path $ToolsDir 'java') -Filter java.exe -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.Directory.Name -eq 'bin' } | Select-Object -First 1
    $ltJar = Get-ChildItem -Path (Join-Path $ToolsDir 'languagetool') -Filter languagetool-commandline.jar -Recurse -ErrorAction SilentlyContinue |
        Select-Object -First 1
    $d = Join-Path $ToolsDir 'hunspell\dict'
    if ((Test-Path (Join-Path $d 'uk_UA.dic')) -and (Test-Path (Join-Path $d 'uk_UA.aff'))) {
        $dic = Join-Path $d 'uk_UA.dic'; $aff = Join-Path $d 'uk_UA.aff'
    }
    $l = Join-Path $ToolsDir 'hunspell\lib'
    if (Test-Path (Join-Path $l 'WeCantSpell.Hunspell.dll')) { $libDir = $l }
}
$doLT = ($Engine -ne 'Hunspell') -and $javaExe -and $ltJar
$doHS = ($Engine -ne 'LanguageTool') -and $dic -and $libDir
if ($Engine -ne 'Hunspell' -and -not $doLT) { $notes += 'LanguageTool skipped: java.exe or languagetool-commandline.jar not found under -ToolsDir' }
if ($Engine -ne 'LanguageTool' -and -not $doHS) { $notes += 'Hunspell skipped: hunspell\dict\uk_UA.dic/.aff or hunspell\lib\WeCantSpell.Hunspell.dll not found under -ToolsDir' }
if (-not $doLT -and -not $doHS) {
    $why = 'no tools found'
    if (-not $ToolsDir) { $why = 'no -ToolsDir and $env:LAB_UA_TOOLS is not set' }
    elseif (-not (Test-Path -LiteralPath $ToolsDir)) { $why = "-ToolsDir does not exist: $ToolsDir" }
    Write-Output "SPELLCHECK SKIPPED ($why). Advisory check, nothing blocked. See _shared/tools/pz_spellcheck_README.md"
    exit 0
}

# ---------- LanguageTool ----------
$ltHits = New-Object System.Collections.Generic.List[object]
if ($doLT -and $lines.Count -gt 0) {
    $sb = New-Object Text.StringBuilder
    $starts = New-Object 'System.Collections.Generic.List[int]'
    foreach ($ln in $lines) { $starts.Add($sb.Length); [void]$sb.Append($ln.Text).Append("`n") }
    $text = $sb.ToString()
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('lab_spellcheck_' + [Guid]::NewGuid().ToString('N') + '.txt')
    [IO.File]::WriteAllText($tmp, $text, $utf8)
    try {
        $jargs = @('-Dstdout.encoding=UTF-8', '-Dfile.encoding=UTF-8', '-jar', ('"' + $ltJar.FullName + '"'), '-l', 'uk', '-c', 'utf-8', '-b', '--json')
        $dis = @($DisableRule | Where-Object { $_ }) -join ','
        if ($dis) { $jargs += @('-d', $dis) }
        $jargs += ('"' + $tmp + '"')
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $javaExe.FullName
        $psi.Arguments = ($jargs -join ' ')
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = $utf8
        $psi.StandardErrorEncoding = $utf8
        $psi.CreateNoWindow = $true
        $proc = [Diagnostics.Process]::Start($psi)
        $errTask = $proc.StandardError.ReadToEndAsync()
        $json = $proc.StandardOutput.ReadToEnd()
        $proc.WaitForExit()
        $err = $errTask.Result
        if ($proc.ExitCode -ne 0 -or -not $json.Trim().StartsWith('{')) {
            $notes += ('LanguageTool failed (exit ' + $proc.ExitCode + '): ' + (($err -split "`r?`n" | Where-Object { $_ } | Select-Object -Last 3) -join ' / '))
        }
        else {
            $res = $json | ConvertFrom-Json
            $seen = @{}   # the same hit in both gender forms of one string is reported once, without a form mark
            foreach ($m in $res.matches) {
                $off = [int]$m.offset; $len = [int]$m.length
                $lo = 0; $hi = $starts.Count - 1
                while ($lo -lt $hi) { $mid = [int][Math]::Ceiling(($lo + $hi) / 2); if ($starts[$mid] -le $off) { $lo = $mid } else { $hi = $mid - 1 } }
                $ln = $lines[$lo]
                $frag = $text.Substring($off, [Math]::Min($len, $text.Length - $off))
                if ($m.rule.issueType -eq 'misspelling' -and (Test-Ignored $frag)) { continue }
                if (Test-Expressive $frag) { [void]$script:expressive.Add($frag); continue }
                $sk = $ln.Entry.File + '|' + $ln.Entry.Key + '|' + $m.rule.id + '|' + $frag + '|' + ($off - $starts[$lo])
                if ($seen.ContainsKey($sk)) { if ($seen[$sk].Form -ne $ln.Form) { $seen[$sk].Form = '' }; continue }
                $sug = @($m.replacements | Select-Object -First 5 | ForEach-Object { $_.value }) -join '; '
                $hit = [pscustomobject]@{ Entry = $ln.Entry; Form = $ln.Form; Text = $ln.Text; Rule = $m.rule.id; Fragment = $frag; Message = $m.message; Suggest = $sug }
                $seen[$sk] = $hit
                $ltHits.Add($hit)
            }
        }
    }
    finally { Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue }
}

# ---------- Hunspell ----------
$hsWords = @{}   # word -> list of keys
$hsSuggest = @{}
if ($doHS) {
    $names = @('System.Runtime.CompilerServices.Unsafe', 'System.Buffers', 'System.Numerics.Vectors', 'System.Memory', 'WeCantSpell.Hunspell')
    $script:hsLib = $libDir
    [AppDomain]::CurrentDomain.add_AssemblyResolve({
            param($src, $e)
            $n = ($e.Name -split ',')[0]
            $f = Join-Path $script:hsLib ($n + '.dll')
            if (Test-Path $f) { return [Reflection.Assembly]::LoadFrom($f) }
            return $null
        })
    foreach ($n in $names) {
        $f = Join-Path $libDir ($n + '.dll')
        if (Test-Path $f) { [void][Reflection.Assembly]::LoadFrom($f) }
    }
    $wl = [WeCantSpell.Hunspell.WordList]::CreateFromFiles($dic, $aff)
    $known = @{}
    foreach ($ln in $lines) {
        foreach ($m in [regex]::Matches($ln.Text, "\p{IsCyrillic}[\p{IsCyrillic}'\u02BC\u2019\-]*")) {
            $w = $m.Value.TrimEnd([char[]]@([char]'-', [char]"'", [char]0x2BC, [char]0x2019))
            if (-not $w) { continue }
            if (-not $known.ContainsKey($w)) { $known[$w] = ($wl.Check($w) -or (Test-Ignored $w)) }
            if ($known[$w]) { continue }
            if (Test-Expressive $w) { [void]$script:expressive.Add($w); continue }
            if (-not $hsWords.ContainsKey($w)) { $hsWords[$w] = New-Object System.Collections.Generic.List[string] }
            $k = $ln.Entry.Key
            if (-not $hsWords[$w].Contains($k)) { $hsWords[$w].Add($k) }
        }
    }
    foreach ($w in $hsWords.Keys) { $hsSuggest[$w] = (@($wl.Suggest($w)) | Select-Object -First 5) -join '; ' }
}

# ---------- report ----------
function ConvertTo-MdCell([string]$s) { if ($null -eq $s) { return '' }; return ($s -replace '\|', '\|' -replace "`r?`n", ' ') }
$r = New-Object System.Collections.Generic.List[string]
$r.Add('# Spellcheck (advisory)')
$r.Add('')
$r.Add('Files: ' + (($files | ForEach-Object { Split-Path -Leaf $_ }) -join ', ') + '. Strings: ' + $entries.Count + ', checked lines: ' + $lines.Count + '.')
$eng = @(); if ($doLT) { $eng += 'LanguageTool' }; if ($doHS) { $eng += 'Hunspell' }
$r.Add('Engines: ' + ($eng -join ', ') + '. Every hit is a pointer, not a ruling: decide by meaning; glossary terms change only via a dispute.')
foreach ($n in $notes) { $r.Add('- NOTE: ' + $n) }
if ($script:expressive.Count -gt 0) { $r.Add('Drawn-out cries / stutters not reported (distinct words): ' + $script:expressive.Count + '.') }
if ($doLT) {
    $r.Add('')
    $r.Add('## LanguageTool: ' + $ltHits.Count + ' hits')
    if ($ltHits.Count -gt 0) {
        $r.Add('')
        $r.Add('| Key | Rule | Fragment | Message | Suggestions | Checked text |')
        $r.Add('|---|---|---|---|---|---|')
        foreach ($h in $ltHits) {
            $k = $h.Entry.Key; if ($h.Form) { $k += ' (' + $h.Form + ')' }
            if ($files.Count -gt 1) { $k = $h.Entry.File + ': ' + $k }
            $r.Add('| ' + (ConvertTo-MdCell $k) + ' | ' + (ConvertTo-MdCell $h.Rule) + ' | ' + (ConvertTo-MdCell $h.Fragment) + ' | ' + (ConvertTo-MdCell $h.Message) + ' | ' + (ConvertTo-MdCell $h.Suggest) + ' | ' + (ConvertTo-MdCell $h.Text) + ' |')
        }
    }
}
if ($doHS) {
    $r.Add('')
    $r.Add('## Hunspell: ' + $hsWords.Count + ' unknown words')
    if ($hsWords.Count -gt 0) {
        $r.Add('')
        $r.Add('| Word | Strings | Keys | Suggestions |')
        $r.Add('|---|---|---|---|')
        foreach ($w in ($hsWords.Keys | Sort-Object { - $hsWords[$_].Count }, { $_ })) {
            $ks = @($hsWords[$w]); $shown = ($ks | Select-Object -First 3) -join ', '
            if ($ks.Count -gt 3) { $shown += ', ...' }
            $r.Add('| ' + (ConvertTo-MdCell $w) + ' | ' + $ks.Count + ' | ' + (ConvertTo-MdCell $shown) + ' | ' + (ConvertTo-MdCell $hsSuggest[$w]) + ' |')
        }
    }
}

$summary = 'SPELLCHECK DONE: ' + $entries.Count + ' strings'
if ($doLT) { $summary += ', LanguageTool ' + $ltHits.Count + ' hits' }
if ($doHS) { $summary += ', Hunspell ' + $hsWords.Count + ' unknown words' }
if ($notes.Count -gt 0) { $summary += ' (' + $notes.Count + ' note(s))' }
if ($Out) {
    $outFull = [IO.Path]::GetFullPath($Out)
    if ($outFull -match '[\\/](vanilla|reference-mods)[\\/]') { throw "refusing to write into a read-only layer: $outFull" }
    [IO.File]::WriteAllText($outFull, (($r -join "`r`n") + "`r`n"), $utf8)
    Write-Output ($summary + ' -> ' + $outFull)
}
else {
    $r | ForEach-Object { Write-Output $_ }
    Write-Output $summary
}
exit 0
