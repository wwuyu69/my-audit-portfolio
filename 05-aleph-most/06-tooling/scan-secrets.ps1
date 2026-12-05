# scan-secrets.ps1 - M0 baseline sensitive-data sweep (read-only; output is masked; bounded runtime)
# Usage: powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools\scan-secrets.ps1 -RepoRoot <path> -OutFile <path>
param(
    [Parameter(Mandatory = $true)][string]$RepoRoot,
    [string]$OutFile,
    [int]$MaxLineChars = 2000,
    [int]$MaxFileBytes = 1048576
)

$ErrorActionPreference = 'Stop'
$git = 'D:\Git\cmd\git.exe'
if (-not (Test-Path -LiteralPath $git)) { $git = 'git' }

$binaryExt = @('.png','.jpg','.jpeg','.gif','.wasm','.contract','.pack','.idx','.rev','.zip','.gz','.pdf','.ico','.woff','.woff2','.ttf')

$patterns = @(
    @{ L='PEM-PRIVATE-KEY';  R='-----BEGIN [A-Z ]*PRIVATE KEY-----' },
    @{ L='PEM-CERT-OR-KEY';  R='-----BEGIN (CERTIFICATE|EC PARAMETERS|OPENSSH PRIVATE KEY)-----' },
    @{ L='HEX64-SECRET';     R='0x[0-9a-fA-F]{64}' },
    @{ L='HEX64-BARE';       R='(?<![0-9a-fA-F])[0-9a-fA-F]{64}(?![0-9a-fA-F])' },
    @{ L='SUBSTRATE-SEED';   R='//(Alice|Bob|Charlie|Dave|Eve|Ferdie)' },
    @{ L='MNEMONIC-PHRASE';  R='bottom drive obey lake curtain smoke basket hold race lonely fit walk' },
    @{ L='CLOUD-ACCESS-KEY'; R='AKIA[0-9A-Z]{16}' },
    @{ L='VCS-TOKEN';        R='(gh[pousr]_[A-Za-z0-9]{20,}|glpat-[A-Za-z0-9_\-]{20,}|xox[baprs]-[A-Za-z0-9\-]{10,})' },
    @{ L='API-KEY-PREFIX';   R='(sk_live_[A-Za-z0-9]{10,}|sk_test_[A-Za-z0-9]{10,}|sk-[A-Za-z0-9]{20,}|pk_live_[A-Za-z0-9]{10,})' },
    @{ L='JWT';              R='eyJ[A-Za-z0-9_\-]{6,}\.[A-Za-z0-9_\-]{6,}\.[A-Za-z0-9_\-]{6,}' },
    @{ L='ASSIGNED-SECRET';  R='(?i)(password|passwd|secret|api[_-]?key|apikey|access[_-]?key|private[_-]?key|auth[_-]?token|mnemonic|seed[_-]?phrase)\s*[:=]\s*["'']?[^\s"'',;#]{4,}' },
    @{ L='URI-CREDENTIAL';   R='[a-zA-Z][a-zA-Z0-9+.\-]*://[^/\s:@]+:[^/\s@]+@[^\s/]+' },
    @{ L='PUBLIC-IPV4';      R='(?<![\d.])((?!10\.|127\.|0\.|169\.254\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d))(?![\d.])' }
)

function Redact([string]$s) {
    if ($s.Length -le 6) { return '<REDACTED>' }
    $keep = [Math]::Min(6, [int]($s.Length / 6) + 2)
    return ($s.Substring(0, $keep) + '<REDACTED:len=' + $s.Length + '>')
}

function Mask-Line([string]$line, [string]$cls) {
    $m = $line
    if ($cls -eq 'ASSIGNED-SECRET') {
        $m = [regex]::Replace($m, '(?i)((password|passwd|secret|api[_-]?key|apikey|access[_-]?key|private[_-]?key|auth[_-]?token|mnemonic|seed[_-]?phrase)\s*[:=]\s*["'']?)([^\s"'',;#]{4,})', { param($x) $x.Groups[1].Value + '<REDACTED:len=' + $x.Groups[3].Value.Length + '>' })
    } elseif ($cls -eq 'URI-CREDENTIAL') {
        $m = [regex]::Replace($m, '(://[^/\s:@]+:)([^/\s@]+)(@)', '$1<REDACTED>$3')
    } elseif ($cls -eq 'PUBLIC-IPV4') {
        $m = [regex]::Replace($m, '(?<![\d.])((?!10\.|127\.|0\.|169\.254\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d))(?![\d.])', { param($x) Redact $x.Value })
    } elseif ($cls -eq 'MNEMONIC-PHRASE') {
        $m = '<REDACTED mnemonic phrase>'
    } else {
        foreach ($p in $patterns) {
            if ($p.L -eq $cls) { $m = [regex]::Replace($m, $p.R, { param($x) Redact $x.Value }); break }
        }
    }
    if ($m.Length -gt 180) { $m = $m.Substring(0, 180) + '...' }
    return $m.Trim()
}

