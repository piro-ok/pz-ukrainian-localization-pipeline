<#
.SYNOPSIS
PZ JSON Localization Validator (Build 42)

.DESCRIPTION
Single file:  .\pz_validator.ps1 -EnFile <en.json> -UaFile <ua.json>
Batch:        .\pz_validator.ps1 -EnDir <EN dir> -UaDir <UA dir>   (validates every UA *.json that has an EN twin)

Errors (fail validation, exit code 1):
  [JSON] [ENCODING] [MISSING] [EXTRA] [DUPLICATE] [EMPTY] [SYNTAX ERROR] [FORBIDDEN] [RUSSIAN]
Warnings (do not fail):
  [WARN-LENGTH] [WARN-UNTRANSLATED]

-Partial   : the UA file may contain only a subset of EN keys (batch / override file); MISSING is not an error.
             Extra keys, empty values, syntax and encoding are still checked.
-Baseline  : audit mode for the existing vanilla UA (LF allowed, EXTRA keys are warnings).
-AllowLf   : accept LF-only line endings (default requires CRLF).
-SummaryJson <path> : write a machine-readable summary.
-StrictSpaces : [SPACES] errors for leading/trailing whitespace that differs from EN, and for a whitespace-only EN value
             (a sentinel such as " " that mod code compares with) that is not kept exactly. On by default for mod
             projects, whose code often glues strings together.
