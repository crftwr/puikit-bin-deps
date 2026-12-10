// puikit-shaderc: see puikit_shaderc.h. Each function follows the
// command-line tool it replaces (glslang's StandAlone.cpp, SPIRV-Cross's
// main.cpp) for the options PuiKit passed, so the library writes what the
// tools wrote.

#include "puikit_shaderc.h"

#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "SPIRV/GlslangToSpv.h"
#include "glslang/Public/ResourceLimits.h"
#include "glslang/Public/ShaderLang.h"
#include "glslang/build_info.h"

#include "spirv_glsl.hpp"
#include "spirv_hlsl.hpp"
#include "spirv_msl.hpp"
#include "spirv_reflect.hpp"

#ifndef PKS_SPIRV_CROSS_VERSION
#define PKS_SPIRV_CROSS_VERSION "unknown"
#endif

namespace {

char* dup(const std::string& s) {
    char* p = static_cast<char*>(std::malloc(s.size() + 1));
    if (p != nullptr)
        std::memcpy(p, s.c_str(), s.size() + 1);
    return p;
}

void set(char** where, const std::string& s) {
    if (where != nullptr)
        *where = s.empty() ? nullptr : dup(s);
}

std::once_flag glslang_ready;

}  // namespace

extern "C" {

PKS_API int pks_abi(void) { return PKS_ABI; }

PKS_API const char* pks_version(void) {
    static const std::string v =
        "glslang " + std::to_string(GLSLANG_VERSION_MAJOR) + "." +
        std::to_string(GLSLANG_VERSION_MINOR) + "." + std::to_string(GLSLANG_VERSION_PATCH) +
        GLSLANG_VERSION_FLAVOR + "; spirv-cross " + PKS_SPIRV_CROSS_VERSION;
    return v.c_str();
}

PKS_API void pks_free(void* p) { std::free(p); }

PKS_API int pks_to_spirv(const char* source, int stage, const char* preamble,
                         uint32_t** words, size_t* count, char** log) {
    if (words) *words = nullptr;
    if (count) *count = 0;
    if (log) *log = nullptr;
    EShLanguage lang;
    switch (stage) {
        case PKS_STAGE_VERTEX: lang = EShLangVertex; break;
        case PKS_STAGE_FRAGMENT: lang = EShLangFragment; break;
        case PKS_STAGE_COMPUTE: lang = EShLangCompute; break;
        default: set(log, "unknown stage"); return 1;
    }
    std::call_once(glslang_ready, [] { glslang::InitializeProcess(); });
    try {
        // -V: SPIR-V for Vulkan; --target-env vulkan1.0: client Vulkan 1.0,
        // SPIR-V 1.0; input semantics 100 (StandAlone's ClientInputSemanticsVersion).
        const EShMessages messages = static_cast<EShMessages>(EShMsgSpvRules | EShMsgVulkanRules);
        glslang::TShader shader(lang);
        const char* strings[] = {source};
        shader.setStrings(strings, 1);
        shader.setPreamble(preamble != nullptr ? preamble : "");
        shader.setEnvInput(glslang::EShSourceGlsl, lang, glslang::EShClientVulkan, 100);
        shader.setEnvClient(glslang::EShClientVulkan, glslang::EShTargetVulkan_1_0);
        shader.setEnvTarget(glslang::EShTargetSpv, glslang::EShTargetSpv_1_0);
        if (!shader.parse(GetDefaultResources(), 100, false, messages)) {
            set(log, std::string(shader.getInfoLog()) + shader.getInfoDebugLog());
            return 1;
        }
        glslang::TProgram program;
        program.addShader(&shader);
        if (!program.link(messages)) {
            set(log, std::string(program.getInfoLog()) + program.getInfoDebugLog());
            return 1;
        }
        std::vector<unsigned int> spirv;
        spv::SpvBuildLogger logger;
        glslang::SpvOptions options;
        options.compilerSignature = "glslang";
        glslang::GlslangToSpv(*program.getIntermediate(lang), spirv, &logger, &options);
        std::string warnings = std::string(shader.getInfoLog()) + logger.getAllMessages();
        set(log, warnings);
        uint32_t* out = static_cast<uint32_t*>(std::malloc(spirv.size() * sizeof(uint32_t)));
        if (out == nullptr) {
            set(log, "out of memory");
            return 1;
        }
        std::memcpy(out, spirv.data(), spirv.size() * sizeof(uint32_t));
        if (words) *words = out; else std::free(out);
        if (count) *count = spirv.size();
        return 0;
    } catch (const std::exception& e) {
        set(log, e.what());
        return 1;
    }
}

PKS_API int pks_cross(const uint32_t* words, size_t count, int target, int flags,
                      char** out, char** log) {
    using namespace spirv_cross;
    if (out) *out = nullptr;
    if (log) *log = nullptr;
    try {
        std::vector<uint32_t> spirv(words, words + count);
        if (target == PKS_TARGET_REFLECT) {
            // --reflect: its own compiler, as main.cpp special-cases it.
            CompilerReflection reflection(std::move(spirv));
            reflection.set_format("json");
            set(out, reflection.compile());
            return 0;
        }
        std::unique_ptr<CompilerGLSL> compiler;
        bool combined_image_samplers = false;
        bool build_dummy_sampler = false;
        if (target == PKS_TARGET_MSL) {
            auto* msl = new CompilerMSL(std::move(spirv));
            compiler.reset(msl);
            auto msl_opts = msl->get_msl_options();
            msl_opts.msl_version = CompilerMSL::Options::make_msl_version(2, 1);  // 20100
            msl_opts.enable_decoration_binding = true;
            msl->set_msl_options(msl_opts);
        } else if (target == PKS_TARGET_HLSL) {
            compiler.reset(new CompilerHLSL(std::move(spirv)));
        } else if (target == PKS_TARGET_ESSL) {
            // Not --vulkan-semantics: combined samplers, and a dummy sampler.
            combined_image_samplers = true;
            build_dummy_sampler = true;
            compiler.reset(new CompilerGLSL(std::move(spirv)));
        } else {
            set(log, "unknown target");
            return 1;
        }

        CompilerGLSL::Options opts = compiler->get_common_options();
        if (target == PKS_TARGET_ESSL) {
            opts.version = 300;
            opts.es = true;
        }
        opts.vulkan_semantics = false;
        opts.vertex.fixup_clipspace = (flags & PKS_FIXUP_CLIPSPACE) != 0;
        opts.vertex.flip_vert_y = (flags & PKS_FLIP_VERT_Y) != 0;
        compiler->set_common_options(opts);

        if (target == PKS_TARGET_HLSL) {
            auto* hlsl = static_cast<CompilerHLSL*>(compiler.get());
            auto hlsl_opts = hlsl->get_hlsl_options();
            hlsl_opts.shader_model = 50;
            if (flags & PKS_HLSL_COMPAT) {
                hlsl_opts.point_size_compat = true;
                hlsl_opts.point_coord_compat = true;
            }
            hlsl->set_hlsl_options(hlsl_opts);
        }

        if (build_dummy_sampler) {
            uint32_t sampler = compiler->build_dummy_sampler_for_combined_images();
            if (sampler != 0) {
                compiler->set_decoration(sampler, spv::DecorationDescriptorSet, 0);
                compiler->set_decoration(sampler, spv::DecorationBinding, 0);
            }
        }
        if (flags & PKS_REMOVE_UNUSED) {
            auto active = compiler->get_active_interface_variables();
            compiler->set_enabled_interface_variables(std::move(active));
        }
        if (combined_image_samplers) {
            compiler->build_combined_image_samplers();
            for (auto& remap : compiler->get_combined_image_samplers())
                compiler->set_name(remap.combined_id,
                                   join("SPIRV_Cross_Combined", compiler->get_name(remap.image_id),
                                        compiler->get_name(remap.sampler_id)));
        }
        if (target == PKS_TARGET_HLSL)
            static_cast<CompilerHLSL*>(compiler.get())->remap_num_workgroups_builtin();
        set(out, compiler->compile());
        return 0;
    } catch (const std::exception& e) {
        set(log, e.what());
        return 1;
    }
}

}  // extern "C"
