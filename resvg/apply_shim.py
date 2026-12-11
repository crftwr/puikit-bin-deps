"""Append resvg/shim.rs to the C API's lib.rs, once.

    python resvg/apply_shim.py <resvg source dir>
"""

import pathlib
import sys

MARKER = "// --- puikit-resvg: appended"

shim = (pathlib.Path(__file__).parent / "shim.rs").read_text(encoding="utf-8")
lib = pathlib.Path(sys.argv[1]) / "crates" / "c-api" / "lib.rs"
text = lib.read_text(encoding="utf-8")
if MARKER in text:
    text = text[: text.index(MARKER)].rstrip("\n") + "\n"
lib.write_text(text + shim, encoding="utf-8", newline="\n")
print(f"shim: {lib}")
