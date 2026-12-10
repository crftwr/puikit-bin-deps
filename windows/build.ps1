<#
.SYNOPSIS
    puikit-shaderc for Windows: one self-contained DLL per architecture,
    checked, then zipped with its licenses and a manifest.

.DESCRIPTION
    glslang and SPIRV-Cross (sources.json) are built static and linked into
    puikit-shaderc.dll behind the shim, so the DLL exports only the pks_
    functions. The C/C++ runtime is static too (CMAKE_MSVC_RUNTIME_LIBRARY in
    CMakeLists.txt): the library does no file I/O, so the filename-encoding
    reason xefm-bin-deps has for /MD does not apply, and nothing has to be
    installed beside the DLL.

    The self-check (check\check.py) loads the DLL with ctypes, so it needs a
    Python of the *target* architecture. On a Windows-on-ARM machine the x64
    DLL loads into an x64 Python (it runs emulated); pass it with -Python.

.PARAMETER Arch
    x64 or arm64.

.PARAMETER Python
    The Python that runs the self-check: its architecture must be -Arch.
    Defaults to `python` on PATH.

.PARAMETER Clean
    Discard the build tree first (downloads and the tools venv are kept).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File windows\build.ps1 -Arch arm64
    powershell -ExecutionPolicy Bypass -File windows\build.ps1 -Arch x64 -Python C:\Python313-x64\python.exe
#>
[CmdletBinding()]
param(
    [ValidateSet('x64', 'arm64')]
    [string]$Arch = 'x64',
    [string]$Python = 'python',
    [switch]$Clean
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Root  = Split-Path -Parent $PSScriptRoot
$Cache = Join-Path $Root '.cache'
$Out   = Join-Path $Root 'windows\build'
$Tree  = Join-Path $Out "tree-$Arch"

function Write-Step([string]$msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }

function Invoke-Checked([string]$what, [scriptblock]$block) {
    & $block
    if ($LASTEXITCODE -ne 0) { throw "$what failed (exit $LASTEXITCODE)" }
}

# --- the check's Python must match the target -----------------------------------

$machine = (& $Python -c "import platform; print(platform.machine())").Trim()
$want = @{ 'x64' = 'AMD64'; 'arm64' = 'ARM64' }[$Arch]
if ($machine -ne $want) {
    throw ("$Python is $machine, but the self-check of an $Arch DLL needs an $want " +
           "Python. Pass one with -Python.")
}

# --- sources ------------------------------------------------------------------

Write-Step 'Fetching the pinned sources'
$pins = @{}
foreach ($line in (& $Python (Join-Path $Root 'fetch_sources.py') $Cache)) {
    if ($line -match '^([A-Z_]+)=(.*)$') { $pins[$Matches[1]] = $Matches[2] }
}
if ($LASTEXITCODE -ne 0) { throw 'fetch_sources.py failed' }
$Version = "$($pins.GLSLANG_VERSION)-$($pins.RELEASE)"
$Name = "puikit-shaderc-$Version-windows-$Arch"

# --- toolchain ----------------------------------------------------------------

function Import-VsEnvironment([string]$targetArch) {
    # VsDevCmd exports the compiler environment into a cmd session; the only way
    # to get it into this one is to run it and read back `set`.
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path $vswhere)) {
        throw 'vswhere.exe not found. Install Visual Studio Build Tools with the C++ workload.'
    }
    $vsPath = & $vswhere -latest -products * -property installationPath `
        -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64
    if (-not $vsPath) { throw 'No Visual Studio install with the C++ toolset was found.' }
    $devCmd = Join-Path $vsPath 'Common7\Tools\VsDevCmd.bat'
    # A native arm64 host cross-compiles rather than running the x64 toolset
    # emulated.
    $native = $env:PROCESSOR_ARCHITEW6432
    if (-not $native) { $native = $env:PROCESSOR_ARCHITECTURE }
    $hostArch = if ($native -eq 'ARM64') { 'arm64' } else { 'amd64' }
    $tgtArch = if ($targetArch -eq 'x64') { 'amd64' } else { 'arm64' }
    $output = cmd /c "`"$devCmd`" -arch=$tgtArch -host_arch=$hostArch -no_logo && set"
    if ($LASTEXITCODE -ne 0) { throw "VsDevCmd.bat failed for -arch=$tgtArch -host_arch=$hostArch" }
    foreach ($line in $output) {
        if ($line -match '^([^=]+)=(.*)$') {
            Set-Item -Path "Env:$($Matches[1])" -Value $Matches[2] -ErrorAction SilentlyContinue
        }
    }
    if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue)) {
        throw ("cl.exe is not on PATH for -arch=${tgtArch}: the $targetArch toolset is most " +
               'likely not installed (an arm64 target needs VC.Tools.ARM64).')
    }
}

Write-Step "Toolchain for $Arch"
Import-VsEnvironment $Arch

