"""The self-check every puikit-resvg build runs before packaging: load the
library with ctypes the way PuiKit does (puikit/_resvg.py), parse an SVG that
has a <text> element, render it at twice its size, and refuse unless the size
is right, the shape is drawn and the text put pixels where it stands (resvg
found a system font). Prints the asset's manifest (JSON) on success.

    python3 resvg/check.py <library> <resvg version> <rust version>
"""
import ctypes
import hashlib
import json
import platform
import sys
import sysconfig
from pathlib import Path

SVG = b"""<svg xmlns="http://www.w3.org/2000/svg" width="190" height="36" viewBox="0 0 190 36">
  <rect width="190" height="36" rx="6" fill="#0969da"/>
  <text x="95" y="24" text-anchor="middle" fill="#ffffff"
        font-family="Helvetica, Arial, sans-serif" font-size="15" font-weight="600">Download</text>
</svg>"""


class Transform(ctypes.Structure):
    _fields_ = [(n, ctypes.c_float) for n in "abcdef"]


class Size(ctypes.Structure):
    _fields_ = [("width", ctypes.c_float), ("height", ctypes.c_float)]


def main() -> int:
    path, version, rust = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
    lib = ctypes.CDLL(str(path))
    lib.resvg_options_create.restype = ctypes.c_void_p
    lib.resvg_options_load_system_fonts.argtypes = [ctypes.c_void_p]
    lib.resvg_options_destroy.argtypes = [ctypes.c_void_p]
    lib.resvg_parse_tree_from_data.argtypes = [ctypes.c_char_p, ctypes.c_size_t, ctypes.c_void_p,
                                               ctypes.POINTER(ctypes.c_void_p)]
    lib.resvg_parse_tree_from_data.restype = ctypes.c_int32
    lib.resvg_get_image_size.argtypes = [ctypes.c_void_p]
    lib.resvg_get_image_size.restype = Size
    lib.pkr_image_size.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
                                   ctypes.POINTER(ctypes.c_float)]
    lib.resvg_render.argtypes = [ctypes.c_void_p, Transform, ctypes.c_uint32, ctypes.c_uint32,
                                 ctypes.c_char_p]
    lib.resvg_tree_destroy.argtypes = [ctypes.c_void_p]

    opt = lib.resvg_options_create()
    lib.resvg_options_load_system_fonts(opt)
    tree = ctypes.c_void_p()
    rc = lib.resvg_parse_tree_from_data(SVG, len(SVG), opt, ctypes.byref(tree))
    if rc != 0:
        sys.exit(f"parse failed: {rc}")
    # The shim's out-parameters (resvg/shim.rs): the struct return itself is
    # read wrongly by ctypes on Windows ARM64, so it is checked only elsewhere.
    width, height = ctypes.c_float(), ctypes.c_float()
    lib.pkr_image_size(tree, ctypes.byref(width), ctypes.byref(height))
    if (width.value, height.value) != (190.0, 36.0):
        sys.exit(f"size {width.value}x{height.value}, expected 190x36")
    if sysconfig.get_platform() != "win-arm64":
        size = lib.resvg_get_image_size(tree)
        if (size.width, size.height) != (190.0, 36.0):
            sys.exit(f"size {size.width}x{size.height}, expected 190x36")
    w, h = 380, 72
    buf = ctypes.create_string_buffer(w * h * 4)
    lib.resvg_render(tree, Transform(2, 0, 0, 2, 0, 0), w, h, buf)
    lib.resvg_tree_destroy(tree)
    lib.resvg_options_destroy(opt)
    px = buf.raw

    def at(x, y):
        i = (y * w + x) * 4
        return px[i:i + 4]

    if at(20, 36) != bytes((0x09, 0x69, 0xDA, 0xFF)):
        sys.exit(f"the rect is not drawn: {at(20, 36).hex()}")
    # The word spans the middle of the button: some of its pixels are white.
    white = sum(1 for x in range(120, 260) for y in range(24, 56) if at(x, y)[0] > 0xE0)
    if white < 50:
        sys.exit(f"the text is not drawn ({white} white pixels): no system font found?")

    data = path.read_bytes()
    print(json.dumps({
        "library": "puikit-resvg",
        "resvg": version,
        "rust": rust,
        "file": path.name,
        "sha256": hashlib.sha256(data).hexdigest(),
        "bytes": len(data),
        "checked_on": f"{platform.system()} {platform.release()} {platform.machine()}",
        "python": platform.python_version(),
    }, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
