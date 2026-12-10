/* puikit-shaderc: glslang and SPIRV-Cross behind one small C API, for
 * PuiKit's shaderc (ctypes). It does what PuiKit ran the command-line tools
 * for, with the same settings:
 *
 *   glslang -V --target-env vulkan1.0 -S <stage> -D...        pks_to_spirv
 *   spirv-cross --msl --msl-version 20100 --msl-decoration-binding
 *   spirv-cross --hlsl --shader-model 50 [--hlsl-enable-compat]
 *   spirv-cross --es --version 300 [--fixup-clipspace --flip-vert-y]
 *   spirv-cross ... --remove-unused-variables                   pks_cross
 *   spirv-cross --reflect                                        pks_cross
 *
 * The ABI number changes whenever a signature or a meaning does; PuiKit
 * refuses a library whose ABI it does not know. */
#ifndef PUIKIT_SHADERC_H
#define PUIKIT_SHADERC_H

#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32)
#define PKS_API __declspec(dllexport)
#else
#define PKS_API __attribute__((visibility("default")))
#endif

#define PKS_ABI 1

/* pks_to_spirv stages */
#define PKS_STAGE_VERTEX 0
#define PKS_STAGE_FRAGMENT 1
#define PKS_STAGE_COMPUTE 2

/* pks_cross targets */
#define PKS_TARGET_MSL 0
#define PKS_TARGET_HLSL 1
#define PKS_TARGET_ESSL 2
#define PKS_TARGET_REFLECT 3

/* pks_cross flags */
#define PKS_REMOVE_UNUSED 1   /* --remove-unused-variables */
#define PKS_FIXUP_CLIPSPACE 2 /* --fixup-clipspace */
#define PKS_FLIP_VERT_Y 4     /* --flip-vert-y */
#define PKS_HLSL_COMPAT 8     /* --hlsl-enable-compat */

#ifdef __cplusplus
extern "C" {
#endif

/* PKS_ABI of this library. */
PKS_API int pks_abi(void);

/* "glslang X.Y.Z; spirv-cross <tag>": part of PuiKit's cache keys. Static. */
PKS_API const char* pks_version(void);

/* GLSL 450 (Vulkan semantics) to SPIR-V. preamble: "#define ..." lines, or
 * NULL. On success returns 0 and sets *words (pks_free) and *count (words);
 * otherwise returns nonzero and sets *log (pks_free) to glslang's messages.
 * *log may also be set on success (warnings). */
PKS_API int pks_to_spirv(const char* source, int stage, const char* preamble,
                         uint32_t** words, size_t* count, char** log);

/* SPIR-V to a target's source, or to SPIRV-Cross's reflection JSON. On
 * success returns 0 and sets *out (pks_free); otherwise nonzero and *log. */
PKS_API int pks_cross(const uint32_t* words, size_t count, int target, int flags,
                      char** out, char** log);

/* Frees what pks_to_spirv and pks_cross handed out. */
PKS_API void pks_free(void* p);

#ifdef __cplusplus
}
#endif

#endif
