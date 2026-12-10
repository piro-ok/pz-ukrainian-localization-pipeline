<#
.SYNOPSIS
Builds the public repositories from this private workbench: only what publish/<repo>/manifest.json allows, checked for
third-party text and personal data. Never pushes.

.DESCRIPTION
The workbench stays private with its full history (game dumps, mod snapshots, translations). Each public repository is a
separate folder with its own git, filled only by this script from its manifest: publish/<repo>/manifest.json (-Repo <repo>,
or -Manifest <file>). -Action check without -Repo checks every manifest under publish/ (the commit gate).
Manifest fields besides the lists: "name" (default target folder name), "path_map" ([{from, to}]: a source path prefix
replaced in the public copy), "license" / "license_file" / "license_author".

  -Action check     Lists the files the manifest allows (tracked or new-and-not-ignored; exclude wins over include; the
                    "replace" sources count as published) and scans each one:
                    (a) no file from an excluded folder (vanilla, reference-mods, localization, mods, derived, workspace...);
                    (b) THIRD-PARTY TEXT: every string value of at least third_party_min_chars characters and
                        third_party_min_words words from the manifest's third_party_sources (game dumps EN/UA, mod
                        snapshots, derived EN, Promoted_EN, the game's own UA) is indexed; a published file that contains
                        one of them (compared word by word, case-insensitive, escapes and line breaks ignored) = error
                        with file, line and the start of the string;
                    (c) PERSONAL DATA: e-mail addresses, the Windows user name and the git user name / e-mail (read at run
                        time, never stored here), user profile paths, absolute local paths (a drive letter or a Git Bash
                        drive folder followed by a folder name), SteamID64 numbers, password / token / secret
                        assignments = error;
                    (d) a file over max_file_kb = warning.
                    A finding the manifest's "allow" list covers ({file: glob, pattern: regex on the matched text, why})
                    is listed as allowed, not as an error. Exit 1 on any error.
  -Action export    check, then refuses on uncommitted changes in published files or an empty "license"; copies the
                    files byte for byte into the target (same folder structure unless path_map says otherwise), applies
                    the "replace" entries, writes license_file as LICENSE with {AUTHOR} filled from license_author or git
                    config user.name ("license": "all-rights-reserved" = no LICENSE file on purpose) and writes
                    publish_report.md (source commit, files, SHA-256). Default target: a folder named after the
                    manifest's "name" next to the workbench folder. The target must be outside the repo and either
                    empty, new, or a previous export (publish_report.md present): then everything but .git is replaced.
                    -Commit makes a local commit in the target (git init on first use). This script never pushes;
                    pushing is the user's decision.
  -Action selftest  Fixtures in %TEMP%: a file with a made-up "third-party" string is caught, a clean file passes, the
                    personal-data checks fire. Prints LAB_PUBLISH SELFTEST PASSED.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File _shared\scripts\lab_publish.ps1 -Action check
