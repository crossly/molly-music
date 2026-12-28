#include <cmath>
#include <cstdint>
#include <string>

#include <hilog/log.h>
#include <napi/native_api.h>

#include "jsvm_plugin_engine.h"

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x3201
#define LOG_TAG "MollyJSVM"

namespace {

using molly::jsvm::JsvmPluginEngine;

bool ReadStringArg(napi_env env, napi_value value, std::string& out) {
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, value, &type) != napi_ok || type != napi_string) {
        return false;
    }

    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) {
        return false;
    }
    if (length == 0) {
        out.clear();
        return true;
    }

    out.assign(length, '\0');
    size_t copied = 0;
    if (napi_get_value_string_utf8(env, value, out.data(), length + 1, &copied) != napi_ok) {
        out.clear();
        return false;
    }
    out.resize(copied);
    return true;
}

napi_value MakeNapiBool(napi_env env, bool value) {
    napi_value result = nullptr;
    napi_get_boolean(env, value, &result);
    return result;
}

napi_value MakeNapiString(napi_env env, const std::string& value) {
    napi_value result = nullptr;
    napi_create_string_utf8(env, value.c_str(), value.size(), &result);
    return result;
}

napi_value NapiCreateVM(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        return MakeNapiBool(env, false);
    }

    std::string vmId;
    if (!ReadStringArg(env, argv[0], vmId)) {
        OH_LOG_WARN(LOG_APP, "createVM: invalid vmId argument");
        return MakeNapiBool(env, false);
    }

    int32_t memoryLimitMB = 0;
    if (argc >= 2 && argv[1] != nullptr) {
        napi_valuetype limitType = napi_undefined;
        if (napi_typeof(env, argv[1], &limitType) == napi_ok) {
            if (limitType == napi_number) {
                double limitVal = 0.0;
                if (napi_get_value_double(env, argv[1], &limitVal) == napi_ok &&
                    std::isfinite(limitVal) &&
                    limitVal > 0.0) {
                    constexpr double kMaxMemoryLimitMB = 1024.0;
                    const double clamped = limitVal > kMaxMemoryLimitMB ? kMaxMemoryLimitMB : limitVal;
                    memoryLimitMB = static_cast<int32_t>(clamped);
                }
            } else if (limitType != napi_undefined && limitType != napi_null) {
                OH_LOG_WARN(LOG_APP, "createVM: invalid memoryLimitMB argument");
                return MakeNapiBool(env, false);
            }
        }
    }

    const bool ok = JsvmPluginEngine::Instance().CreateVM(vmId, memoryLimitMB);
    return MakeNapiBool(env, ok);
}

napi_value NapiRegisterHostBridge(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
        return MakeNapiBool(env, false);
    }

    std::string vmId;
    if (!ReadStringArg(env, argv[0], vmId)) {
        OH_LOG_WARN(LOG_APP, "registerHostBridge: invalid vmId argument");
        return MakeNapiBool(env, false);
    }

    napi_valuetype fnType = napi_undefined;
    if (napi_typeof(env, argv[1], &fnType) != napi_ok || fnType != napi_function) {
        OH_LOG_WARN(LOG_APP, "registerHostBridge: syncHandler must be a function");
        return MakeNapiBool(env, false);
    }

    const bool ok = JsvmPluginEngine::Instance().RegisterHostBridge(vmId, env, argv[1]);
    return MakeNapiBool(env, ok);
}

napi_value NapiEvalScript(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value argv[3] = {nullptr, nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
        return MakeNapiString(env, JsvmPluginEngine::MakeErrorJson("Invalid arguments to evalScript"));
    }

    std::string vmId;
    std::string code;
    if (!ReadStringArg(env, argv[0], vmId) || !ReadStringArg(env, argv[1], code)) {
        return MakeNapiString(env, JsvmPluginEngine::MakeErrorJson("evalScript expects (vmId: string, code: string, filename: string)"));
    }

    std::string filename = "<anonymous>";
    if (argc >= 3 && argv[2] != nullptr) {
        napi_valuetype fnArgType = napi_undefined;
        if (napi_typeof(env, argv[2], &fnArgType) == napi_ok && fnArgType == napi_string) {
            std::string parsedFilename;
            if (ReadStringArg(env, argv[2], parsedFilename) && !parsedFilename.empty()) {
                filename = parsedFilename;
            }
        }
    }

    const std::string resultJson = JsvmPluginEngine::Instance().EvalScript(vmId, code, filename);
    return MakeNapiString(env, resultJson);
}

