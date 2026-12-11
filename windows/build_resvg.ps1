<#
.SYNOPSIS
    puikit-resvg for Windows: resvg's C API as one self-contained DLL per
    architecture, checked, then zipped with its licenses and a manifest.

.DESCRIPTION
    resvg (sources.json) is built by the pinned Rust toolchain, installed by
    rustup into .cache (nothing outside this repository changes), with resvg's
    production profile (LTO, one codegen unit, stripped) and its own
    Cargo.lock. The C runtime is linked statically (+crt-static), so the DLL
    imports nothing but Windows itself. resvg\shim.rs adds pkr_image_size (the
    size through pointers: ctypes on Windows ARM64 misreads the struct
    return). A Rust cdylib exports only the C API's resvg_ functions and the
    shim's pkr_ ones; the build checks it.

    The self-check (resvg\check.py) loads the DLL with ctypes, so it needs a
    Python of the *target* architecture (on a Windows-on-ARM machine the x64
    DLL loads into an x64 Python). Linking needs Visual Studio Build Tools
    with the C++ workload (VC.Tools.ARM64 for arm64), as for puikit-shaderc.

.PARAMETER Arch
    x64 or arm64.

.PARAMETER Python
    The Python that runs the self-check: its architecture must be -Arch.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File windows\build_resvg.ps1 -Arch arm64 -Python C:\Python315\python.exe
    powershell -ExecutionPolicy Bypass -File windows\build_resvg.ps1 -Arch x64 -Python C:\Python315-x64\python.exe
#>
[CmdletBinding()]
param(
    [ValidateSet('x64', 'arm64')]
    [string]$Arch = 'x64',
    [string]$Python = 'python'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Root  = Split-Path -Parent $PSScriptRoot
$Cache = Join-Path $Root '.cache'
$Out   = Join-Path $Root 'windows\build'

function Write-Step([string]$msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }

function Invoke-Checked([string]$what, [scriptblock]$block) {
    & $block
    if ($LASTEXITCODE -ne 0) { throw "$what failed (exit $LASTEXITCODE)" }
}

# sysconfig, not platform.machine(): an x64 Python emulated on ARM64 reports ARM64.
$machine = (& $Python -c "import sysconfig; print(sysconfig.get_platform())").Trim()
$want = @{ 'x64' = 'win-amd64'; 'arm64' = 'win-arm64' }[$Arch]
if ($machine -ne $want) {
    throw ("$Python is $machine, but the self-check of an $Arch DLL needs an $want " +
           "Python. Pass one with -Python.")
}

Write-Step 'Fetching the pinned sources'
$pins = @{}
foreach ($line in (& $Python (Join-Path $Root 'fetch_sources.py') $Cache 'puikit-resvg')) {
    if ($line -match '^([A-Z_]+)=(.*)$') { $pins[$Matches[1]] = $Matches[2] }
}
if ($LASTEXITCODE -ne 0) { throw 'fetch_sources.py failed' }
$Version = "$($pins.RESVG_VERSION)-$($pins.RELEASE)"
$Name = "puikit-resvg-$Version-windows-$Arch"
$Triple = @{ 'x64' = 'x86_64-pc-windows-msvc'; 'arm64' = 'aarch64-pc-windows-msvc' }[$Arch]

# --- linker: the MSVC environment for the target ----------------------------------

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path $vswhere)) {
    throw 'vswhere.exe not found. Install Visual Studio Build Tools with the C++ workload.'
}
$vsPath = & $vswhere -latest -products * -property installationPath `
    -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64
if (-not $vsPath) { throw 'No Visual Studio install with the C++ toolset was found.' }
$native = $env:PROCESSOR_ARCHITEW6432
if (-not $native) { $native = $env:PROCESSOR_ARCHITECTURE }
$hostArch = if ($native -eq 'ARM64') { 'arm64' } else { 'amd64' }
$tgtArch = if ($Arch -eq 'x64') { 'amd64' } else { 'arm64' }
$devCmd = Join-Path $vsPath 'Common7\Tools\VsDevCmd.bat'
$output = cmd /c "`"$devCmd`" -arch=$tgtArch -host_arch=$hostArch -no_logo && set"
if ($LASTEXITCODE -ne 0) { throw "VsDevCmd.bat failed for -arch=$tgtArch" }
foreach ($line in $output) {
    if ($line -match '^([^=]+)=(.*)$') {
        Set-Item -Path "Env:$($Matches[1])" -Value $Matches[2] -ErrorAction SilentlyContinue
    }
}

# --- the pinned Rust toolchain, in the cache --------------------------------------

