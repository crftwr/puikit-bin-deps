# puikit-bin-deps — working notes

Builds **puikit-shaderc**, the shader compiler library PuiKit loads with
ctypes (`puikit/shaderc/_lib.py`), and **puikit-resvg**, the SVG decoder
(`puikit/_resvg.py`), and publishes them as GitHub Release assets.
Modelled on `crftwr/xefm-bin-deps`.

## Invariants

1. **sources.json is the only place a version or hash lives.** Every build
   reads it through `fetch_sources.py`, which verifies the SHA-256 and stops
   on a mismatch. glslang and SPIRV-Cross are pinned to the same Vulkan SDK
   tag.
2. **Only the `pks_` functions are exported** (`shim/exports.txt` on macOS,
   `PKS_API` + hidden visibility elsewhere). Both builds check it.
3. **Nothing beyond the OS is linked.** macOS: only `/usr/lib`; Windows: the
   C/C++ runtime is static (`CMAKE_MSVC_RUNTIME_LIBRARY`), the DLL imports
   only `KERNEL32.dll`. The library does no file I/O, so the filename reason
   xefm-bin-deps has for `/MD` does not apply.
4. **Output equals the command-line tools'.** The shim mirrors `glslang -V
   --target-env vulkan1.0` and SPIRV-Cross's `main.cpp` for the options PuiKit
   passes. After any change to the shim or a bump, compare every stage PuiKit
   and XeFM compile (SPIR-V, MSL, HLSL, ESSL, reflection) against the CLI of
   the same tag, and the platforms against each other.
5. **ABI.** `PKS_ABI` changes with any signature or meaning; PuiKit's `_lib.ABI`
   refuses a library it does not know. A new ABI needs a PuiKit release that
   knows it before an app may fetch it.
6. `check/check.py` runs in every build: it loads the library, compiles,
   writes each target and the reflection, and writes `manifest.json`. It needs
   a Python of the library's architecture (on a Windows-on-ARM machine an x64
   Python for the x64 DLL).

## puikit-resvg

- resvg's own C API (`resvg-capi` crate), no shim; built with resvg's
  `production` profile and its `Cargo.lock` (`--locked`). The Rust toolchain
  is pinned in sources.json (`libraries.puikit-resvg.rust`) and installed by
  rustup into `.cache` (nothing outside the repository changes).
- Invariants 1, 3 and 6 hold as for shaderc: only `resvg_*` exported (a Rust
  cdylib exports nothing else; the builds check it); macOS links only
  `/usr/lib`, Windows has the CRT static (`+crt-static`) and imports only
  Windows DLLs; `resvg/check.py` renders a button with `<text>` and writes
  `manifest.json`. There is no ABI number: PuiKit checks for the functions it
  calls, and a resvg bump that changes a signature needs a PuiKit release.
- `resvg/licenses.py` copies every linked crate's LICENSE/COPYING/NOTICE
  (from `cargo tree` + `cargo metadata`) into `licenses/<crate>-<version>/`
  and fails when one has none. Check the list for GPL on a bump.
- Tag: `puikit-resvg-<resvg version>-<release>`; PuiKit pins it in
  `scripts/fetch_resvg.py`.

## Building

- macOS: `sh macos/build.sh`. CMake and Ninja come from PyPI into
  `.cache/venv`. Universal arm64 + x86_64, deployment target 14.0 (XeFM's
  floor). The x86_64 slice can be checked under Rosetta with
  `arch -x86_64 python3 check/check.py <dylib>`.
- macOS, puikit-resvg: `sh macos/build_resvg.sh` (rustup into `.cache`).
- Windows: `windows\build.ps1 -Arch x64|arm64 -Python <python of that arch>`
  (puikit-resvg: `windows\build_resvg.ps1`, same arguments).
  Needs Visual Studio Build Tools with the C++ workload (and
  `VC.Tools.ARM64` for arm64). An ARM64 host cross-compiles x64. The zip is
  written by Python's zipfile: PowerShell 5.1's `Compress-Archive` puts `\`
  in entry names.
  - In XeFM's clean `qa-win` VM (no MSVC in the snapshot), install Build
    Tools for the run as `qa-win-admin`:
    `vs_buildtools.exe --quiet --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --add Microsoft.VisualStudio.Component.VC.Tools.ARM64 --add Microsoft.VisualStudio.Component.VC.Tools.x86.x64 --add Microsoft.VisualStudio.Component.Windows11SDK.22621`
    (exit 3010 = installed, reboot pending; the build works without it).
    The image has `C:\Python315\python.exe` (arm64) and
    `C:\Python315-x64\python.exe` (x64).

## Releasing

Tag and asset prefix: `puikit-shaderc-<glslang tag>-<release>` (e.g.
`puikit-shaderc-vulkan-sdk-1.4.363.0-1`). `release` in sources.json counts
rebuilds of the same upstream pin (shim change, toolchain change); reset it to
1 on a bump.

1. Build all three assets; each writes `<asset>.zip` and `.zip.sha256`.
2. Check invariant 4.
3. `gh release create <tag> <zips> <sha256s> --title "puikit-shaderc <glslang tag> (release <n>)"`
   with a note: upstream versions, ABI, platforms, what changed.
4. Update the tag and the three SHA-256s pinned in PuiKit's
   `scripts/fetch_shaderc.py`.

## Bumping a pinned version

Take a new Vulkan SDK tag for both projects together. Download both GitHub tag
archives, put their SHA-256s in sources.json (neither project signs these
archives; the hash is what we saw when we pinned), reset `release` to 1,
rebuild, and check invariant 4 against the CLI tools of the new tag.
