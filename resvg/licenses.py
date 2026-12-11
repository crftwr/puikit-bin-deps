"""Gather the license texts puikit-resvg must ship: resvg's own and those of
every crate linked into the library (the C API crate's normal dependencies,
on any target), into <dest>/<crate>-<version>/, with an index.

    python3 resvg/licenses.py <resvg source dir> <dest dir>

Needs the pinned toolchain's cargo on PATH (the build scripts set it).
A crate whose package carries no license file is listed in the index with
its SPDX expression and reported, so a release can look at it.
"""
import json
import shutil
import subprocess
import sys
from pathlib import Path

PATTERNS = ("LICENSE", "LICENCE", "COPYING", "NOTICE", "COPYRIGHT")


def main() -> int:
    src, dest = Path(sys.argv[1]), Path(sys.argv[2])
    dest.mkdir(parents=True, exist_ok=True)
    tree = subprocess.run(
        ["cargo", "tree", "--locked", "-p", "resvg-capi", "-e", "normal", "--target", "all",
         "--prefix", "none", "--format", "{p}"],
        cwd=src, check=True, capture_output=True, text=True).stdout
    wanted = set()
    for line in tree.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[1].startswith("v"):
            wanted.add((parts[0], parts[1][1:]))
    meta = json.loads(subprocess.run(
        ["cargo", "metadata", "--locked", "--format-version", "1"],
        cwd=src, check=True, capture_output=True, text=True).stdout)
    index, missing = [], []
    for pkg in sorted(meta["packages"], key=lambda p: (p["name"], p["version"])):
        if (pkg["name"], pkg["version"]) not in wanted or pkg["name"] == "resvg-capi":
            continue
        folder = Path(pkg["manifest_path"]).parent
        files = [f for f in folder.iterdir()
                 if f.is_file() and f.name.upper().startswith(PATTERNS)]
        # A workspace crate (resvg, usvg) carries the workspace's licenses.
        if not files and str(folder).startswith(str(src)):
            files = [f for f in src.iterdir() if f.is_file() and f.name.upper().startswith(PATTERNS)]
        out = dest / f"{pkg['name']}-{pkg['version']}"
        out.mkdir(exist_ok=True)
        for f in files:
            shutil.copy2(f, out / f.name)
        lic = pkg.get("license") or "(see files)"
        index.append(f"{pkg['name']} {pkg['version']}  {lic}")
        if not files:
            missing.append(f"{pkg['name']} {pkg['version']} ({lic})")
            out.rmdir()
    (dest / "INDEX.txt").write_text(
        "Crates linked into puikit-resvg, with their licenses (SPDX).\n"
        "Each has its license files in the folder of the same name.\n\n"
        + "\n".join(index) + "\n")
    for m in missing:
        print(f"licenses: no license file in {m}", file=sys.stderr)
    print(f"licenses: {len(index)} crates", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