powershell -NoProfile -ExecutionPolicy Bypass -File _shared\scripts\lab_publish.ps1 -Action export -Repo tools -Commit
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet('check', 'export', 'selftest')][string]$Action,
    [Alias('Repo')][string]$PublicRepo,   # not $Repo: PowerShell names ignore case and $repo is the workbench path
    [string]$Target,
    [switch]$Commit,
    [string]$Manifest
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$utf8 = New-Object Text.UTF8Encoding($false)
try { [Console]::OutputEncoding = $utf8 } catch { }
$manifests = @()
if ($Manifest) { $manifests = @($Manifest) }
elseif ($PublicRepo) { $manifests = @(Join-Path $repo ('publish\' + $PublicRepo + '\manifest.json')) }
elseif ($Action -eq 'check') {
    $manifests = @(Get-ChildItem -Path (Join-Path $repo 'publish') -Filter manifest.json -Recurse -ErrorAction SilentlyContinue |
        Sort-Object FullName | ForEach-Object { $_.FullName })
}
if ($Action -ne 'selftest' -and $manifests.Count -eq 0) { throw 'no manifest: give -Repo <folder under publish\> or -Manifest <file>' }
if ($Action -eq 'export' -and $manifests.Count -ne 1) { throw 'export needs exactly one repo: -Repo <folder under publish\>' }

if (-not ('LabPublishIndex' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

public class LabPublishHit { public int Line; public string Snippet; public string Source; }

// Index of third-party strings, matched word by word (case-insensitive, punctuation and escapes ignored).
public class LabPublishIndex {
    static readonly Regex JsonValue = new Regex("(?<=:\\s*)\"((?:[^\"\\\\]|\\\\.)*)\"", RegexOptions.Compiled);
    static readonly Regex Word = new Regex("[\\p{L}\\p{N}]+", RegexOptions.Compiled);
    static readonly Regex Esc = new Regex("\\\\(u[0-9a-fA-F]{4}|.)", RegexOptions.Compiled);
    readonly int minChars, minWords;
    readonly Dictionary<string, List<string[]>> byHead = new Dictionary<string, List<string[]>>();
    readonly Dictionary<string, string> origin = new Dictionary<string, string>();
    readonly HashSet<string> seen = new HashSet<string>();
    public int Count { get { return seen.Count; } }
    public LabPublishIndex(int minChars, int minWords) { this.minChars = minChars; this.minWords = minWords; }

    public static string Unescape(string s) {
        return Esc.Replace(s, m => {
            string g = m.Groups[1].Value;
            if (g.Length == 5 && g[0] == 'u') return ((char)int.Parse(g.Substring(1), NumberStyles.HexNumber)).ToString();
            if (g == "n" || g == "r" || g == "t") return " ";
            return g;
        });
    }
    static string[] Words(string s) {
        MatchCollection mc = Word.Matches(s);
        string[] r = new string[mc.Count];
        for (int i = 0; i < mc.Count; i++) r[i] = mc[i].Value.ToLowerInvariant();
        return r;
    }
    string Head(string[] w, int at) { return string.Join(" ", w, at, minWords); }

    public void AddText(string value, string source) {
        string v = Unescape(value);
        if (v.Trim().Length < minChars) return;
        string[] w = Words(v);
        int lettered = 0;   // words with a letter: numbers and tokens alone ("%1 %2 %3 %4") are not text
        foreach (string x in w) { foreach (char ch in x) { if (char.IsLetter(ch)) { lettered++; break; } } }
        if (w.Length < minWords || lettered < minWords) return;
        string all = string.Join(" ", w);
        if (!seen.Add(all)) return;
        string h = Head(w, 0);
        List<string[]> l;
        if (!byHead.TryGetValue(h, out l)) { l = new List<string[]>(); byHead[h] = l; }
        l.Add(w);
        origin[all] = source;
    }
    public void AddJson(string text, string source) {
        foreach (Match m in JsonValue.Matches(text)) AddText(m.Groups[1].Value, source);
    }
    // Every indexed string that occurs in text; Line = 1-based line of its first word.
    public List<LabPublishHit> Scan(string text) {
        string t = Unescape(text);
        MatchCollection mc = Word.Matches(t);
        int n = mc.Count;
        string[] w = new string[n]; int[] line = new int[n];
        int ln = 1, pos = 0;
        for (int i = 0; i < n; i++) {
            int idx = mc[i].Index;
            for (; pos < idx; pos++) if (t[pos] == '\n') ln++;
            w[i] = mc[i].Value.ToLowerInvariant(); line[i] = ln;
        }
        List<LabPublishHit> hits = new List<LabPublishHit>();
        HashSet<string> reported = new HashSet<string>();
        for (int i = 0; i + minWords <= n; i++) {
            List<string[]> l;
            if (!byHead.TryGetValue(Head(w, i), out l)) continue;
            foreach (string[] cand in l) {
                if (i + cand.Length > n) continue;
                bool ok = true;
                for (int k = minWords; k < cand.Length; k++) if (w[i + k] != cand[k]) { ok = false; break; }
                if (!ok) continue;
                string all = string.Join(" ", cand);
                if (!reported.Add(all + "@" + line[i])) continue;
                LabPublishHit h = new LabPublishHit();
                h.Line = line[i];
                h.Snippet = all.Length > 70 ? all.Substring(0, 70) + "..." : all;
                h.Source = origin[all];
                hits.Add(h);
            }
        }
        return hits;
    }
}
'@
}

function Convert-GlobToRegex([string]$g) {
    $sb = New-Object Text.StringBuilder('^')
    $i = 0
    while ($i -lt $g.Length) {
        $c = $g[$i]
        if ($c -eq '*') {
            if ($i + 1 -lt $g.Length -and $g[$i + 1] -eq '*') {
                if ($i + 2 -lt $g.Length -and $g[$i + 2] -eq '/') { [void]$sb.Append('(?:.*/)?'); $i += 3; continue }
                [void]$sb.Append('.*'); $i += 2; continue
            }
            [void]$sb.Append('[^/]*')
        }
        elseif ($c -eq '?') { [void]$sb.Append('[^/]') }
        elseif ($c -eq '{') { [void]$sb.Append('(?:') }
        elseif ($c -eq '}') { [void]$sb.Append(')') }
        elseif ($c -eq ',') { [void]$sb.Append('|') }
        else { [void]$sb.Append([regex]::Escape([string]$c)) }
        $i++
    }
    [void]$sb.Append('$')
    return $sb.ToString()
}
function Test-AnyGlob([string]$path, $regexes) {
    foreach ($r in $regexes) { if ($path -match $r) { return $true } }
    return $false
}
function Get-GitFiles([string]$root) {
    $out = & git -C $root ls-files --cached --others --exclude-standard
    if ($LASTEXITCODE -ne 0) { throw "git ls-files failed in $root" }
    return @($out | Where-Object { $_ } | Sort-Object -Unique)
}

# Personal-data patterns. Names are read at run time (Windows user, git config), never written into this file.
function Get-PersonalRules([string]$root) {
    $rules = New-Object System.Collections.Generic.List[object]
    $rules.Add(@{ Name = 'e-mail'; Rx = '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}' })
    $rules.Add(@{ Name = 'user profile path'; Rx = '(?i)[A-Za-z]:[\\/]+Users[\\/]+[^\\/\s"''`]+' })
    $rules.Add(@{ Name = 'absolute local path'; Rx = '(?<![A-Za-z0-9])[A-Za-z]:[\\/][A-Za-z0-9_.-]{3,}' })
    $rules.Add(@{ Name = 'absolute local path (Git Bash)'; Rx = '(?<![\w.:/~$-])/[a-z]/[A-Za-z][A-Za-z0-9_.-]{2,}' })
    $rules.Add(@{ Name = 'SteamID64'; Rx = '(?<!\d)7656119\d{10}(?!\d)' })
    $rules.Add(@{ Name = 'secret assignment'; Rx = '(?i)(?<![$\w.-])(?:rcon_?password|password|passwd|secret|api[_-]?key|access[_-]?token|auth[_-]?token)\s*[=:]\s*["'']?(?![<$({%])[^\s"''<>]{4,}' })
    $names = @()
    if ($env:USERNAME) { $names += $env:USERNAME }
    foreach ($k in @('user.name', 'user.email')) {
        $v = & git -C $root config --get $k 2>$null
        if ($LASTEXITCODE -eq 0 -and $v) { $names += ($v.Trim()) }
    }
    foreach ($n in ($names | Where-Object { $_.Length -ge 3 } | Sort-Object -Unique)) {
        $rules.Add(@{ Name = 'personal name (user / git config)'; Rx = '(?i)(?<![A-Za-z0-9])' + [regex]::Escape($n) + '(?![A-Za-z0-9])' })
    }
    return $rules
}

# Returns findings: @{ Kind = error|warning|allowed; File; Line; Text }
function Invoke-Scan($files, [string]$root, $index, $personal, $allow, [int]$maxKb) {
    $res = New-Object System.Collections.Generic.List[object]
    foreach ($f in $files) {
        $full = Join-Path $root ($f.Source -replace '/', '\')
        $rel = $f.Dest
        $len = (Get-Item -LiteralPath $full).Length
        if ($len -gt $maxKb * 1024) { $res.Add(@{ Kind = 'warning'; File = $rel; Line = 0; Text = ('size ' + [int]($len / 1024) + ' KB > ' + $maxKb + ' KB') }) }
        $text = [IO.File]::ReadAllText($full, $utf8)
        $found = New-Object System.Collections.Generic.List[object]
        if ($index) {
            foreach ($h in $index.Scan($text)) { $found.Add(@{ Line = $h.Line; What = 'third-party text'; Text = ($h.Snippet + '  [from ' + $h.Source + ']'); Match = $h.Snippet }) }
        }
        $lines = $text -split "`n"
        for ($i = 0; $i -lt $lines.Count; $i++) {
            foreach ($r in $personal) {
                foreach ($m in [regex]::Matches($lines[$i], $r.Rx)) {
                    $found.Add(@{ Line = $i + 1; What = $r.Name; Text = $m.Value; Match = $m.Value })
                }
            }
        }
        foreach ($x in $found) {
            $kind = 'error'; $why = ''
            foreach ($a in $allow) {
                if ($rel -match $a.FileRx -and $x.Match -match $a.Pattern) { $kind = 'allowed'; $why = $a.Why; break }
            }
            $t = $x.What + ': ' + $x.Text
            if ($why) { $t += '  (allowed: ' + $why + ')' }
            $res.Add(@{ Kind = $kind; File = $rel; Line = $x.Line; Text = $t })
        }
    }
    return $res
}

function Read-Manifest([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { throw "manifest not found: $path" }
    $m = [IO.File]::ReadAllText($path, $utf8) | ConvertFrom-Json
    $allow = @()
    foreach ($a in @($m.allow)) {
        if (-not $a) { continue }
        if (-not $a.file -or -not $a.pattern -or -not $a.why) { throw 'every "allow" entry needs file, pattern and why' }
        $allow += @{ FileRx = (Convert-GlobToRegex $a.file); Pattern = $a.pattern; Why = $a.why }
    }
    return @{ Raw = $m; Allow = $allow }
}

function Get-PublishSet([string]$root, $m) {
    $inc = @($m.include | ForEach-Object { Convert-GlobToRegex $_ })
    $exc = @($m.exclude | ForEach-Object { Convert-GlobToRegex $_ })
    $all = Get-GitFiles $root
    $set = New-Object System.Collections.Generic.List[object]
    $blocked = New-Object System.Collections.Generic.List[string]
    foreach ($p in $all) {
        if (-not (Test-AnyGlob $p $inc)) { continue }
        if (Test-AnyGlob $p $exc) { $blocked.Add($p); continue }
        if (-not (Test-Path -LiteralPath (Join-Path $root $p))) { continue }   # deleted in the working tree
        $dest = $p
        foreach ($pm in @($m.path_map)) {
            if ($pm -and $dest.StartsWith([string]$pm.from, [StringComparison]::Ordinal)) { $dest = [string]$pm.to + $dest.Substring(([string]$pm.from).Length); break }
        }
        $set.Add(@{ Source = $p; Dest = $dest })
    }
    foreach ($r in @($m.replace)) {
        if (-not $r) { continue }
        if (-not (Test-Path -LiteralPath (Join-Path $root $r.from))) { throw "replace source missing: $($r.from)" }
        $existing = $set | Where-Object { $_.Dest -eq $r.to }
        foreach ($e in @($existing)) { [void]$set.Remove($e) }
        $set.Add(@{ Source = $r.from; Dest = $r.to })
    }
    return @{ Files = $set; Blocked = $blocked; All = $all }
}

function New-ThirdPartyIndex([string]$root, $m, $all) {
    $idx = New-Object LabPublishIndex([int]$m.third_party_min_chars, [int]$m.third_party_min_words)
    $src = @($m.third_party_sources | ForEach-Object { Convert-GlobToRegex $_ })
    $n = 0
    foreach ($p in $all) {
        if (-not (Test-AnyGlob $p $src)) { continue }
        $full = Join-Path $root $p
        if (-not (Test-Path -LiteralPath $full)) { continue }
        $idx.AddJson([IO.File]::ReadAllText($full, $utf8), $p)
        $n++
    }
    return @{ Index = $idx; Files = $n }
}

function Write-Findings($findings) {
    foreach ($k in @('error', 'warning', 'allowed')) {
        $sel = @($findings | Where-Object { $_.Kind -eq $k })
        if ($sel.Count -eq 0) { continue }
        Write-Host ''
        Write-Host ('== ' + $k.ToUpper() + ' (' + $sel.Count + ')')
        foreach ($x in $sel) { Write-Host ('  ' + $x.File + ':' + $x.Line + '  ' + $x.Text) }
    }
}

function Invoke-Check([string]$root, [string]$manifestPath) {
    $man = Read-Manifest $manifestPath
    $m = $man.Raw
    $ps = Get-PublishSet $root $m
    Write-Host ('Published files: ' + $ps.Files.Count + '; excluded by the deny list: ' + $ps.Blocked.Count)
    $bi = New-ThirdPartyIndex $root $m $ps.All
    Write-Host ('Third-party strings indexed: ' + $bi.Index.Count + ' from ' + $bi.Files + ' files')
    $personal = Get-PersonalRules $root
    $findings = @(Invoke-Scan $ps.Files $root $bi.Index $personal $man.Allow ([int]$m.max_file_kb))
    $excRx = @($m.exclude | ForEach-Object { Convert-GlobToRegex $_ })
    foreach ($f in $ps.Files) {
        if ((Test-AnyGlob $f.Source $excRx) -and $f.Source -notmatch '^publish/') { $findings += @{ Kind = 'error'; File = $f.Dest; Line = 0; Text = 'file from an excluded folder' } }
    }
    Write-Findings $findings
    $err = @($findings | Where-Object { $_.Kind -eq 'error' }).Count
    $warn = @($findings | Where-Object { $_.Kind -eq 'warning' }).Count
    return @{ Errors = $err; Warnings = $warn; Set = $ps; Manifest = $m }
}

switch ($Action) {
    'check' {
        $errs = 0; $warns = 0
        foreach ($mf in $manifests) {
            Write-Host ''
            Write-Host ('### ' + $mf.Substring($repo.Length).TrimStart('\'))
            $r = Invoke-Check $repo $mf
            $errs += $r.Errors; $warns += $r.Warnings
        }
        if ($errs -gt 0) { Write-Output ''; Write-Output ('PUBLISH CHECK FAILED: ' + $errs + ' error(s), ' + $warns + ' warning(s) in ' + $manifests.Count + ' repo(s)'); exit 1 }
        Write-Output ''; Write-Output ('PUBLISH CHECK OK: ' + $manifests.Count + ' repo(s), ' + $warns + ' warning(s)'); exit 0
    }
    'export' {
        $r = Invoke-Check $repo $manifests[0]
        if ($r.Errors -gt 0) { Write-Output ''; Write-Output ('EXPORT REFUSED: the check found ' + $r.Errors + ' error(s)'); exit 1 }
        $m = $r.Manifest
        if (-not $m.license) { Write-Output 'EXPORT REFUSED: "license" in the manifest is empty (the user chooses it)'; exit 1 }
        $lic = $null   # "all-rights-reserved" = no LICENSE file on purpose; any other value needs its text
        if ($m.license -ne 'all-rights-reserved') {
            $licRel = 'publish/LICENSE'
            if ($m.license_file) { $licRel = [string]$m.license_file }
            if ([IO.Path]::IsPathRooted($licRel)) { $lic = $licRel } else { $lic = Join-Path $repo ($licRel -replace '/', '\') }
            if (-not (Test-Path -LiteralPath $lic)) { Write-Output ('EXPORT REFUSED: the license text is missing: ' + $licRel); exit 1 }
        }
        $paths = @($r.Set.Files | ForEach-Object { $_.Source })
        $dirty = & git -C $repo status --porcelain -- $paths
        if ($dirty) { Write-Output 'EXPORT REFUSED: uncommitted changes in published files:'; $dirty | ForEach-Object { Write-Output ('  ' + $_) }; exit 1 }
        $licText = $null
        if ($lic) {
            $licText = [IO.File]::ReadAllText($lic, $utf8)
            if ($licText.Contains('{AUTHOR}')) {
                $author = [string]$m.license_author
                if (-not $author) { $author = [string]((& git -C $repo config --get user.name) 2>$null) }
                if (-not $author.Trim()) { Write-Output 'EXPORT REFUSED: the license needs {AUTHOR}: set license_author or git config user.name'; exit 1 }
                $licText = $licText.Replace('{AUTHOR}', $author.Trim())
            }
        }
        if (-not $Target) { $Target = $m.target }
        if (-not $Target) {
            $tn = [string]$m.name
            if (-not $tn) { $tn = (Split-Path -Leaf $repo) + '_public' }
            $Target = Join-Path (Split-Path -Parent $repo) $tn
        }
        $Target = [IO.Path]::GetFullPath($Target)
        $repoFull = [IO.Path]::GetFullPath($repo).TrimEnd('\') + '\'
        if (($Target.TrimEnd('\') + '\').StartsWith($repoFull, [StringComparison]::OrdinalIgnoreCase)) { throw "target is inside the workbench: $Target" }
        if (Test-Path -LiteralPath $Target) {
            $items = @(Get-ChildItem -LiteralPath $Target -Force | Where-Object { $_.Name -ne '.git' })
            if ($items.Count -gt 0 -and -not (Test-Path -LiteralPath (Join-Path $Target 'publish_report.md'))) {
                throw "target is not empty and is not a previous export (no publish_report.md): $Target"
            }
            foreach ($it in $items) { Remove-Item -LiteralPath $it.FullName -Recurse -Force }
        }
        else { [void](New-Item -ItemType Directory -Path $Target) }
        $rows = New-Object System.Collections.Generic.List[string]
        $copy = New-Object System.Collections.Generic.List[object]
        foreach ($f in $r.Set.Files) { $copy.Add($f) }
        if ($lic) { $copy.Add(@{ Source = $lic; Dest = 'LICENSE'; Text = $licText }) }
        foreach ($f in ($copy | Sort-Object { $_.Dest })) {
            if ([IO.Path]::IsPathRooted($f.Source)) { $src = $f.Source } else { $src = Join-Path $repo ($f.Source -replace '/', '\') }
            $dst = Join-Path $Target ($f.Dest -replace '/', '\')
            $dir = Split-Path -Parent $dst
            if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir) }
            if ($f.Text) { [IO.File]::WriteAllText($dst, $f.Text, $utf8) } else { [IO.File]::Copy($src, $dst, $true) }
            $h = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash.ToLower()
            $rows.Add('| ' + $f.Dest + ' | ' + $h + ' |')
        }
        $head = (& git -C $repo rev-parse --short HEAD).Trim()
        $rep = @('# Export report', '', ('Exported by lab_publish.ps1 from workbench commit ' + $head + '. Files: ' + $copy.Count + '. License: ' + $m.license + '.'), '',
            '| File | SHA-256 |', '|---|---|') + $rows
        [IO.File]::WriteAllText((Join-Path $Target 'publish_report.md'), (($rep -join "`r`n") + "`r`n"), $utf8)
        Write-Output ('EXPORTED ' + $copy.Count + ' files -> ' + $Target)
        if ($Commit) {
            if (-not (Test-Path -LiteralPath (Join-Path $Target '.git'))) { & git -C $Target init -q; if ($LASTEXITCODE -ne 0) { throw 'git init failed' } }
            & git -C $Target add -A
            $st = & git -C $Target status --porcelain
            if (-not $st) { Write-Output 'Nothing changed since the last export commit.' }
            else {
                & git -C $Target commit -q -m ('Export from workbench ' + $head)
                if ($LASTEXITCODE -ne 0) { throw 'git commit failed in the target' }
                Write-Output ('Committed locally in the target (not pushed): ' + (& git -C $Target log --oneline -1))
            }
        }
        exit 0
    }
    'selftest' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('lab_publish_selftest_' + [Guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $tmp)
        try {
            $fail = 0
            function Assert([bool]$ok, [string]$what) { if ($ok) { Write-Output ('  ok    ' + $what) } else { Write-Output ('  FAIL  ' + $what); $script:fail++ } }
            # made-up "third-party" table: nothing here comes from a game or a mod
            $src = '{' + "`n" + '    "K_One": "The purple lighthouse hums softly at seven o''clock",' + "`n" + '    "K_Two": "Short line",' + "`n" + '    "K_Three": "Line one\nline two of the zebra almanac is here"' + "`n" + '}'
            $idx = New-Object LabPublishIndex(25, 4)
            $idx.AddJson($src, 'fixture.json')
            Assert ($idx.Count -eq 2) 'index takes the long values only (2 of 3)'
            $idx.AddJson('{ "K_Num": "%1 %2 %3 %4 <LINE> %5 %6 %7 %8 %9" }', 'fixture.json')
            Assert ($idx.Count -eq 2) 'a value of numbers and tokens only is not indexed'
            $bad = "# notes`r`nWrite-Host 'the PURPLE lighthouse hums softly at seven o''clock'`r`n"
            $h = $idx.Scan($bad)
            Assert ($h.Count -eq 1 -and $h[0].Line -eq 2) 'a copied value is caught (case and quotes ignored), line 2'
            $wrapped = "Line one`r`nline two of the zebra`r`n  almanac is here"
            Assert ($idx.Scan($wrapped).Count -eq 1) 'a value wrapped over two lines is caught'
            Assert ($idx.Scan('the purple lighthouse hums softly, then stops').Count -eq 0) 'a partial overlap is not a hit'
            $clean = 'function Get-Thing { return 42 }'
            Assert ($idx.Scan($clean).Count -eq 0) 'a clean file passes'
            # personal data rules on made-up samples, glued from pieces so this file itself stays clean for the check
            $rules = Get-PersonalRules $repo
            $samples = @(
                @{ T = ('mail: someone' + '@' + 'example.org'); Want = 'e-mail' },
                @{ T = ('path C' + ':\Users\someone\Desktop'); Want = 'user profile path' },
                @{ T = ('see Q' + ':\Games\Thing'); Want = 'absolute local path' },
                @{ T = ('cd /' + 'q/Games/Thing'); Want = 'absolute local path (Git Bash)' },
                @{ T = ('id 7656119' + '0000000000'); Want = 'SteamID64' },
                @{ T = ('RCONPass' + 'word=hunter22'); Want = 'secret assignment' }
            )
            foreach ($s in $samples) {
                $hit = $false
                foreach ($r in $rules) { if ($r.Name -eq $s.Want -and $s.T -match $r.Rx) { $hit = $true } }
                Assert $hit ('personal rule fires: ' + $s.Want)
            }
            $quiet = @('HKCU:\Software\Valve', "'E:\s*(\S.*)'", 'password = $env:PZ_RCON', 'https://example.org/x/abcd', '---@diagnostic disable',
                'media/lua/shared/Translate', "-replace '/n/', ' '", 'a/b/c.json')
            foreach ($q in $quiet) {
                $any = $false
                foreach ($r in $rules) { if ($r.Name -notlike 'personal name*' -and $q -match $r.Rx) { $any = $true } }
                Assert (-not $any) ('no false alarm: ' + $q)
            }
            # glob conversion
            Assert ('games/x/vanilla/a/b.json' -match (Convert-GlobToRegex '**/vanilla/**')) 'glob **/vanilla/** matches nested'
            Assert ('_shared/scripts/a.ps1' -match (Convert-GlobToRegex '_shared/scripts/*.ps1')) 'glob * matches a file'
            Assert (-not ('_shared/scripts/sub/a.ps1' -match (Convert-GlobToRegex '_shared/scripts/*.ps1'))) 'glob * stays in one folder'
            if ($script:fail -gt 0) { Write-Output ('LAB_PUBLISH SELFTEST FAILED: ' + $script:fail); exit 1 }
            Write-Output 'LAB_PUBLISH SELFTEST PASSED'
            exit 0
        }
        finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
