"""The self-check every build runs before packaging: load the library with
ctypes, compile a vertex and a fragment stage to SPIR-V, write each target and
the reflection, and refuse on any failure or unexpected answer. Prints the
asset's manifest (JSON) on success.

    python3 check/check.py <library>
"""
import ctypes
import hashlib
import json
import platform
import sys
from pathlib import Path

ABI = 1

VERTEX = """#version 450
layout(std140, set = 0, binding = 0) uniform Frame { mat4 m; float t; };
layout(location = 0) out vec2 uv;
void main() {
    vec2 p = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);
    uv = p * SCALE;
    gl_Position = m * vec4(p * 2.0 - 1.0, 0.0, 1.0);
}
"""
FRAGMENT = """#version 450
layout(set = 0, binding = 1) uniform sampler2D tex;
layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 color;
void main() { color = texture(tex, uv); }
"""


def main() -> int:
    path = Path(sys.argv[1])
    lib = ctypes.CDLL(str(path))
    lib.pks_abi.restype = ctypes.c_int
    lib.pks_version.restype = ctypes.c_char_p
    lib.pks_to_spirv.argtypes = [ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p,
                                 ctypes.POINTER(ctypes.POINTER(ctypes.c_uint32)),
                                 ctypes.POINTER(ctypes.c_size_t),
                                 ctypes.POINTER(ctypes.c_void_p)]
    lib.pks_cross.argtypes = [ctypes.POINTER(ctypes.c_uint32), ctypes.c_size_t, ctypes.c_int,
                              ctypes.c_int, ctypes.POINTER(ctypes.c_void_p),
                              ctypes.POINTER(ctypes.c_void_p)]
    lib.pks_free.argtypes = [ctypes.c_void_p]
    if lib.pks_abi() != ABI:
        sys.exit(f"ABI {lib.pks_abi()}, expected {ABI}")

    def text(p):
        if not p.value:
            return ""
        s = ctypes.string_at(p.value).decode()
        lib.pks_free(p.value)
        return s

    def spirv(src, stage, preamble=None):
        words, count, log = ctypes.POINTER(ctypes.c_uint32)(), ctypes.c_size_t(), ctypes.c_void_p()
        rc = lib.pks_to_spirv(src.encode(), stage, preamble, ctypes.byref(words),
                              ctypes.byref(count), ctypes.byref(log))
        msg = text(log)
        if rc != 0:
            sys.exit(f"to_spirv failed: {msg}")
        data = (ctypes.c_uint32 * count.value).from_address(ctypes.addressof(words.contents))
        out = (ctypes.c_uint32 * count.value)(*data)
        lib.pks_free(ctypes.cast(words, ctypes.c_void_p))
        if out[0] != 0x07230203:
            sys.exit("not SPIR-V")
        return out

    def cross(words, target, flags=0):
        out, log = ctypes.c_void_p(), ctypes.c_void_p()
        rc = lib.pks_cross(words, len(words), target, flags, ctypes.byref(out), ctypes.byref(log))
        msg = text(log)
        if rc != 0:
            sys.exit(f"cross {target} failed: {msg}")
        return text(out)

    v = spirv(VERTEX, 0, b"#define SCALE 0.5\n")
    f = spirv(FRAGMENT, 1)
    want = {0: "main0", 1: "SPIRV_Cross_Output", 2: "#version 300 es"}
    for target, needle in want.items():
        for words, flags in ((v, 1 | (6 if target == 2 else 0) | (8 if target == 1 else 0)), (f, 1)):
            src = cross(words, target, flags)
            if needle not in src:
                sys.exit(f"target {target}: {needle!r} not in the output")
    reflection = json.loads(cross(v, 3))
    ubo = reflection["ubos"][0]
    if (ubo["binding"], ubo["block_size"]) != (0, 68):
        sys.exit(f"reflection: {ubo}")
    if "SCALE" in cross(v, 2):
        sys.exit("the preamble's define did not apply")
    words, count, log = ctypes.POINTER(ctypes.c_uint32)(), ctypes.c_size_t(), ctypes.c_void_p()
    if lib.pks_to_spirv(b"#version 450\nvoid main() { nope; }\n", 1, None, ctypes.byref(words),
                        ctypes.byref(count), ctypes.byref(log)) == 0 or "nope" not in text(log):
        sys.exit("an error is not reported")
    print(json.dumps({
        "library": path.name,
        "abi": ABI,
        "version": lib.pks_version().decode(),
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
        "checked_on": f"{platform.system()} {platform.machine()} Python {platform.python_version()}",
    }, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
