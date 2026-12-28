#ifndef MOLLY_MUSIC_JSVM_DYNAMIC_LOADER_H
#define MOLLY_MUSIC_JSVM_DYNAMIC_LOADER_H

#include <dlfcn.h>
#include <mutex>
#include <string>

#include <ark_runtime/jsvm.h>

namespace molly::jsvm {

struct JsvmApiTable {
    decltype(&::OH_JSVM_CallFunction) CallFunction = nullptr;
    decltype(&::OH_JSVM_CloseEnvScope) CloseEnvScope = nullptr;
    decltype(&::OH_JSVM_CloseHandleScope) CloseHandleScope = nullptr;
    decltype(&::OH_JSVM_CloseVMScope) CloseVMScope = nullptr;
    decltype(&::OH_JSVM_CoerceToString) CoerceToString = nullptr;
    decltype(&::OH_JSVM_CompileScriptWithOrigin) CompileScriptWithOrigin = nullptr;
    decltype(&::OH_JSVM_CreateArraybuffer) CreateArraybuffer = nullptr;
    decltype(&::OH_JSVM_CreateDouble) CreateDouble = nullptr;
    decltype(&::OH_JSVM_CreateEnv) CreateEnv = nullptr;
    decltype(&::OH_JSVM_CreateFunction) CreateFunction = nullptr;
    decltype(&::OH_JSVM_CreateStringUtf8) CreateStringUtf8 = nullptr;
    decltype(&::OH_JSVM_CreateVM) CreateVM = nullptr;
    decltype(&::OH_JSVM_DestroyEnv) DestroyEnv = nullptr;
    decltype(&::OH_JSVM_DestroyVM) DestroyVM = nullptr;
    decltype(&::OH_JSVM_GetAndClearLastException) GetAndClearLastException = nullptr;
    decltype(&::OH_JSVM_GetBoolean) GetBoolean = nullptr;
    decltype(&::OH_JSVM_GetCbInfo) GetCbInfo = nullptr;
    decltype(&::OH_JSVM_GetGlobal) GetGlobal = nullptr;
    decltype(&::OH_JSVM_GetLastErrorInfo) GetLastErrorInfo = nullptr;
    decltype(&::OH_JSVM_GetNamedProperty) GetNamedProperty = nullptr;
    decltype(&::OH_JSVM_GetValueStringUtf8) GetValueStringUtf8 = nullptr;
    decltype(&::OH_JSVM_Init) Init = nullptr;
    decltype(&::OH_JSVM_IsExceptionPending) IsExceptionPending = nullptr;
    decltype(&::OH_JSVM_JsonStringify) JsonStringify = nullptr;
    decltype(&::OH_JSVM_OpenEnvScope) OpenEnvScope = nullptr;
    decltype(&::OH_JSVM_OpenHandleScope) OpenHandleScope = nullptr;
    decltype(&::OH_JSVM_OpenVMScope) OpenVMScope = nullptr;
    decltype(&::OH_JSVM_PerformMicrotaskCheckpoint) PerformMicrotaskCheckpoint = nullptr;
    decltype(&::OH_JSVM_PumpMessageLoop) PumpMessageLoop = nullptr;
    decltype(&::OH_JSVM_RunScript) RunScript = nullptr;
    decltype(&::OH_JSVM_SetNamedProperty) SetNamedProperty = nullptr;
    decltype(&::OH_JSVM_ThrowError) ThrowError = nullptr;
    decltype(&::OH_JSVM_Typeof) Typeof = nullptr;

    void* handle = nullptr;
    bool loaded = false;
    std::string loadedFrom;
    std::string loadError;
};

template <typename FnPtr>
inline bool ResolveJsvmSymbol(void* handle, const char* name, FnPtr& out, std::string& missing) {
    void* sym = dlsym(handle, name);
    if (sym == nullptr) {
        if (!missing.empty()) {
            missing += ", ";
        }
        missing += name;
        return false;
    }
    out = reinterpret_cast<FnPtr>(sym);
    return true;
}

inline JsvmApiTable& GetJsvmApi() {
    static JsvmApiTable* api = new JsvmApiTable();
    static std::once_flag loadOnce;
    std::call_once(loadOnce, []() {
        const char* candidates[] = {
            "libjsvm.so",
            "/system/lib64/ndk/libjsvm.so",
            "/system/lib64/libjsvm.so",
            "/system/lib/ndk/libjsvm.so"
        };

        std::string errors;
        void* handle = nullptr;
        const char* chosen = nullptr;

        for (const char* path : candidates) {
            dlerror();
            handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
            if (handle != nullptr) {
                chosen = path;
                break;
            }
            const char* err = dlerror();
            if (!errors.empty()) {
                errors += " | ";
            }
            errors += path;
            errors += ": ";
            errors += (err != nullptr ? err : "dlopen returned null");
        }

        if (handle == nullptr) {
            api->loaded = false;
            api->loadError = "dlopen libjsvm.so failed (" + errors + ")";
            return;
        }

        std::string missing;
        bool ok = true;
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_CallFunction", api->CallFunction, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_CloseEnvScope", api->CloseEnvScope, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_CloseHandleScope", api->CloseHandleScope, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_CloseVMScope", api->CloseVMScope, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_CoerceToString", api->CoerceToString, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_CompileScriptWithOrigin", api->CompileScriptWithOrigin, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_CreateArraybuffer", api->CreateArraybuffer, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_CreateDouble", api->CreateDouble, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_CreateEnv", api->CreateEnv, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_CreateFunction", api->CreateFunction, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_CreateStringUtf8", api->CreateStringUtf8, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_CreateVM", api->CreateVM, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_DestroyEnv", api->DestroyEnv, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_DestroyVM", api->DestroyVM, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_GetAndClearLastException", api->GetAndClearLastException, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_GetBoolean", api->GetBoolean, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_GetCbInfo", api->GetCbInfo, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_GetGlobal", api->GetGlobal, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_GetLastErrorInfo", api->GetLastErrorInfo, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_GetNamedProperty", api->GetNamedProperty, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_GetValueStringUtf8", api->GetValueStringUtf8, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_Init", api->Init, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_IsExceptionPending", api->IsExceptionPending, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_JsonStringify", api->JsonStringify, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_OpenEnvScope", api->OpenEnvScope, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_OpenHandleScope", api->OpenHandleScope, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_OpenVMScope", api->OpenVMScope, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_PerformMicrotaskCheckpoint", api->PerformMicrotaskCheckpoint, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_PumpMessageLoop", api->PumpMessageLoop, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_RunScript", api->RunScript, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_SetNamedProperty", api->SetNamedProperty, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_ThrowError", api->ThrowError, missing);
        ok &= ResolveJsvmSymbol(handle, "OH_JSVM_Typeof", api->Typeof, missing);

        if (!ok) {
            dlclose(handle);
            api->loaded = false;
            api->loadError = std::string("libjsvm.so loaded from ") + chosen + " but missing symbols: " + missing;
            return;
        }

        api->handle = handle;
        api->loadedFrom = chosen != nullptr ? chosen : "libjsvm.so";
        api->loaded = true;
    });
    return *api;
}

} // namespace molly::jsvm

#endif // MOLLY_MUSIC_JSVM_DYNAMIC_LOADER_H
