# run-m2-matrix.ps1 - reproduce the full M2 dual-track matrix (ASCII only)
# usage: powershell -NoProfile -ExecutionPolicy Bypass -File tools\run-m2-matrix.ps1
param([string]$RepoRoot = 'D:\2024\2026ym\DSH\sj\05-aleph-most')

$ErrorActionPreference = 'Continue'
$node = Join-Path $RepoRoot '_audit_tmp\env\node-v20.6.0-win-x64'
$env:PATH = $node + ';' + $env:PATH
$env:TMP = Join-Path $RepoRoot '_audit_tmp\tmp'
$env:TEMP = $env:TMP
$env:LOCALAPPDATA = Join-Path $RepoRoot '_audit_tmp\appdata'
New-Item -ItemType Directory -Force -Path $env:TMP | Out-Null

$ev = Join-Path $RepoRoot '20-m2\evidence'
New-Item -ItemType Directory -Force -Path $ev | Out-Null

$eth = Join-Path $RepoRoot 'eth'
$hh = Join-Path $eth 'node_modules\.bin\hardhat.cmd'
$dual = @(Get-ChildItem (Join-Path $RepoRoot 'test\_poc_\eth\T*.js'), (Join-Path $RepoRoot 'test\_holds_\eth\T*.js') |
    ForEach-Object { $_.FullName })
$project = @(Get-ChildItem (Join-Path $eth 'test\*.js') |
    Where-Object { $_.Name -ne 'BenchmarkMost.js' } | ForEach-Object { $_.FullName })

Push-Location $eth
try {
    Write-Output '== dual track on baseline =='
    Remove-Item Env:EXPECT_FIXED -ErrorAction SilentlyContinue
    & $hh test @dual *>&1 | Tee-Object -FilePath (Join-Path $ev 'baseline-dual-track.log') | Select-String -Pattern 'passing|failing'

    Write-Output '== dual track on patched build =='
    $env:EXPECT_FIXED = '1'
    & $hh --config hardhat.fixed.config.js test @dual *>&1 | Tee-Object -FilePath (Join-Path $ev 'fixed-dual-track.log') | Select-String -Pattern 'passing|failing'
    Remove-Item Env:EXPECT_FIXED -ErrorAction SilentlyContinue

    Write-Output '== project suite on baseline =='
    & $hh test @project *>&1 | Tee-Object -FilePath (Join-Path $ev 'baseline-project-suite.log') | Select-String -Pattern 'passing|failing'

    Write-Output '== project suite on patched build =='
    & $hh --config hardhat.fixed.config.js test @project *>&1 | Tee-Object -FilePath (Join-Path $ev 'fixed-project-suite.log') | Select-String -Pattern 'passing|failing'
} finally {
    Pop-Location
}

Write-Output '== config invariant: baseline =='
node (Join-Path $RepoRoot 'test\_holds_\config\T2_production_threshold.js') *>&1 |
    Tee-Object -FilePath (Join-Path $ev 't2-baseline.log') | Select-Object -Last 3

Write-Output '== config invariant: patched =='
$env:CONFIG_ROOT = Join-Path $RepoRoot 'src_fixed\config'
node (Join-Path $RepoRoot 'test\_holds_\config\T2_production_threshold.js') *>&1 |
    Tee-Object -FilePath (Join-Path $ev 't2-patched.log') | Select-Object -Last 3
Remove-Item Env:CONFIG_ROOT -ErrorAction SilentlyContinue

Write-Output ('logs written to ' + $ev)
