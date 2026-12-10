<#
.SYNOPSIS
Quality linter of the current build (dist\mod): glossary terms, suspect wording, consistency. Never blocks a deploy by
itself; the hard gate is pz_validator.ps1. Writes workspace/reports/lint_report.md.

.DESCRIPTION
L1  Glossary terms.
    a) Defining key: a locked term with a 'ref' must be shown exactly so at that key. Mismatch = ERROR.
    b) In text: where the EN string contains an approved term (longest match wins) the UA string must contain its
       translation, any of its 'forms', or an inflected form of them. A term that is kept in at least -MinCompliance
       of its strings is treated as a rule and its misses are listed as violations; a term below that is ambiguous
       (several meanings) and goes to the "needs forms or scope" list instead of producing noise.
L2  Suspect wording: patterns of lint_rules.json (calques that are wrong in every context). WARN.
L3  Consistency: the same EN text translated differently; sound effects (<sigh>, *static*) with several renderings;
    punctuation conventions (ellipsis, quotes, apostrophe).

Exit code 1 only when L1a finds errors.

.EXAMPLE
.\pz_lint.ps1
.\pz_lint.ps1 -Files RadioData.json -MaxExamples 10
#>
param (
    [string[]]$Files,
    [double]$MinCompliance = 0.8,
    [int]$MaxExamples = 5,
    [string]$OutFile,
    # localization project (projects.json); a mod project is checked against the master glossary plus its own layer
    [string]$Project
)

. (Join-Path $PSScriptRoot 'pz_common.ps1')

$PzLayout = Get-PzLayout -Project $Project
Initialize-PzProjectTokens $PzLayout
$enDir = $PzLayout.EnDir
$uaDir = $PzLayout.ModBuildTranslate
if (-not (Test-Path -LiteralPath $uaDir -PathType Container)) { Write-Host "No build found: run pz_build.ps1 first." -ForegroundColor Red; exit 1 }
if (-not $OutFile) { $OutFile = Join-Path $PzLayout.Reports 'lint_report.md' }

if (-not ('PzLint' -as [type])) {
    Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;

public class PzLintHit { public int Term; public int Line; public bool Ok; }

public static class PzLint
{
    static readonly Regex WordRe = new Regex(@"[\p{L}\p{N}][\p{L}\p{N}'’ʼ\-]*", RegexOptions.Compiled);
    static readonly Regex EndingRe = new Regex(@"(ього|ьому|ами|ями|ими|ові|еві|ому|ого|ою|ею|ої|ій|им|их|ий|ам|ям|ах|ях|ом|ем|ів|їв|а|я|у|ю|і|ї|и|е|о|ь)$", RegexOptions.Compiled);

    // inflection-tolerant form of a word: case ending cut, the alternating vowels (ніж / ножа, кінь / коня) levelled
    public static string Norm(string w)
    {
        string s = w.ToLowerInvariant().Replace('’', '\'').Replace('ʼ', '\'');
        Match m = EndingRe.Match(s);
        if (m.Success && s.Length - m.Length >= 3) s = s.Substring(0, s.Length - m.Length);
        return s.Replace('і', '*').Replace('о', '*').Replace('е', '*');
    }

    static string[] NormWords(string text)
    {
        MatchCollection ms = WordRe.Matches(text);
        string[] r = new string[ms.Count];
        for (int i = 0; i < ms.Count; i++) r[i] = Norm(ms[i].Value);
        return r;
    }

    static bool Contains(string[] hay, string[] needle)
    {
        if (needle.Length == 0) return true;
        for (int i = 0; i + needle.Length <= hay.Length; i++)
        {
            bool ok = true;
            for (int j = 0; j < needle.Length; j++)
            {
                // a compound may continue the stem: "зомбі" inside "зомбі-апокаліпсис"
                if (!(hay[i + j] == needle[j] || (j == needle.Length - 1 && hay[i + j].StartsWith(needle[j] + "-")))) { ok = false; break; }
            }
            if (ok) return true;
        }
        return false;
    }

    // terms[t] = EN term; forms[t] = accepted UA renderings of it
    public static List<PzLintHit> Check(string[] en, string[] ua, string[] terms, string[][] forms)
    {
        Dictionary<string, int> index = new Dictionary<string, int>(StringComparer.Ordinal);
        for (int t = 0; t < terms.Length; t++) index[terms[t].ToLowerInvariant()] = t;
        string[][][] needles = new string[terms.Length][][];
        for (int t = 0; t < terms.Length; t++)
        {
            needles[t] = new string[forms[t].Length][];
            for (int f = 0; f < forms[t].Length; f++) needles[t][f] = NormWords(forms[t][f]);
        }
        List<PzLintHit> hits = new List<PzLintHit>();
        for (int i = 0; i < en.Length; i++)
        {
            if (ua[i].Length == 0) continue;
            MatchCollection ms = WordRe.Matches(en[i].ToLowerInvariant());
            int n = ms.Count;
            if (n == 0) continue;
            bool[] covered = new bool[n];
            string[] hay = null;
            for (int len = 4; len >= 1; len--)
            {
                for (int s = 0; s + len <= n; s++)
                {
                    bool free = true;
                    for (int j = s; j < s + len; j++) { if (covered[j]) { free = false; break; } }
                    if (!free) continue;
                    // the words must be adjacent in the text (only spaces between them)
                    bool adjacent = true;
                    for (int j = s + 1; j < s + len; j++)
                    {
                        string gap = en[i].Substring(ms[j - 1].Index + ms[j - 1].Length, ms[j].Index - ms[j - 1].Index - ms[j - 1].Length);
                        if (gap.Trim().Length != 0) { adjacent = false; break; }
                    }
                    if (!adjacent) continue;
                    StringBuilder sb = new StringBuilder();
                    for (int j = s; j < s + len; j++) { if (j > s) sb.Append(' '); sb.Append(ms[j].Value); }
                    string key = sb.ToString();
                    int t;
                    if (!index.TryGetValue(key, out t))
                    {
                        // naive plural of the last word
                        if (key.Length > 3 && key.EndsWith("s") && index.TryGetValue(key.Substring(0, key.Length - 1), out t)) { }
                        else continue;
                    }
                    for (int j = s; j < s + len; j++) covered[j] = true;
                    if (hay == null) hay = NormWords(ua[i]);
                    bool ok = false;
                    for (int f = 0; f < needles[t].Length; f++) { if (Contains(hay, needles[t][f])) { ok = true; break; } }
                    PzLintHit h = new PzLintHit(); h.Term = t; h.Line = i; h.Ok = ok;
                    hits.Add(h);
                }
            }
        }
        return hits;
    }
}
'@
}