Write-Step "Rust $($pins.RUST) for $Triple"
$env:RUSTUP_HOME = Join-Path $Cache 'rustup-win'
$env:CARGO_HOME = Join-Path $Cache 'cargo-win'
$rustup = Join-Path $env:CARGO_HOME 'bin\rustup.exe'
if (-not (Test-Path $rustup)) {
    New-Item -ItemType Directory -Force -Path $Cache | Out-Null
    $hostTriple = if ($hostArch -eq 'arm64') { 'aarch64-pc-windows-msvc' } else { 'x86_64-pc-windows-msvc' }
    $init = Join-Path $Cache 'rustup-init.exe'
    Invoke-WebRequest "https://static.rust-lang.org/rustup/dist/$hostTriple/rustup-init.exe" -OutFile $init
    Invoke-Checked 'rustup-init' { & $init -y --no-modify-path --profile minimal --default-toolchain none }
}
$env:PATH = "$(Join-Path $env:CARGO_HOME 'bin');$env:PATH"
Invoke-Checked 'rustup toolchain install' {
    & $rustup toolchain install $pins.RUST --profile minimal --target $Triple
}
$env:RUSTUP_TOOLCHAIN = $pins.RUST

# --- build ------------------------------------------------------------------------

Write-Step "Building $Name"
$env:CARGO_TARGET_DIR = Join-Path $Out 'resvg-target'
$env:RUSTFLAGS = '-C target-feature=+crt-static'
Invoke-Checked 'shim' { & $Python (Join-Path $Root 'resvg\apply_shim.py') $pins.RESVG_DIR }
Push-Location $pins.RESVG_DIR
try {
    Invoke-Checked 'cargo build' {
        cargo build --locked --profile production -p resvg-capi --target $Triple
    }
} finally { Pop-Location }
$Built = Join-Path $env:CARGO_TARGET_DIR "$Triple\production\resvg.dll"
if (-not (Test-Path $Built)) { throw "resvg.dll was not produced at $Built" }

$Stage = Join-Path $Out $Name
if (Test-Path $Stage) { Remove-Item -Recurse -Force $Stage }
New-Item -ItemType Directory -Force -Path (Join-Path $Stage 'licenses') | Out-Null
$Dll = Join-Path $Stage 'puikit-resvg.dll'
Copy-Item $Built $Dll

# --- verify -----------------------------------------------------------------------

Write-Step 'Verifying the DLL'
$exports = & dumpbin.exe /EXPORTS $Dll |
    Select-String -Pattern '^\s+\d+\s+[0-9A-F]+\s+[0-9A-F]{8}\s+(\S+)' |
    ForEach-Object { $_.Matches[0].Groups[1].Value }
$stray = $exports | Where-Object { $_ -notmatch '^(resvg_|pkr_)' }
if (-not $exports -or $stray) { throw "unexpected exports: $($stray -join ' ')" }
# Windows itself only: no C runtime to ship (+crt-static), nothing third-party.
$imports = & dumpbin.exe /DEPENDENTS $Dll |
    Select-String -Pattern '^\s{4}(\S+\.dll)$' |
    ForEach-Object { $_.Matches[0].Groups[1].Value }
$sys32 = Join-Path $env:WINDIR 'System32'
$foreign = $imports | Where-Object {
    $_ -match '^(VCRUNTIME|MSVCP|ucrtbase|api-ms-win-crt-)' -or
    (($_ -notmatch '^api-ms-win-') -and -not (Test-Path (Join-Path $sys32 $_)))
}
if ($foreign) { throw "imports beyond Windows itself: $($foreign -join ' ')" }
$header = & dumpbin.exe /HEADERS $Dll | Select-String -Pattern 'machine \((\S+)\)'
$machineOk = @{ 'x64' = 'x64'; 'arm64' = 'ARM64' }[$Arch]
if (-not $header -or $header.Matches[0].Groups[1].Value -ne $machineOk) {
    throw "not an $Arch image: $header"
}
Write-Host "    exports: $($exports.Count) resvg_ / pkr_ functions"
Write-Host "    imports: $($imports -join ' ')"

# --- licenses, self-check, zip ------------------------------------------------------

Write-Step "Packaging $Name"
Invoke-Checked 'licenses' {
    & $Python (Join-Path $Root 'resvg\licenses.py') $pins.RESVG_DIR (Join-Path $Stage 'licenses')
}
$manifest = & $Python (Join-Path $Root 'resvg\check.py') $Dll $pins.RESVG_VERSION $pins.RUST
if ($LASTEXITCODE -ne 0) { throw 'the self-check failed' }
[System.IO.File]::WriteAllText((Join-Path $Stage 'manifest.json'), (($manifest -join "`n") + "`n"))

$Zip = Join-Path $Out "$Name.zip"
if (Test-Path $Zip) { Remove-Item -Force $Zip }
$zipper = @'
import pathlib, sys, zipfile
stage, out = pathlib.Path(sys.argv[1]), sys.argv[2]
# Crates' license files are dated 1970; strict_timestamps=False writes 1980.
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, strict_timestamps=False) as z:
    for f in sorted(stage.rglob("*")):
        z.write(f, f.relative_to(stage.parent).as_posix())
'@
Invoke-Checked 'zip' { $zipper | & $Python - $Stage $Zip }
$hash = (Get-FileHash -Algorithm SHA256 $Zip).Hash.ToLower()
[System.IO.File]::WriteAllText("$Zip.sha256", "$hash  $Name.zip`n")
(Get-Item $Dll).Length
Write-Host "$hash  $Name.zip"
