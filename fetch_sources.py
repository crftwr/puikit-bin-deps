"""Download and unpack the sources pinned in sources.json, verifying each
SHA-256 (a mismatch stops the build). Shared by every platform's script.

    python3 fetch_sources.py <cache dir>      # prints KEY=path lines
"""
import hashlib
import json
import sys
import tarfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent


def main() -> int:
    cache = Path(sys.argv[1]).resolve()
    pins = json.loads((ROOT / "sources.json").read_text())
    for s in pins["sources"]:
        folder = cache / "downloads" / s["name"]
        folder.mkdir(parents=True, exist_ok=True)
        archive = folder / Path(s["url"]).name
        if not archive.exists():
            urllib.request.urlretrieve(s["url"], archive)
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        if digest != s["sha256"]:
            archive.unlink()
            sys.exit(f"{s['name']}: sha256 {digest} is not the pinned {s['sha256']}")
        dest = cache / "src" / f"{s['name']}-{s['version']}"
        if not dest.exists():
            with tarfile.open(archive) as t:
                top = {m.name.split("/", 1)[0] for m in t.getmembers()}
                if len(top) != 1:
                    sys.exit(f"{s['name']}: the archive has no single top folder")
                t.extractall(cache / "src", filter="data")
            (cache / "src" / top.pop()).rename(dest)
        key = s["name"].upper().replace("-", "_")
        print(f"{key}_DIR={dest}")
        print(f"{key}_VERSION={s['version']}")
    print(f"RELEASE={pins['release']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