# ---------------------------------------------------------------- corpus
$fileOf = New-Object System.Collections.Generic.List[string]
$keyOf = New-Object System.Collections.Generic.List[string]
$enList = New-Object System.Collections.Generic.List[string]
$uaList = New-Object System.Collections.Generic.List[string]
$lookup = New-Object 'System.Collections.Generic.Dictionary[string,int]' ([StringComparer]::Ordinal)
foreach ($f in (Get-ChildItem -LiteralPath $uaDir -Filter *.json -File | Sort-Object Name)) {
    if ($f.Name -match '^(Credits|SurvivorNames|language)') { continue }
    if ($Files -and ($Files -notcontains $f.Name)) { continue }
    $enPath = Join-Path $enDir $f.Name
    if (-not (Test-Path -LiteralPath $enPath -PathType Leaf)) { continue }
    $en = Read-PzJsonStrict $enPath
    $ua = Read-PzJsonStrict $f.FullName
    foreach ($key in $ua.Keys) {
        if (-not $en.Map.ContainsKey($key)) { continue }
        $lookup[$f.Name + ':' + $key] = $enList.Count
        $fileOf.Add($f.Name); $keyOf.Add($key); $enList.Add($en.Map[$key]); $uaList.Add($ua.Map[$key])
    }
}
$enArr = $enList.ToArray(); $uaArr = $uaList.ToArray()
Write-Host ("Corpus: {0} strings" -f $enArr.Length)

if ($PzLayout.ProjectKind -eq 'mod') { $g = Read-PzGlossaryLayered $PzLayout } else { $g = Read-PzGlossary $PzLayout.Glossary }
$dict = $g['dictionary']
$md = New-Object System.Collections.Generic.List[string]
$cell = { param($s, [int]$max = 160) $t = (([string]$s) -replace '\|', '\|' -replace '\\n|\r?\n', ' '); if ($t.Length -gt $max) { $t = $t.Substring(0, $max) + '…' }; $t }
$md.Add('# Звіт лінтера')
$md.Add('')
$md.Add(("Збірка: {0} рядків. Звіт генерує ``pz_lint.ps1``; деплой він не блокує (це робить ``pz_validator.ps1``)." -f $enArr.Length))
$md.Add('')

# ---------------------------------------------------------------- L1a: defining keys
$normLabel = { param($s) (([string]$s).ToLowerInvariant() -replace '[\s\.\:…!]+$', '').Trim() }
$l1a = New-Object System.Collections.Generic.List[object]
$termNames = New-Object System.Collections.Generic.List[string]
$termForms = New-Object System.Collections.Generic.List[object]
$termEntry = New-Object System.Collections.Generic.List[object]
foreach ($k in (Get-PzKeys $dict)) {
    $e = $dict[$k]
    if (-not ($e -is [System.Collections.IDictionary])) { continue }
    if ([string]$e['status'] -ne 'approved' -or -not $e['ua']) { continue }
    $locked = ($e.Contains('locked') -and $e['locked'])
    if ($locked -and $e.Contains('ref') -and $lookup.ContainsKey([string]$e['ref'])) {
        $shown = $uaArr[$lookup[[string]$e['ref']]]
        if ((& $normLabel $shown) -ne (& $normLabel $e['ua'])) { $l1a.Add([pscustomobject]@{ Term = $k; Ua = [string]$e['ua']; Ref = [string]$e['ref']; Shown = $shown }) }
    }
    $forms = New-Object System.Collections.Generic.List[string]
    foreach ($a in (([string]$e['ua']) -split '/')) { if ($a.Trim()) { $forms.Add($a.Trim()) } }
    if ($e.Contains('forms')) { foreach ($a in @($e['forms'])) { if ($a) { $forms.Add([string]$a) } } }
    $termNames.Add((($k -replace '\s+', ' ').Trim()))
    $termForms.Add($forms.ToArray())
    $termEntry.Add($e)
}
$md.Add('## L1a. Заморожені терміни на своїх ключах')
$md.Add('')
if ($l1a.Count -eq 0) { $md.Add('Розбіжностей немає: кожен заморожений термін показується в грі саме так, як записано в глосарії.') }
else {
    $md.Add('| Термін | У глосарії | Ключ | У збірці |')
    $md.Add('|---|---|---|---|')
    foreach ($x in $l1a) { $md.Add(('| {0} | {1} | {2} | {3} |' -f (& $cell $x.Term), (& $cell $x.Ua), (& $cell $x.Ref), (& $cell $x.Shown))) }
}
$md.Add('')

