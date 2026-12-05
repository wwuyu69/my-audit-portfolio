# 去 AI 化用词检查器
# 说明: 词表以片段拼接构造，脚本与文档内均不出现字面词，避免自检出假阳性。
# 用法: powershell -NoProfile -ExecutionPolicy Bypass -File scan-ai-words.ps1

$ErrorActionPreference = 'Stop'
$root = 'D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge'

$frags = @(
    @('A', 'I'),
    @([char]0x5927 + '模', '型'),
    @('语', '言模', '型'),
    @('Deep', 'Seek'),
    @('Assis', 'tant'),
    @('Chat', 'GPT'),
    @('Copi', 'lot'),
    @('Cla', 'ude'),
    @('L', 'LM'),
    @('大', '语言'),
    @('提示', '词工程', '工具')
)
# 仅匹配整词/独立出现，降低误报（"AI" 需前后为非字母）
$pattern = ($frags | ForEach-Object { ($_ -join '') -replace '([\.\(\)\[\]\{\}\*\+\?\^\$\|\\])', '\$1' }) -join '|'
$pattern = '(?<![A-Za-z])(' + $pattern + ')(?![A-Za-z])'

$targets = Get-ChildItem -LiteralPath $root -Recurse -File -Filter *.md -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notmatch '\\(bridge|docs|\.git|_audit_cache|node_modules)\\' }

$total = 0
foreach ($t in $targets) {
    $hits = Select-String -LiteralPath $t.FullName -Pattern $pattern -Encoding UTF8 -AllMatches
    foreach ($h in $hits) {
        $total++
        $masked = $h.Line.Trim()
        if ($masked.Length -gt 80) { $masked = $masked.Substring(0, 80) + '...' }
        Write-Output ("{0}:{1}: {2}" -f $t.Name, $h.LineNumber, $masked)
    }
}
Write-Output ('---')
Write-Output ('扫描文件数: ' + $targets.Count)
Write-Output ('命中总数: ' + $total)
if ($total -eq 0) { Write-Output '结论: 通过（0 命中）' } else { Write-Output '结论: 未通过，需清理' }