napi_value NapiResolveAsync(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value argv[4] = {nullptr, nullptr, nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 4) {
        return MakeNapiBool(env, false);
    }

    std::string vmId;
    if (!ReadStringArg(env, argv[0], vmId)) {
        OH_LOG_WARN(LOG_APP, "resolveAsync: invalid vmId argument");
        return MakeNapiBool(env, false);
    }

    double callbackId = 0.0;
    if (napi_get_value_double(env, argv[1], &callbackId) != napi_ok) {
        OH_LOG_WARN(LOG_APP, "resolveAsync: invalid callbackId argument");
        return MakeNapiBool(env, false);
    }

    bool isError = false;
    if (napi_get_value_bool(env, argv[2], &isError) != napi_ok) {
        OH_LOG_WARN(LOG_APP, "resolveAsync: invalid isError argument");
        return MakeNapiBool(env, false);
    }

    std::string payloadJson;
    if (!ReadStringArg(env, argv[3], payloadJson)) {
        OH_LOG_WARN(LOG_APP, "resolveAsync: invalid payloadJson argument");
        return MakeNapiBool(env, false);
    }

    const bool ok = JsvmPluginEngine::Instance().ResolveAsync(vmId, callbackId, isError, payloadJson);
    return MakeNapiBool(env, ok);
}

napi_value NapiResolveAsyncBinary(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value argv[4] = {nullptr, nullptr, nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 4) {
        return MakeNapiBool(env, false);
    }

    std::string vmId;
    if (!ReadStringArg(env, argv[0], vmId)) {
        OH_LOG_WARN(LOG_APP, "resolveAsyncBinary: invalid vmId argument");
        return MakeNapiBool(env, false);
    }

    double callbackId = 0.0;
    if (napi_get_value_double(env, argv[1], &callbackId) != napi_ok) {
        OH_LOG_WARN(LOG_APP, "resolveAsyncBinary: invalid callbackId argument");
        return MakeNapiBool(env, false);
    }

    std::string payloadJson;
    if (!ReadStringArg(env, argv[2], payloadJson)) {
        OH_LOG_WARN(LOG_APP, "resolveAsyncBinary: invalid payloadJson argument");
        return MakeNapiBool(env, false);
    }

    bool isArrayBuffer = false;
    if (napi_is_arraybuffer(env, argv[3], &isArrayBuffer) != napi_ok || !isArrayBuffer) {
        OH_LOG_WARN(LOG_APP, "resolveAsyncBinary: bodyBuffer must be an ArrayBuffer");
        return MakeNapiBool(env, false);
    }

    void* data = nullptr;
    size_t byteLen = 0;
    if (napi_get_arraybuffer_info(env, argv[3], &data, &byteLen) != napi_ok) {
        OH_LOG_WARN(LOG_APP, "resolveAsyncBinary: failed to read ArrayBuffer info");
        return MakeNapiBool(env, false);
    }
    if (byteLen > 0 && data == nullptr) {
        OH_LOG_WARN(LOG_APP, "resolveAsyncBinary: null buffer data for non-empty ArrayBuffer");
        return MakeNapiBool(env, false);
    }

    const bool ok = JsvmPluginEngine::Instance().ResolveAsyncWithBuffer(
        vmId,
        callbackId,
        false,
        payloadJson,
        byteLen > 0 ? static_cast<const uint8_t*>(data) : nullptr,
        byteLen
    );
    return MakeNapiBool(env, ok);
}

napi_value NapiDrainMicrotasks(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        return MakeNapiBool(env, false);
    }

    std::string vmId;
    if (!ReadStringArg(env, argv[0], vmId)) {
        OH_LOG_WARN(LOG_APP, "drainMicrotasks: invalid vmId argument");
        return MakeNapiBool(env, false);
    }

    const bool ok = JsvmPluginEngine::Instance().DrainMicrotasks(vmId);
    return MakeNapiBool(env, ok);
}

napi_value NapiDestroyVM(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        return MakeNapiBool(env, false);
    }

    std::string vmId;
    if (!ReadStringArg(env, argv[0], vmId)) {
        OH_LOG_WARN(LOG_APP, "destroyVM: invalid vmId argument");
        return MakeNapiBool(env, false);
    }

    const bool ok = JsvmPluginEngine::Instance().DestroyVM(vmId);
    return MakeNapiBool(env, ok);
}

napi_value NapiGetLastError(napi_env env, napi_callback_info info) {
    (void)info;
    return MakeNapiString(env, JsvmPluginEngine::Instance().GetLastError());
}

} // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    if (env == nullptr || exports == nullptr) {
        return exports;
    }
    napi_property_descriptor desc[] = {
        {"createVM", nullptr, NapiCreateVM, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"registerHostBridge", nullptr, NapiRegisterHostBridge, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"evalScript", nullptr, NapiEvalScript, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"resolveAsync", nullptr, NapiResolveAsync, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"resolveAsyncBinary", nullptr, NapiResolveAsyncBinary, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"drainMicrotasks", nullptr, NapiDrainMicrotasks, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"destroyVM", nullptr, NapiDestroyVM, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getLastError", nullptr, NapiGetLastError, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}
EXTERN_C_END

static napi_module g_mollyJsvmModule = {
    1,
    0,
    nullptr,
    Init,
    "molly_jsvm",
    nullptr,
    {0},
};

extern "C" __attribute__((constructor)) void RegisterMollyJsvmModule(void) {
    napi_module_register(&g_mollyJsvmModule);
}