# ---------------------------------------------------------------- L1b: terms in text
[string[][]]$formsArr = $termForms.ToArray()
$hits = [PzLint]::Check($enArr, $uaArr, $termNames.ToArray(), $formsArr)
$stat = @{}
foreach ($h in $hits) {
    if (-not $stat.ContainsKey($h.Term)) { $stat[$h.Term] = [pscustomobject]@{ Term = $h.Term; Total = 0; Miss = (New-Object System.Collections.Generic.List[int]) } }
    $stat[$h.Term].Total++
    if (-not $h.Ok) { $stat[$h.Term].Miss.Add($h.Line) }
}
$rules = New-Object System.Collections.Generic.List[object]
$ambiguous = New-Object System.Collections.Generic.List[object]
$violations = 0
foreach ($s in $stat.Values) {
    if ($s.Miss.Count -eq 0) { continue }
    $share = ($s.Total - $s.Miss.Count) / [double]$s.Total
    if ($share -ge $MinCompliance) { $rules.Add($s); $violations += $s.Miss.Count } else { $ambiguous.Add($s) }
}
$md.Add('## L1b. Затверджені терміни в тексті')
$md.Add('')
$md.Add(("Термінів перевірено: {0}; вживань у англійському тексті: {1}. Термін, якого дотримано щонайменше у {2:P0} рядків, вважається правилом, а решта його рядків — порушеннями." -f $termNames.Count, $hits.Count, $MinCompliance))
$md.Add('')
$md.Add(("### Порушення ({0} рядків, {1} термінів)" -f $violations, $rules.Count))
$md.Add('')
foreach ($s in ($rules | Sort-Object -Property @{ Expression = { $_.Miss.Count }; Descending = $true })) {
    $e = $termEntry[$s.Term]
    $lock = $(if ($e.Contains('locked') -and $e['locked']) { ', заморожено' } else { '' })
    $md.Add(('**{0}** → «{1}»{2}: {3} з {4} рядків без терміна' -f $termNames[$s.Term], [string]$e['ua'], $lock, $s.Miss.Count, $s.Total))
    $md.Add('')
    foreach ($li in ($s.Miss | Select-Object -First $MaxExamples)) { $md.Add(('- `{0}:{1}` {2} → {3}' -f $fileOf[$li], $keyOf[$li], (& $cell $enArr[$li] 110), (& $cell $uaArr[$li] 150))) }
    if ($s.Miss.Count -gt $MaxExamples) { $md.Add(('- … ще {0}' -f ($s.Miss.Count - $MaxExamples))) }
    $md.Add('')
}
$md.Add(("### Багатозначні терміни ({0}): потрібні ``forms`` або ``scope``" -f $ambiguous.Count))
$md.Add('')
$md.Add('Англійське слово трапляється часто, а затверджений переклад — рідко: слово має кілька значень, або термін записано у формі, якої в тексті не буває. Це не порушення, а терміни, які треба уточнити.')
$md.Add('')
$md.Add('| Термін | Переклад у глосарії | Категорія | Рядків | Із терміном | Приклад без терміна |')
$md.Add('|---|---|---|---|---|---|')
foreach ($s in ($ambiguous | Sort-Object -Property @{ Expression = { $_.Total }; Descending = $true })) {
    $e = $termEntry[$s.Term]
    $li = $s.Miss[0]
    $md.Add(('| {0} | {1} | {2} | {3} | {4} | {5} → {6} |' -f (& $cell $termNames[$s.Term]), (& $cell $e['ua']), [string]$e['category'], $s.Total, ($s.Total - $s.Miss.Count), (& $cell $enArr[$li] 60), (& $cell $uaArr[$li] 80)))
}
$md.Add('')

