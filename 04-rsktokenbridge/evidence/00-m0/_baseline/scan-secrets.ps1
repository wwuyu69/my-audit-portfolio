# M0 脱敏扫描器（只输出掩码，不落明文）
# 用法: pwsh -File scan-secrets.ps1
# 范围: git ls-files 受控文件；单文件 >3MB 跳过；输出至 secret-scan.txt

$ErrorActionPreference = 'Stop'
$git  = 'D:\Git\cmd\git.exe'
$root = 'D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge'
$outFile = Join-Path $root '00-m0\_baseline\secret-scan.txt'

$tierA = [ordered]@{
    'PRIVATE_KEY_PEM' = '-----BEGIN [A-Z ]*PRIVATE KEY-----'
    'AWS_ACCESS_KEY'  = '\b(AKIA|ASIA)[0-9A-Z]{16}\b'
    'AWS_SECRET_NAME' = 'aws_secret_access_key'
    'INFURA_KEY_URL'  = 'infura\.io/(v3|ws/v3)/[0-9a-fA-F]{32}'
    'SLACK_TOKEN'     = 'xox[baprs]-[0-9A-Za-z-]{10,}'
    'SK_API_KEY'      = '\bsk-[A-Za-z0-9]{20,}'
    'MNEMONIC_FIELD'  = 'mnemonic\s*[:=]\s*["'']?([a-z]{3,}\s+){11,}[a-z]{3,}'
    'CRED_FIELD'      = '["'']?(password|passwd|secret|privateKey|private_key|apiKey|api_key)["'']?\s*[:=]\s*["''][^"'']{6,}["'']'
}
$tierB = [ordered]@{
    'HEX64' = '\b0x[0-9a-fA-F]{64}\b'
}
$tierC = [ordered]@{
    'PUBLIC_IPV4' = '\b(?!10\.|127\.|0\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.)((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\b'
}

function Mask([string]$v) {
    if ($v.Length -le 10) { return '***' }
    return $v.Substring(0, 4) + '***' + $v.Substring($v.Length - 3)
}

$files = & $git -C $root ls-files
$A = New-Object System.Collections.Generic.List[string]
$B = New-Object System.Collections.Generic.List[string]
$C = New-Object System.Collections.Generic.List[string]

foreach ($f in $files) {
    $p = Join-Path $root ($f -replace '/', '\')
    if (-not (Test-Path -LiteralPath $p)) { continue }
    if ((Get-Item -LiteralPath $p).Length -gt 3MB) { continue }
    $lines = Get-Content -LiteralPath $p -ErrorAction SilentlyContinue
    if (-not $lines) { continue }
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if ($line.Length -gt 500) { $line = $line.Substring(0, 500) }
        foreach ($k in $tierA.Keys) {
            $m = [regex]::Match($line, $tierA[$k])
            if ($m.Success) { $A.Add(('{0}:{1}: {2} => {3}' -f $f, ($i + 1), $k, (Mask $m.Value))) }
        }
        foreach ($k in $tierB.Keys) {
            $m = [regex]::Match($line, $tierB[$k])
            if ($m.Success) { $B.Add(('{0}:{1}: {2}' -f $f, ($i + 1), (Mask $m.Value))) }
        }
        foreach ($k in $tierC.Keys) {
            $m = [regex]::Match($line, $tierC[$k])
            if ($m.Success) { $C.Add(('{0}:{1}: {2} => {3}' -f $f, ($i + 1), $k, $m.Value)) }
        }
    }
}

$sb = New-Object System.Collections.Generic.List[string]
$sb.Add('# M0 脱敏扫描结果（自动生成；所有命中的敏感值均已掩码，无明文落盘）')
$sb.Add('# 生成时间: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz'))
$sb.Add('# 范围: git ls-files 受控文件 ' + $files.Count + ' 个；单文件 >3MB 跳过')
$sb.Add('')
$sb.Add('## A 级（疑似真实凭据，需人工确认）')
if ($A.Count -eq 0) { $sb.Add('  无命中') } else { $A | ForEach-Object { $sb.Add('  ' + $_) } }
$sb.Add('')
$sb.Add('## B 级（0x + 64 hex，多为 ABI/calldata/哈希噪声，按目录聚合）')
if ($B.Count -eq 0) {
    $sb.Add('  无命中')
} else {
    $sb.Add('  合计 ' + $B.Count + ' 处')
    $B | ForEach-Object { ($_ -split ':')[0] } | ForEach-Object {
        $seg = $_ -split '/'
        if ($seg.Count -ge 3) { $seg[0] + '/' + $seg[1] } else { $_ }
    } | Group-Object | Sort-Object Count -Descending | ForEach-Object { $sb.Add(('  {0,-46} {1}' -f $_.Name, $_.Count)) }
    $sb.Add('  样例（掩码，仅 20 条）:')
    $B | Select-Object -First 20 | ForEach-Object { $sb.Add('    ' + $_) }
}
$sb.Add('')
$sb.Add('## C 级（非内网公网 IPv4）')
if ($C.Count -eq 0) { $sb.Add('  无命中') } else { $C | ForEach-Object { $sb.Add('  ' + $_) } }
$sb.Add('')
$sb.Add('## 处置约定')
$sb.Add('  1. A 级命中一律不进任何报告正文；报告与清单中改用占位符 [REDACTED_*]。')
$sb.Add('  2. B 级默认视为噪声，除非同文件内出现凭据语义字段，才升级为 A 级。')
$sb.Add('  3. C 级公网 IP 在报告中统一替换为 [TARGET_IP]，仅保留网络名（如 mainnet / testnet）。')
$sb.Add('  4. 本文件自身含掩码样例，仍按内部资料管理，不对外分发。')

[System.IO.File]::WriteAllText($outFile, ($sb -join "`r`n") + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
'A级: ' + $A.Count + '  B级: ' + $B.Count + '  C级: ' + $C.Count
'输出: ' + $outFile