-Project <id> : localization project (projects.json): its glossary (master + project layer) and lint exceptions.
-RulesFile : build_rules.json to read "token_exceptions" from (default: the project's). A listed key whose UA token
             signature equals the entry's "ua_tokens" gives [TOKEN-EXCEPTION] (warning) instead of [SYNTAX ERROR].
#>

param (
    [string]$EnFile,
    [string]$UaFile,
    [string]$EnDir,
    [string]$UaDir,
    [string]$GlossaryFile,
    [string]$SummaryJson,
    [int]$MaxIssues = 40,
    [switch]$Baseline,
    [switch]$AllowLf,
    [switch]$Partial,
    [switch]$StrictSpaces,
    [string]$Project,
    [string]$RulesFile
)

. (Join-Path $PSScriptRoot 'pz_common.ps1')

$layout = Get-PzLayout -Project $Project
Initialize-PzProjectTokens $layout
$layered = ($layout.ProjectKind -eq 'mod') -and -not $GlossaryFile
if ($layout.ProjectKind -eq 'mod') {
    $StrictSpaces = $true
    # -Project alone: the project's build against its EN snapshot (a build holds only translated keys)
    if (-not $EnFile -and -not $UaFile -and -not $EnDir -and -not $UaDir) {
        $EnDir = $layout.EnDir; $UaDir = $layout.ModBuildTranslate; $Partial = $true
    }
}
if (-not $GlossaryFile) { $GlossaryFile = $layout.Glossary }
if ($Baseline) { $AllowLf = $true }

$ruRe = [regex]'[ыэъёЫЭЪЁ]'
if (-not $RulesFile) { $RulesFile = [string]$layout.BuildRules }
$tokenEx = Get-PzTokenExceptions $RulesFile

$forbid = $null
$forbidExempt = @()
if (Test-Path $GlossaryFile) {
    try {
        if ($layered) {
            $gl = Read-PzGlossaryLayered $layout
            $forbid = Get-PzForbiddenRules $gl $layout.LintExceptions
        } else {
            $gl = Read-PzGlossary $GlossaryFile
            $forbid = Get-PzForbiddenRules $gl
        }
        if ($gl['global_settings'].Contains('forbidden_exempt_files')) { $forbidExempt = @($gl['global_settings']['forbidden_exempt_files']) }
    }
    catch { Write-Host "[WARN] Glossary could not be read: $($_.Exception.Message)" -ForegroundColor Yellow }
}

function Test-PzPair {
    param([string]$EnPath, [string]$UaPath)

    $res = [pscustomobject]@{
        File     = (Split-Path $UaPath -Leaf)
        Keys     = 0
        Errors   = 0
        Warnings = 0
        Counts   = @{}
        Lines    = (New-Object System.Collections.Generic.List[object])
    }
    $skipForbid = ($forbidExempt -contains $res.File)
    $add = {
        param($sev, $tag, $msg)
        if ($sev -eq 'E') { $res.Errors++ } else { $res.Warnings++ }
        if ($res.Counts.ContainsKey($tag)) { $res.Counts[$tag]++ } else { $res.Counts[$tag] = 1 }
        $res.Lines.Add([pscustomobject]@{ Sev = $sev; Tag = $tag; Msg = $msg })
    }

    # ---- file-level encoding checks ----
    $info = Get-PzFileEncodingInfo $UaPath
    if ($info.Bom) { & $add 'E' 'ENCODING' 'File has a UTF-8 BOM (must be UTF-8 WITHOUT BOM).' }
    if (-not $info.ValidUtf8) { & $add 'E' 'ENCODING' 'File is not valid UTF-8.' }
    if ($info.Crlf -gt 0 -and $info.Lf -gt 0) { & $add 'E' 'ENCODING' "Mixed line endings (CRLF=$($info.Crlf), LF=$($info.Lf))." }
    elseif ($info.Lf -gt 0 -and $info.Crlf -eq 0 -and -not $AllowLf) { & $add 'E' 'ENCODING' "LF-only line endings (CRLF required). Lines: $($info.Lf)." }

    # ---- parse ----
    $en = Read-PzJsonStrict $EnPath
    $ua = Read-PzJsonStrict $UaPath
    if ($en.Errors.Count -gt 0) {
        foreach ($e in $en.Errors) { & $add 'E' 'JSON' "EN source is invalid: $e" }
        return $res
    }
    if ($ua.Errors.Count -gt 0) {
        foreach ($e in $ua.Errors) { & $add 'E' 'JSON' "UA file is invalid: $e" }
        return $res
    }
    $res.Keys = $ua.Keys.Count

    foreach ($d in $ua.Duplicates) { & $add 'E' 'DUPLICATE' "Key '$d' is duplicated in the UA file." }

    # ---- per-key checks ----
    foreach ($key in $en.Keys) {
        if (-not $ua.Map.ContainsKey($key)) {
            # -Partial: the UA file is a batch/override slice; absent keys fall back to vanilla and are not errors
            if (-not $Partial) { & $add 'E' 'MISSING' "Key '$key' is absent in the UA file." }
            continue
        }
        $enText = $en.Map[$key]
        $uaText = $ua.Map[$key]

        if ($StrictSpaces) {
            if ([string]::IsNullOrWhiteSpace($enText)) {
                if ($uaText -cne $enText) { & $add 'E' 'SPACES' "Key '$key': EN is the whitespace-only value '$enText' (code compares with it); keep it exactly." }
                continue
            }
            $enLead = $enText.Length - $enText.TrimStart().Length; $uaLead = $uaText.Length - $uaText.TrimStart().Length
            $enTail = $enText.Length - $enText.TrimEnd().Length; $uaTail = $uaText.Length - $uaText.TrimEnd().Length
            if ($enLead -ne $uaLead -or $enTail -ne $uaTail -or
                ($enLead -gt 0 -and $enText.Substring(0, $enLead) -cne $uaText.Substring(0, $uaLead)) -or
                ($enTail -gt 0 -and $enText.Substring($enText.Length - $enTail) -cne $uaText.Substring($uaText.Length - $uaTail))) {
                & $add 'E' 'SPACES' "Key '$key': leading/trailing whitespace differs from EN (EN: $enLead before, $enTail after; UA: $uaLead before, $uaTail after); the mod glues this string to others."
            }
        }

        if ([string]::IsNullOrWhiteSpace($uaText) -and -not [string]::IsNullOrWhiteSpace($enText)) {
            & $add 'E' 'EMPTY' "Key '$key' has an empty value."
            continue
        }

        $enVars = Get-PzTokens $enText -IgnoreNewlines
        $uaVars = Get-PzTokens $uaText -IgnoreNewlines
        $exKey = $res.File + '|' + $key
        if ($enVars -ne $uaVars -and $tokenEx.ContainsKey($exKey) -and $uaVars -ceq $tokenEx[$exKey]) {
            & $add 'W' 'TOKEN-EXCEPTION' "Key '$key': tokens differ from EN on purpose (build_rules.json token_exceptions) EN: [$enVars] UA: [$uaVars]"
        }
        elseif ($enVars -ne $uaVars) {
            & $add 'E' 'SYNTAX ERROR' "Broken variables/tags (Key: $key) EN: [$enVars] UA: [$uaVars]"
        }
        elseif ((Get-PzTokens $enText) -ne (Get-PzTokens $uaText)) {
            & $add 'W' 'WARN-NEWLINE' "Key '$key': line-break count differs from EN (cosmetic, check layout)."
        }

        if ($ruRe.IsMatch($uaText)) {
            & $add 'E' 'RUSSIAN' "Key '$key' contains non-Ukrainian letters (ы/э/ъ/ё): $($ruRe.Match($uaText).Value)"
        }

        if ($forbid -and -not $skipForbid) {
            foreach ($h in (Test-PzForbidden $forbid $enText $uaText $key)) {
                & $add 'E' 'FORBIDDEN' "Key '$key': $h"
            }
        }

        # a string made of tokens only (a line of radio static such as <bzzt>) has nothing to translate
        $enWords = $script:PzTokenRegex.Replace($enText, ' ')
        if ($uaText -ceq $enText -and $enWords -cmatch '[a-z]{3,}' -and $enWords -notmatch '^[\W\d_]*$') {
            & $add 'W' 'WARN-UNTRANSLATED' "Key '$key' is identical to EN."
        }
        elseif ($enText.Length -le 40 -and $enText.IndexOf("`n") -lt 0 -and $uaText.Length -gt ($enText.Length * 1.6) -and ($uaText.Length - $enText.Length) -gt 8) {
            & $add 'W' 'WARN-LENGTH' "Key '$key' is much longer than EN ($($uaText.Length) vs $($enText.Length)): possible UI overflow."
        }
    }

    foreach ($key in $ua.Keys) {
        if (-not $en.Map.ContainsKey($key)) {
            if ($Baseline) { & $add 'W' 'EXTRA' "Key '$key' does not exist in EN (obsolete)." }
            else { & $add 'E' 'EXTRA' "Key '$key' does not exist in EN (never add or rename keys)." }
        }
    }
    return $res
}

function Write-PzResult {
    param($Res)
    Write-Host ("--- {0}: keys={1} errors={2} warnings={3}" -f $Res.File, $Res.Keys, $Res.Errors, $Res.Warnings) -ForegroundColor Cyan
    $shownE = 0; $shownW = 0
    foreach ($l in $Res.Lines) {
        if ($l.Sev -eq 'E') {
            if ($shownE -lt $MaxIssues) { Write-Host ("[{0}] {1}" -f $l.Tag, $l.Msg) -ForegroundColor Red }
            $shownE++
        } else {
            if ($shownW -lt [Math]::Min(10, $MaxIssues)) { Write-Host ("[{0}] {1}" -f $l.Tag, $l.Msg) -ForegroundColor Yellow }
            $shownW++
        }
    }
    if ($shownE -gt $MaxIssues) { Write-Host ("  ... and {0} more errors (raise -MaxIssues to see all)" -f ($shownE - $MaxIssues)) -ForegroundColor DarkGray }
    if ($shownW -gt 10) { Write-Host ("  ... and {0} more warnings" -f ($shownW - 10)) -ForegroundColor DarkGray }
}

Write-Host "=== PZ JSON Validator ===" -ForegroundColor Cyan

$pairs = New-Object System.Collections.Generic.List[object]
$notStarted = New-Object System.Collections.Generic.List[string]

if ($EnDir -and $UaDir) {
    if (-not (Test-Path $EnDir) -or -not (Test-Path $UaDir)) {
        Write-Host "❌ Помилка: каталог EN або UA не знайдено." -ForegroundColor Red
        exit 1
    }
    Write-Host "EN dir: $EnDir"
    Write-Host "UA dir: $UaDir`n"
    foreach ($f in Get-ChildItem -LiteralPath $UaDir -Filter *.json -File | Sort-Object Name) {
        $twin = Join-Path $EnDir $f.Name
        if (Test-Path -LiteralPath $twin) { $pairs.Add(@($twin, $f.FullName)) }
        else { Write-Host "[WARN] '$($f.Name)' has no EN counterpart (skipped)." -ForegroundColor Yellow }
    }
    foreach ($f in Get-ChildItem -LiteralPath $EnDir -Filter *.json -File) {
        if (-not (Test-Path -LiteralPath (Join-Path $UaDir $f.Name))) { $notStarted.Add($f.Name) }
    }
}
elseif ($EnFile -and $UaFile) {
    Write-Host "EN: $EnFile"
    Write-Host "UA: $UaFile`n"
    if (-not (Test-Path $EnFile) -or -not (Test-Path $UaFile)) {
        Write-Host "❌ Помилка: Один з файлів не знайдено." -ForegroundColor Red
        exit 1
    }
    $pairs.Add(@($EnFile, $UaFile))
}
else {
    Write-Host "Usage: -EnFile <path> -UaFile <path>   or   -EnDir <dir> -UaDir <dir>" -ForegroundColor Yellow
    exit 1
}

$results = New-Object System.Collections.Generic.List[object]
foreach ($p in $pairs) {
    $r = Test-PzPair -EnPath $p[0] -UaPath $p[1]
    $results.Add($r)
    Write-PzResult $r
}

$totalE = ($results | Measure-Object -Property Errors -Sum).Sum
$totalW = ($results | Measure-Object -Property Warnings -Sum).Sum
if (-not $totalE) { $totalE = 0 }
if (-not $totalW) { $totalW = 0 }

if ($notStarted.Count -gt 0) {
    Write-Host ("`nℹ️ EN files without a UA counterpart (not started): {0}" -f $notStarted.Count) -ForegroundColor DarkGray
}

if ($SummaryJson) {
    $summary = [ordered]@{
        generated    = (Get-Date).ToString('s')
        mode         = $(if ($Baseline) { 'baseline' } else { 'strict' })
        totalErrors  = $totalE
        totalWarnings = $totalW
        notStarted   = @($notStarted)
        files        = @($results | ForEach-Object {
                $samples = [ordered]@{}
                foreach ($l in $_.Lines) {
                    if (-not $samples.Contains($l.Tag)) { $samples[$l.Tag] = New-Object System.Collections.Generic.List[string] }
                    if ($samples[$l.Tag].Count -lt 8) { $samples[$l.Tag].Add($l.Msg) }
                }
                [ordered]@{ file = $_.File; keys = $_.Keys; errors = $_.Errors; warnings = $_.Warnings; counts = $_.Counts; samples = $samples }
            })
    }
    $dir = Split-Path (Resolve-PzPath $SummaryJson) -Parent
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $json = ($summary | ConvertTo-Json -Depth 6) -replace "(?<!`r)`n", "`r`n"
    [System.IO.File]::WriteAllText((Resolve-PzPath $SummaryJson), $json, $script:PzUtf8NoBom)
}

if ($totalE -eq 0) {
    Write-Host "`n✅ ВАЛІДАЦІЯ УСПІШНА: Структура і змінні збережені. (попереджень: $totalW)" -ForegroundColor Green
    exit 0
} else {
    Write-Host "`n❌ ЗНАЙДЕНО ПОМИЛОК: $totalE (попереджень: $totalW)" -ForegroundColor Red
    exit 1
}