# ---------------------------------------------------------------- L2: suspect wording
$suspectTotal = 0
$md.Add('## L2. Підозрілі звороти')
$md.Add('')
if (Test-Path -LiteralPath $PzLayout.LintRules -PathType Leaf) {
    $lr = Read-PzJsonObject $PzLayout.LintRules
    foreach ($rule in @($lr['suspect'])) {
        $re = [regex]::new([string]$rule['pattern'], [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        $found = New-Object System.Collections.Generic.List[int]
        for ($i = 0; $i -lt $uaArr.Length; $i++) { if ($re.IsMatch($uaArr[$i])) { $found.Add($i) } }
        if ($found.Count -eq 0) { continue }
        $suspectTotal += $found.Count
        $md.Add(('**{0}** → {1}: {2} рядків' -f $re.Match($uaArr[$found[0]]).Value, [string]$rule['hint'], $found.Count))
        $md.Add('')
        foreach ($li in ($found | Select-Object -First $MaxExamples)) { $md.Add(('- `{0}:{1}` {2}' -f $fileOf[$li], $keyOf[$li], (& $cell $uaArr[$li] 170))) }
        if ($found.Count -gt $MaxExamples) { $md.Add(('- … ще {0}' -f ($found.Count - $MaxExamples))) }
        $md.Add('')
    }
}
if ($suspectTotal -eq 0) { $md.Add('Нічого не знайдено.'); $md.Add('') }

# ---------------------------------------------------------------- L3: consistency
$groups = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
for ($i = 0; $i -lt $enArr.Length; $i++) {
    $e = $enArr[$i].Trim()
    if ($e.Length -lt 4 -or $e -notmatch '[A-Za-z]{3}') { continue }
    if (-not $groups.ContainsKey($e)) { $groups[$e] = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal) }
    $u = $uaArr[$i].Trim()
    if (-not $groups[$e].ContainsKey($u)) { $groups[$e][$u] = New-Object System.Collections.Generic.List[int] }
    $groups[$e][$u].Add($i)
}
$split = New-Object System.Collections.Generic.List[object]
foreach ($kv in $groups.GetEnumerator()) {
    if ($kv.Value.Count -lt 2) { continue }
    $n = 0; $narr = $false
    foreach ($v in $kv.Value.Values) { $n += $v.Count; foreach ($li in $v) { if ($fileOf[$li] -match '^(RadioData|Recorded_Media|Print_|DynamicRadio)') { $narr = $true } } }
    $split.Add([pscustomobject]@{ En = $kv.Key; Variants = $kv.Value; Lines = $n; Narrative = $narr })
}
$md.Add(("## L3a. Один англійський рядок — різні переклади ({0} груп)" -f $split.Count))
$md.Add('')
$md.Add('Для інтерфейсу різний переклад однакового слова часто виправданий контекстом (кнопка і заголовок). Для радіо, телепередач і преси повтор має звучати однаково. Спершу наративні, далі найчастіші.')
$md.Add('')
$shownGroups = 0
foreach ($s in ($split | Sort-Object -Property @{ Expression = { -not $_.Narrative } }, @{ Expression = { $_.Lines }; Descending = $true }, En)) {
    if ($shownGroups -ge 120) { break }
    $shownGroups++
    $md.Add(('**{0}** ({1} рядків)' -f (& $cell $s.En 140), $s.Lines))
    $md.Add('')
    foreach ($v in ($s.Variants.GetEnumerator() | Sort-Object -Property @{ Expression = { $_.Value.Count }; Descending = $true })) {
        $li = $v.Value[0]
        $md.Add(('- ×{0} {1} (`{2}:{3}`)' -f $v.Value.Count, (& $cell $v.Key 170), $fileOf[$li], $keyOf[$li]))
    }
    $md.Add('')
}
if ($split.Count -gt $shownGroups) { $md.Add(('… ще {0} груп (запусти з ``-Files <файл>``, щоб побачити їх окремо).' -f ($split.Count - $shownGroups))); $md.Add('') }

# sound effects: <sigh>, *static* (the engine static sounds are tokens and never reach this check)
$sfxRe = [regex]'<[a-z][^<>]{0,40}>|\*[A-Za-z][^*<>]{0,40}\*'
$sfxUaRe = [regex]'<[^<>A-Z]{1,60}>|\*[^*<>]{1,60}\*'
$tagRe = $script:PzTokenRegexNoNl
$sfx = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
for ($i = 0; $i -lt $enArr.Length; $i++) {
    if ($enArr[$i].IndexOf('<') -lt 0 -and $enArr[$i].IndexOf('*') -lt 0) { continue }
    $em = @($sfxRe.Matches($enArr[$i]) | Where-Object { -not $tagRe.IsMatch($_.Value) })
    if ($em.Count -eq 0) { continue }
    $um = @($sfxUaRe.Matches($uaArr[$i]) | Where-Object { -not $tagRe.IsMatch($_.Value) })
    for ($j = 0; $j -lt $em.Count; $j++) {
        $k = $em[$j].Value
        $v = $(if ($um.Count -eq $em.Count) { $um[$j].Value } else { '(немає або інша кількість ремарок)' })
        if (-not $sfx.ContainsKey($k)) { $sfx[$k] = New-Object 'System.Collections.Generic.Dictionary[string,int]' ([StringComparer]::Ordinal) }
        if ($sfx[$k].ContainsKey($v)) { $sfx[$k][$v]++ } else { $sfx[$k][$v] = 1 }
    }
}
$sfxSplit = @($sfx.GetEnumerator() | Where-Object { $_.Value.Count -gt 1 } | Sort-Object -Property @{ Expression = { ($_.Value.Values | Measure-Object -Sum).Sum }; Descending = $true })
$md.Add(("## L3b. Звукові ремарки з кількома написаннями ({0} з {1})" -f $sfxSplit.Count, $sfx.Count))
$md.Add('')
$md.Add('| EN | Разів | Написання в перекладі |')
$md.Add('|---|---|---|')
foreach ($kv in ($sfxSplit | Select-Object -First 80)) {
    $vars = @($kv.Value.GetEnumerator() | Sort-Object -Property @{ Expression = { $_.Value }; Descending = $true } | ForEach-Object { '{0} ×{1}' -f (& $cell $_.Key 40), $_.Value }) -join ' / '
    $md.Add(('| {0} | {1} | {2} |' -f (& $cell $kv.Key 40), ($kv.Value.Values | Measure-Object -Sum).Sum, $vars))
}
$md.Add('')

# punctuation conventions
$count = { param([string]$pattern) $re = [regex]$pattern; $n = 0; foreach ($u in $uaArr) { if ($re.IsMatch($u)) { $n++ } }; $n }
$md.Add('## L3c. Пунктуаційні конвенції (кількість рядків)')
$md.Add('')
$md.Add('| Що | Варіант | Рядків |')
$md.Add('|---|---|---|')
$md.Add(('| Три крапки | `...` | {0} |' -f (& $count '\.\.\.')))
$md.Add(('| Три крапки | `…` | {0} |' -f (& $count '…')))
$md.Add(('| Лапки | `«…»` | {0} |' -f (& $count '«')))
$md.Add(('| Лапки | `"…"` | {0} |' -f (& $count '"')))
$md.Add(('| Лапки | `“…”` / `„…“` | {0} |' -f (& $count '[“”„]')))
$md.Add(("| Апостроф | ``'`` (прямий) | {0} |" -f (& $count "\p{IsCyrillic}'\p{IsCyrillic}")))
# U+2019 is a quote character for the PowerShell parser: never type it inside a script string
$typo = [string][char]0x2019
$md.Add(("| Апостроф | ``$typo`` (типографський) | {0} |" -f (& $count ('\p{IsCyrillic}' + $typo + '\p{IsCyrillic}'))))
$md.Add(('| Апостроф | `ʼ` (літера-модифікатор) | {0} |' -f (& $count '\p{IsCyrillic}ʼ\p{IsCyrillic}')))
$md.Add(('| Тире | ` — ` (довге) | {0} |' -f (& $count ' — ')))
$md.Add(('| Тире | ` – ` (середнє) | {0} |' -f (& $count ' – ')))
$md.Add(('| Тире | ` - ` (дефіс замість тире) | {0} |' -f (& $count '\p{IsCyrillic} - \p{IsCyrillic}')))
$md.Add('')

# ---------------------------------------------------------------- L3d: numbers of the source missing in the translation
$numClean = [regex]'(?<=\d)[,\s ](?=\d{3}(?!\d))'
$numRe = [regex]'\d+(?:[.,]\d+)?'
$numSeason = [regex]'\bS(\d+)\.0*(\d+)\b'
$numTime = [regex]'(?<!\d)(\d{1,2}):(\d\d)(?!\d)'
$numMiss = New-Object System.Collections.Generic.List[object]
# mod projects: keys whose numbers were converted on purpose (miles -> km ...) are listed in lint_exceptions.json "numbers",
# keys whose imperial unit must stay (the code fills the number) in "units"; every entry has a reason
$numExempt = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
$unitExempt = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
if ($PzLayout.ProjectKind -eq 'mod' -and $PzLayout.LintExceptions -and (Test-Path -LiteralPath $PzLayout.LintExceptions -PathType Leaf)) {
    $lx = Read-PzJsonObject $PzLayout.LintExceptions
    foreach ($pair in @(@('numbers', $numExempt), @('units', $unitExempt))) {
        if (-not $lx.Contains($pair[0])) { continue }
        foreach ($x in @($lx[$pair[0]])) { if ($x -is [System.Collections.IDictionary] -and $x['key']) { [void]$pair[1].Add([string]$x['key']) } }
    }
}
for ($i = 0; $i -lt $enArr.Length; $i++) {
    if ($enArr[$i] -notmatch '\d\d|\d[.,]\d') { continue }
    if ($numExempt.Contains($fileOf[$i] + ':' + $keyOf[$i])) { continue }
    $e = $numClean.Replace($script:PzTokenRegexNoNl.Replace($enArr[$i], ' '), '')
    $u = $numClean.Replace($script:PzTokenRegexNoNl.Replace($uaArr[$i], ' '), '')
    # renderings that are equal by convention: "S2.04" is "сезон 2, серія 4" (K-30), "23.15" is "23:15" (K-12)
    $e = $numSeason.Replace($e, '$1 $2')
    $uaNums = New-Object 'System.Collections.Generic.HashSet[string]'
    $uaYears = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($m in $numTime.Matches($u)) { [void]$uaNums.Add(($m.Groups[1].Value + '.' + $m.Groups[2].Value)) }
    foreach ($m in $numRe.Matches($u)) {
        $v = $m.Value -replace ',', '.'
        [void]$uaNums.Add($v)
        # a short year of the source ('63, 7/7/93) is written in full in the translation
        if ($v -match '^(19|20)\d\d$') { [void]$uaYears.Add($v.Substring(2)) }
    }
    # one-digit numbers are often spelled out, so only longer ones count
    $missing = @($numRe.Matches($e) | ForEach-Object { $_.Value -replace ',', '.' } | Where-Object { $_.Length -ge 2 -and -not $uaNums.Contains($_) -and -not ($_.Length -eq 2 -and $uaYears.Contains($_)) } | Select-Object -Unique)
    if ($missing.Count) { $numMiss.Add([pscustomobject]@{ Line = $i; Missing = ($missing -join ', ') }) }
}
$md.Add(("## L3d. Числа з оригіналу, яких немає в перекладі ({0} рядків)" -f $numMiss.Count))
$md.Add('')
$md.Add('Найчастіша причина — переклад застарів (англійський текст оновили), число записано словами або одиниці перераховано. Кожен рядок варто звірити з оригіналом.')
$md.Add('')
$byFile = $numMiss | Group-Object -Property { $fileOf[$_.Line] } | Sort-Object Count -Descending
$md.Add(('За файлами: ' + (@($byFile | ForEach-Object { '{0} — {1}' -f $_.Name, $_.Count }) -join '; ') + '.'))
$md.Add('')
$md.Add('| Ключ | Немає чисел | EN | UA |')
$md.Add('|---|---|---|---|')
foreach ($x in ($numMiss | Sort-Object -Property @{ Expression = { $fileOf[$_.Line] -notmatch '^(Print_|RadioData|Recorded_Media|DynamicRadio)' } }, @{ Expression = { $fileOf[$_.Line] } } | Select-Object -First 150)) {
    $md.Add(('| `{0}:{1}` | {2} | {3} | {4} |' -f $fileOf[$x.Line], $keyOf[$x.Line], $x.Missing, (& $cell $enArr[$x.Line] 130), (& $cell $uaArr[$x.Line] 130)))
}
if ($numMiss.Count -gt 150) { $md.Add(''); $md.Add(('… ще {0} (запусти з ``-Files <файл>``).' -f ($numMiss.Count - 150))) }
$md.Add('')

# ---------------------------------------------------------------- L4: brands that stay in Latin script (D-006)
$brandMiss = New-Object System.Collections.Generic.List[object]
if (Test-Path -LiteralPath $PzLayout.BrandsLatin -PathType Leaf) {
    $brandNames = @([System.IO.File]::ReadAllLines($PzLayout.BrandsLatin) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') } | Sort-Object -Property Length -Descending)
    if ($brandNames.Count) {
        $brandRe = [regex]::new('(?<![A-Za-z])(?:' + (@($brandNames | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')(?![a-z])')
        for ($i = 0; $i -lt $enArr.Length; $i++) {
            if ($fileOf[$i] -eq 'Print_Media.json' -and $keyOf[$i] -notmatch '_title$') { continue }
            $seenBrand = @{}
            foreach ($m in $brandRe.Matches($enArr[$i])) {
                if ($seenBrand.ContainsKey($m.Value)) { continue }
                $seenBrand[$m.Value] = $true
                if ($uaArr[$i].IndexOf($m.Value, [StringComparison]::OrdinalIgnoreCase) -lt 0) { $brandMiss.Add([pscustomobject]@{ Line = $i; Brand = $m.Value }) }
            }
        }
    }
}
$md.Add(("## L4. Бренди й заклади, що мають лишатися латиницею ({0} рядків)" -f $brandMiss.Count))
$md.Add('')
$md.Add('Диспут D-006. Список назв — `brands_latin.txt`. Рядок потрапляє сюди, коли англійський текст називає бренд, а в перекладі цієї назви латиницею немає.')
$md.Add('')
if ($brandMiss.Count) {
    $md.Add('| Ключ | Бренд | EN | UA |')
    $md.Add('|---|---|---|---|')
    foreach ($x in ($brandMiss | Select-Object -First 150)) {
        $md.Add(('| `{0}:{1}` | {2} | {3} | {4} |' -f $fileOf[$x.Line], $keyOf[$x.Line], $x.Brand, (& $cell $enArr[$x.Line] 130), (& $cell $uaArr[$x.Line] 130)))
    }
    if ($brandMiss.Count -gt 150) { $md.Add(''); $md.Add(('… ще {0}.' -f ($brandMiss.Count - 150))) }
    $md.Add('')
}

# ---------------------------------------------------------------- L5: strings that still read as English
$latinLeft = New-Object System.Collections.Generic.List[int]
$latinWord = [regex]'[A-Za-z]{2,}'
$latinStrip = [regex]'\[img=music\]|<[^>]*>|\*'
for ($i = 0; $i -lt $enArr.Length; $i++) {
    if ($fileOf[$i] -notmatch '^(RadioData|Recorded_Media|DynamicRadio|Print_Text)\.json$') { continue }
    if ($uaArr[$i] -match '\p{IsCyrillic}') { continue }
    if ($latinWord.Matches($latinStrip.Replace($uaArr[$i], ' ')).Count -lt 2) { continue }
    $latinLeft.Add($i)
}
$md.Add(("## L5. Наративні рядки без жодної кириличної літери ({0})" -f $latinLeft.Count))
$md.Add('')
$md.Add('Тут мають бути лише назви брендів і гуртів та репліки іноземною мовою (німецька, латина, португальська). Усе інше — неперекладений рядок.')
$md.Add('')
if ($latinLeft.Count) {
    $md.Add('| Ключ | UA |')
    $md.Add('|---|---|')
    $shownLatin = @{}
    foreach ($i in $latinLeft) {
        if ($shownLatin.ContainsKey($uaArr[$i])) { continue }
        $shownLatin[$uaArr[$i]] = $true
        $md.Add(('| `{0}:{1}` | {2} |' -f $fileOf[$i], $keyOf[$i], (& $cell $uaArr[$i] 160)))
    }
    $md.Add('')
}

# ---------------------------------------------------------------- L6: strings drawn with a font that has no Cyrillic glyphs
# The game shows "?" for every letter the font lacks (the credits fonts are Latin only), so such a string must stay in Latin.
$fontMiss = New-Object System.Collections.Generic.List[object]
if (Test-Path -LiteralPath $PzLayout.LintRules -PathType Leaf) {
    foreach ($rule in @((Read-PzJsonObject $PzLayout.LintRules)['latin_font'])) {
        if ($null -eq $rule) { continue }
        $keyRe = [regex]::new([string]$rule['key'])
        for ($i = 0; $i -lt $uaArr.Length; $i++) {
            if ($fileOf[$i] -ne [string]$rule['file'] -or -not $keyRe.IsMatch($keyOf[$i])) { continue }
            if ($uaArr[$i] -match '\p{IsCyrillic}') { $fontMiss.Add([pscustomobject]@{ Line = $i; Why = [string]$rule['why'] }) }
        }
    }
}
$md.Add(("## L6. Кирилиця там, де шрифт гри її не має ({0})" -f $fontMiss.Count))
$md.Add('')
$md.Add('Гра малює ці рядки шрифтом без кириличних літер і показує замість них «?». Список — `latin_font` у `lint_rules.json`.')
$md.Add('')
if ($fontMiss.Count) {
    $md.Add('| Ключ | UA | Чому |')
    $md.Add('|---|---|---|')
    foreach ($x in $fontMiss) { $md.Add(('| `{0}:{1}` | {2} | {3} |' -f $fileOf[$x.Line], $keyOf[$x.Line], (& $cell $uaArr[$x.Line] 100), $x.Why)) }
    $md.Add('')
}

# ---------------------------------------------------------------- L7: quotation marks that never close inside a broadcast
# A quotation may run over several lines of a scene, so the marks are balanced per scene (index of pz_scenes.ps1), not per string.
# A line shared by several broadcasts must not carry half of a pair: it closes a quotation in one scene and dangles in another.
$quoteMiss = New-Object System.Collections.Generic.List[object]
$sceneIndex = Join-Path $PzLayout.Work 'scenes\index.json'
if (Test-Path -LiteralPath $sceneIndex -PathType Leaf) {
    $lineAt = New-Object 'System.Collections.Generic.Dictionary[string,int]' ([StringComparer]::Ordinal)
    for ($i = 0; $i -lt $uaArr.Length; $i++) { $lineAt[$fileOf[$i] + ':' + $keyOf[$i]] = $i }
    $openMark = [string][char]0x00AB
    $closeMark = [string][char]0x00BB
    $seenScene = @{}
    foreach ($sc in @((Read-PzJsonObject $sceneIndex)['scenes'])) {
        $depth = 0
        $low = 0
        $odd = New-Object System.Collections.Generic.List[int]
        foreach ($ln in @($sc['lines'])) {
            $id = [string]$sc['file'] + ':' + [string]$ln['key']
            if (-not $lineAt.ContainsKey($id)) { continue }
            $u = $uaArr[$lineAt[$id]]
            $d = ($u.Length - $u.Replace($openMark, '').Length) - ($u.Length - $u.Replace($closeMark, '').Length)
            if ($d -eq 0) { continue }
            $depth += $d
            if ($depth -lt $low) { $low = $depth }
            $odd.Add($lineAt[$id])
        }
        if ($depth -eq 0 -and $low -ge 0) { continue }
        $sig = ($odd -join ',')
        if ($seenScene.ContainsKey($sig)) { continue }
        $seenScene[$sig] = $true
        $quoteMiss.Add([pscustomobject]@{ Scene = [string]$sc['id']; Group = [string]$sc['group']; Lines = $odd })
    }
}
$md.Add(("## L7. Лапки, що не закриваються в межах ефіру ({0} сцен)" -f $quoteMiss.Count))
$md.Add('')
$md.Add('Цитата може тривати кілька реплік, тому пари рахуються в межах сцени. Найчастіша причина — репліка, спільна для кількох ефірів, несе половину пари.')
$md.Add('')
foreach ($x in $quoteMiss) {
    $md.Add(('**{0}** ({1})' -f $x.Scene, $x.Group))
    $md.Add('')
    foreach ($li in $x.Lines) { $md.Add(('- `{0}:{1}` {2}' -f $fileOf[$li], $keyOf[$li], (& $cell $uaArr[$li] 150))) }
    $md.Add('')
}

# ---------------------------------------------------------------- L8: line breaks written in another form than the source
# The game knows two ways to break a line: the newline character, and the two characters backslash + n, which some screens
# (sandbox and server option tooltips) convert themselves. A translation that uses the form its source does not use
# shows the break differently from the English text, so the form must be the same.
$breakLit = [string][char]92 + 'n'
$breakReal = [string][char]10
$breakMiss = New-Object System.Collections.Generic.List[object]
for ($i = 0; $i -lt $uaArr.Length; $i++) {
    $e = $enArr[$i]; $u = $uaArr[$i]
    $uLit = $u.IndexOf($breakLit) -ge 0
    $uReal = $u.IndexOf($breakReal) -ge 0
    if (-not $uLit -and -not $uReal) { continue }
    $eLit = $e.IndexOf($breakLit) -ge 0
    $eReal = $e.IndexOf($breakReal) -ge 0
    if (($uLit -and -not $eLit -and $eReal) -or ($uReal -and -not $eReal -and $eLit)) { $breakMiss.Add($i) }
}
$md.Add(("## L8. Розрив рядка записано інакше, ніж в оригіналі ({0})" -f $breakMiss.Count))
$md.Add('')
$md.Add('Гра має два записи розриву: символ нового рядка і два символи `\n`, які деякі екрани (підказки пісочниці й сервера) перетворюють самі. Переклад має вживати той самий запис, що й англійський рядок.')
$md.Add('')
foreach ($li in $breakMiss) { $md.Add(('- `{0}:{1}` {2}' -f $fileOf[$li], $keyOf[$li], (& $cell $uaArr[$li] 150))) }
if ($breakMiss.Count) { $md.Add('') }

# ---------------------------------------------------------------- L9 (mod projects): US units left in the translation
# A number written in the string is converted to metric (half a mile -> метрів вісімсот, 90°F -> 32 °C); a number the
# mod's code fills in keeps its unit, translated literally, and the key goes to lint_exceptions.json "units" with a reason.
$unitMiss = New-Object System.Collections.Generic.List[int]
if ($PzLayout.ProjectKind -eq 'mod') {
    $unitRe = [regex]'(?i)\b(?:фут(?:и|ів|ам|ами|ах|у|ом|і)?|ярд(?:и|ів|ам|ами|ах|у|ом|і)?|мил(?:я|і|ь|ю|ею|ям|ями|ях)|дюйм(?:и|ів|а|ам|ами|ах|у|ом|і)?|фунт(?:и|ів|а|ам|ами|ах|у|ом|і)?|галон(?:и|ів|а|ам|ами|ах|у|ом|і)?|фаренгейт\w*|mph)\b|°\s?F\b'
    for ($i = 0; $i -lt $uaArr.Length; $i++) {
        if ($unitExempt.Contains($fileOf[$i] + ':' + $keyOf[$i])) { continue }
        if ($unitRe.IsMatch($script:PzTokenRegexNoNl.Replace($uaArr[$i], ' '))) { $unitMiss.Add($i) }
    }
    $md.Add(("## L9. Американські одиниці в перекладі ({0})" -f $unitMiss.Count))
    $md.Add('')
    $md.Add('Число, записане в рядку, перераховують у метричні одиниці (природне округлення). Якщо число підставляє код мода, одиницю лишають і перекладають дослівно, а ключ вносять у `lint_exceptions.json` → `units` з причиною.')
    $md.Add('')
    foreach ($li in $unitMiss) { $md.Add(('- `{0}:{1}` {2} → {3}' -f $fileOf[$li], $keyOf[$li], (& $cell $enArr[$li] 110), (& $cell $uaArr[$li] 150))) }
    if ($unitMiss.Count) { $md.Add('') }
}

$dir = Split-Path $OutFile -Parent
if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
[System.IO.File]::WriteAllText($OutFile, ($md -join "`r`n") + "`r`n", $script:PzUtf8NoBom)

Write-Host ("L1a locked terms differing at their key: {0}" -f $l1a.Count) -ForegroundColor $(if ($l1a.Count) { 'Red' } else { 'Green' })
Write-Host ("L1b term violations: {0} strings in {1} terms; ambiguous terms: {2}" -f $violations, $rules.Count, $ambiguous.Count)
Write-Host ("L2 suspect wording: {0} strings" -f $suspectTotal)
Write-Host ("L3 same EN, different UA: {0} groups; sound effects with several renderings: {1}" -f $split.Count, $sfxSplit.Count)
Write-Host ("L3 source numbers missing in the translation: {0} strings" -f $numMiss.Count)
Write-Host ("L4 brands not kept in Latin: {0} strings" -f $brandMiss.Count)
Write-Host ("L5 narrative strings without a Cyrillic letter: {0}" -f $latinLeft.Count)
Write-Host ("L6 Cyrillic in strings drawn with a Latin-only font: {0}" -f $fontMiss.Count) -ForegroundColor $(if ($fontMiss.Count) { 'Red' } else { 'Green' })
Write-Host ("L7 scenes with quotation marks left open: {0}" -f $quoteMiss.Count)
Write-Host ("L8 line breaks written in another form than the source: {0}" -f $breakMiss.Count) -ForegroundColor $(if ($breakMiss.Count) { 'Red' } else { 'Green' })
if ($PzLayout.ProjectKind -eq 'mod') { Write-Host ("L9 US units left in the translation: {0}" -f $unitMiss.Count) -ForegroundColor $(if ($unitMiss.Count) { 'Yellow' } else { 'Green' }) }
Write-Host ("Report: {0}" -f $OutFile)
if ($l1a.Count -gt 0) { exit 1 }
exit 0
