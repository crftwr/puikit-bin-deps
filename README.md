# puikit-bin-deps

Binary dependencies for [PuiKit](https://github.com/crftwr/puikit).

Two libraries:

- **puikit-shaderc** — glslang and SPIRV-Cross, statically linked behind a
  five-function C API, so PuiKit can compile GLSL to SPIR-V and translate it to
  MSL, HLSL and GLSL ES without the Vulkan SDK's command-line tools installed.
- **puikit-resvg** — [resvg](https://github.com/linebender/resvg)'s C API as
  one self-contained library, so every PuiKit backend decodes SVG images
  (text included) the same way (`puikit/_resvg.py`).

> **This repository exists to serve PuiKit's builds and the apps built on it.**
> There is no support commitment and no schedule beyond "whenever PuiKit or an
> upstream fix requires it". If you want glslang or SPIRV-Cross binaries in
> general, the Vulkan SDK is the maintained answer; for resvg, its own
> releases and crate.

## What it is for

PuiKit looks a shader stage up in its disk cache, then in the loaded shader
bundles, and compiles it only when it is in neither. An app that ships a
complete bundle never compiles at run time and does not need this library.
It is needed where shaders are compiled:

- while developing shaders, and when making a bundle;
- running PuiKit's (or an app's) tests;
- an app that compiles shaders it cannot know in advance (user-written ones).

The PuiKit wheel on PyPI stays pure Python and does not contain the library.

puikit-resvg is optional the same way: without it, PuiKit shows an SVG image
as its alt text (macOS still draws SVG through the system's own decoder).

## Getting it

Download the asset for your platform from
[Releases](https://github.com/crftwr/puikit-bin-deps/releases) and check it
against the `.sha256` beside it:

| Asset | Platform |
|---|---|
| `puikit-shaderc-<ver>-macos-universal.zip` | macOS 14.0+, arm64 + x86_64 |
| `puikit-shaderc-<ver>-windows-x64.zip` | Windows x64 |
| `puikit-shaderc-<ver>-windows-arm64.zip` | Windows arm64 |
| `puikit-resvg-<ver>-macos-universal.zip` | macOS 14.0+, arm64 + x86_64 |
| `puikit-resvg-<ver>-windows-x64.zip` | Windows x64 |
| `puikit-resvg-<ver>-windows-arm64.zip` | Windows arm64 |

```
puikit-shaderc-<ver>-<platform>/
├── libpuikit-shaderc.dylib | puikit-shaderc.dll   the library
├── licenses/                                       glslang, SPIRV-Cross
└── manifest.json                                   ABI, versions, sha256, where it was checked
```

puikit-resvg's zip has the same shape (`libpuikit-resvg.dylib` |
`puikit-resvg.dll`, `licenses/` with one folder per Rust crate, `manifest.json`).

Put the library in PuiKit's `puikit/_bin/` (PuiKit's `scripts/fetch_shaderc.py`
and `scripts/fetch_resvg.py` do that, pinned by tag and SHA-256). PuiKit falls back to `glslang` and
`spirv-cross` on `PATH` when the library is absent.

## The API

`shim/puikit_shaderc.h`: `pks_abi`, `pks_version`, `pks_to_spirv`,
`pks_cross`, `pks_free`. The shim reproduces the command-line settings PuiKit
used (`glslang -V --target-env vulkan1.0`; `spirv-cross` MSL 2.1, HLSL SM 5.0,
GLSL ES 3.00, reflection), and its output is byte-identical to theirs.

puikit-resvg exports resvg's own C API (`resvg_*`, `crates/c-api/resvg.h` of
the pinned tag) unchanged; there is no shim.

## Building

```sh
sh macos/build.sh                                        # macOS, universal
sh macos/build_resvg.sh                                  # puikit-resvg, macOS
```
```powershell
powershell -ExecutionPolicy Bypass -File windows\build.ps1 -Arch x64 -Python <x64 python>
powershell -ExecutionPolicy Bypass -File windows\build.ps1 -Arch arm64 -Python <arm64 python>
powershell -ExecutionPolicy Bypass -File windows\build_resvg.ps1 -Arch x64 -Python <x64 python>
powershell -ExecutionPolicy Bypass -File windows\build_resvg.ps1 -Arch arm64 -Python <arm64 python>
```

See [CLAUDE.md](CLAUDE.md) for the requirements and the release steps.

## License

The build scripts and the shim: MIT ([LICENSE](LICENSE)). The library links
glslang (BSD-3-Clause and others, see its LICENSE.txt) and SPIRV-Cross
(Apache-2.0); both license texts ship in every asset. puikit-resvg links resvg
and its crates (MIT / Apache-2.0 and other permissive licenses, none GPL);
every crate's license text ships in its asset.