$tracked = & $git -C $RepoRoot ls-tree -r --name-only HEAD
$rows = New-Object System.Collections.Generic.List[string]
$notes = New-Object System.Collections.Generic.List[string]
$hits = @{}
$scanned = 0; $skippedBin = 0; $skippedBig = 0; $multiHitFiles = @{}

foreach ($rel in $tracked) {
    $ext = [System.IO.Path]::GetExtension($rel).ToLowerInvariant()
    if ($binaryExt -contains $ext) { $skippedBin++; continue }
    $full = Join-Path $RepoRoot ($rel -replace '/', '\')
    if (-not (Test-Path -LiteralPath $full)) { $skippedBin++; continue }
    $size = (Get-Item -LiteralPath $full).Length
    if ($size -gt $MaxFileBytes) {
        $skippedBig++
        $notes.Add(('SIZE-SKIP      | {0} | {1} bytes (exceeds single-pass cap; covered by filename/structural check only)' -f $rel, $size))
        continue
    }
    $scanned++
    $ln = 0
    $perFile = 0
    foreach ($line in [System.IO.File]::ReadLines($full)) {
        $ln++
        $probe = if ($line.Length -gt $MaxLineChars) { $line.Substring(0, $MaxLineChars) } else { $line }
        foreach ($p in $patterns) {
            if ([regex]::IsMatch($probe, $p.R)) {
                if (-not $hits.ContainsKey($p.L)) { $hits[$p.L] = 0 }
                $hits[$p.L]++
                $perFile++
                if ($perFile -le 3) { $rows.Add(('{0} | {1}:{2} | {3}' -f $p.L, $rel, $ln, (Mask-Line $probe $p.L))) }
                break
            }
        }
        if ($perFile -gt 3 -and -not $multiHitFiles.ContainsKey($rel)) {
            $multiHitFiles[$rel] = 1
            $rows.Add(('...TRUNCATED   | {0} | further hits in this file suppressed (max 3 per file)' -f $rel))
        }
    }
}

$byName = New-Object System.Collections.Generic.List[string]
foreach ($rel in $tracked) {
    if ($rel -match '(?i)(jwtsecret|p2p_secret|/keystore/|\.env$|\.pem$|\.key$|id_rsa|password)') {
        $byName.Add(('FILENAME-SENSITIVE | {0}' -f $rel))
    }
}

$header = New-Object System.Collections.Generic.List[string]
$header.Add('M0 BASELINE SENSITIVE-DATA SWEEP (all values masked)')
$header.Add('repo_root      : ' + $RepoRoot)
$header.Add('scanned_at     : ' + (Get-Date).ToString('yyyy-MM-ddTHH:mm:ssK'))
$header.Add('scope          : git-tracked files at HEAD (git ls-tree -r --name-only HEAD)')
$header.Add('files_scanned  : ' + $scanned)
$header.Add('files_skipped  : ' + $skippedBin + ' binary/absent, ' + $skippedBig + ' oversized')
$header.Add('line_hits      : ' + $rows.Count)
$header.Add('filename_hits  : ' + $byName.Count)
$header.Add('--- class summary ---')
if ($hits.Count -eq 0) { $header.Add('  (no line-level hit)') }
foreach ($k in ($hits.Keys | Sort-Object)) { $header.Add(('  {0,-18} {1}' -f $k, $hits[$k])) }
$header.Add('--- oversized files (not line-scanned) ---')
if ($notes.Count -eq 0) { $header.Add('NONE') } else { $header.AddRange([string[]]$notes) }
$header.Add('--- filename-level sensitive artifacts ---')
if ($byName.Count -eq 0) { $header.Add('NONE') } else { $header.AddRange([string[]]$byName) }
$header.Add('--- line-level findings (masked, max 3 per file) ---')
if ($rows.Count -eq 0) { $header.Add('NONE') } else { $header.AddRange([string[]]$rows) }

if ($OutFile) {
    [System.IO.File]::WriteAllLines($OutFile, [string[]]$header, (New-Object System.Text.UTF8Encoding($false)))
    Write-Output ('written: ' + $OutFile)
} else {
    $header | Write-Output
}