# CMake and Ninja from PyPI, in a venv of their own (whatever is on PATH aside).
$Venv = Join-Path $Cache 'venv-win'
$VenvBin = Join-Path $Venv 'Scripts'
if (-not (Test-Path (Join-Path $VenvBin 'cmake.exe'))) {
    Invoke-Checked 'venv' { & $Python -m venv $Venv }
    Invoke-Checked 'pip install cmake ninja' { & (Join-Path $VenvBin 'python.exe') -m pip install -q cmake ninja }
}
$env:PATH = "$VenvBin;$env:PATH"

# --- build --------------------------------------------------------------------

if ($Clean -and (Test-Path $Tree)) { Remove-Item -Recurse -Force $Tree }

Write-Step "Building $Name"
Invoke-Checked 'cmake configure' {
    cmake -S $Root -B $Tree -G Ninja -DCMAKE_BUILD_TYPE=Release `
        "-DGLSLANG_DIR=$($pins.GLSLANG_DIR)" "-DSPIRV_CROSS_DIR=$($pins.SPIRV_CROSS_DIR)" `
        "-DSPIRV_CROSS_VERSION=$($pins.SPIRV_CROSS_VERSION)"
}
Invoke-Checked 'cmake build' { cmake --build $Tree --target puikit-shaderc }

$Dll = Join-Path $Tree 'puikit-shaderc.dll'
if (-not (Test-Path $Dll)) { throw "puikit-shaderc.dll was not produced at $Dll" }

# --- verify -------------------------------------------------------------------

Write-Step 'Verifying the DLL'
# Exactly the shim's functions exported...
$exports = & dumpbin.exe /EXPORTS $Dll |
    Select-String -Pattern '^\s+\d+\s+[0-9A-F]+\s+[0-9A-F]{8}\s+(\S+)' |
    ForEach-Object { $_.Matches[0].Groups[1].Value } | Sort-Object
$expected = @('pks_abi', 'pks_cross', 'pks_free', 'pks_to_spirv', 'pks_version')
if (Compare-Object $exports $expected) {
    throw "unexpected exports: $($exports -join ' ')"
}
# ...and nothing imported but Windows itself: no MSVC runtime to ship.
$imports = & dumpbin.exe /DEPENDENTS $Dll |
    Select-String -Pattern '^\s{4}(\S+\.dll)$' |
    ForEach-Object { $_.Matches[0].Groups[1].Value }
$foreign = $imports | Where-Object { $_ -notmatch '^(KERNEL32|USER32|ADVAPI32|api-ms-win-core-.*)\.dll$' }
if ($foreign) { throw "imports beyond Windows itself: $($foreign -join ' ')" }
$header = & dumpbin.exe /HEADERS $Dll | Select-String -Pattern 'machine \((\S+)\)'
$machineOk = @{ 'x64' = 'x64'; 'arm64' = 'ARM64' }[$Arch]
if (-not $header -or $header.Matches[0].Groups[1].Value -ne $machineOk) {
    throw "not an $Arch image: $header"
}
Write-Host "    exports: $($exports -join ' ')"
Write-Host "    imports: $($imports -join ' ')"

# --- stage and zip ------------------------------------------------------------

Write-Step "Packaging $Name"
$Stage = Join-Path $Out $Name
if (Test-Path $Stage) { Remove-Item -Recurse -Force $Stage }
New-Item -ItemType Directory -Force -Path (Join-Path $Stage 'licenses') | Out-Null
Copy-Item $Dll $Stage
Copy-Item (Join-Path $pins.GLSLANG_DIR 'LICENSE.txt') (Join-Path $Stage 'licenses\glslang-LICENSE.txt')
Copy-Item (Join-Path $pins.SPIRV_CROSS_DIR 'LICENSE') (Join-Path $Stage 'licenses\SPIRV-Cross-LICENSE.txt')

$manifest = & $Python (Join-Path $Root 'check\check.py') (Join-Path $Stage 'puikit-shaderc.dll')
if ($LASTEXITCODE -ne 0) { throw 'the self-check failed' }
# UTF-8 without a BOM, LF, as the macOS build writes it.
[System.IO.File]::WriteAllText((Join-Path $Stage 'manifest.json'), (($manifest -join "`n") + "`n"))

# Zipped by Python, not Compress-Archive: Windows PowerShell 5.1 writes `\`
# into the entry names, which unzip elsewhere takes as part of a file name.
$Zip = Join-Path $Out "$Name.zip"
if (Test-Path $Zip) { Remove-Item -Force $Zip }
$zipper = @'
import pathlib, sys, zipfile
stage, out = pathlib.Path(sys.argv[1]), sys.argv[2]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for f in sorted(stage.rglob("*")):
        z.write(f, f.relative_to(stage.parent).as_posix())
'@
Invoke-Checked 'zip' { $zipper | & $Python - $Stage $Zip }
$hash = (Get-FileHash -Algorithm SHA256 $Zip).Hash.ToLower()
[System.IO.File]::WriteAllText("$Zip.sha256", "$hash  $Name.zip`n")
Write-Host "$hash  $Name.zip"
