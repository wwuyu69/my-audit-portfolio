# env.ps1 - dot-source to activate the audit toolchain (ASCII only)
# usage:  . .\tools\env.ps1
# note: TMP/TEMP are redirected into the workspace because child processes cannot write
#       to the machine temp directory under the current execution sandbox.
$root = Split-Path -Parent $PSScriptRoot
$env:CARGO_HOME  = Join-Path $root '_audit_tmp\toolchain\cargo'
$env:RUSTUP_HOME = Join-Path $root '_audit_tmp\toolchain\rustup'
$env:TMP  = Join-Path $root '_audit_tmp\tmp'
$env:TEMP = $env:TMP
New-Item -ItemType Directory -Force -Path $env:TMP | Out-Null
$env:PATH = (Join-Path $env:CARGO_HOME 'bin') + ';' +
            (Join-Path $root '_audit_tmp\env\node-v20.6.0-win-x64') + ';' + $env:PATH
Write-Output ('CARGO_HOME  = ' + $env:CARGO_HOME)
Write-Output ('RUSTUP_HOME = ' + $env:RUSTUP_HOME)
Write-Output ('TMP         = ' + $env:TMP)
Write-Output ('rustc       = ' + (& rustc --version))
Write-Output ('cargo       = ' + (& cargo --version))
Write-Output ('node        = ' + (& node --version))
