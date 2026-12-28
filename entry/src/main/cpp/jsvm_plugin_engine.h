#ifndef MOLLY_MUSIC_JSVM_PLUGIN_ENGINE_H
#define MOLLY_MUSIC_JSVM_PLUGIN_ENGINE_H

#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <unordered_set>

#include <ark_runtime/jsvm.h>
#include <napi/native_api.h>

namespace molly::jsvm {

struct PluginVMInstance {
    std::string vmId;
    JSVM_VM vm = nullptr;
    JSVM_Env env = nullptr;

    napi_env hostNapiEnv = nullptr;
    napi_ref syncHandlerRef = nullptr;
    std::thread::id ownerThreadId{};

    // Must remain alive for the entire lifetime of the VM so JSVM can invoke it.
    JSVM_CallbackStruct hostSyncCallback{};

    int activeDepth = 0;
    bool pendingDestroy = false;
};

class JsvmPluginEngine {
public:
    static JsvmPluginEngine& Instance();

    JsvmPluginEngine(const JsvmPluginEngine&) = delete;
    JsvmPluginEngine& operator=(const JsvmPluginEngine&) = delete;

    bool CreateVM(const std::string& vmId, int32_t memoryLimitMB);
    bool RegisterHostBridge(const std::string& vmId, napi_env hostEnv, napi_value syncHandler);
    std::string EvalScript(const std::string& vmId, const std::string& code, const std::string& filename);
    bool ResolveAsync(const std::string& vmId, double callbackId, bool isError, const std::string& payloadJson);
    bool ResolveAsyncWithBuffer(
        const std::string& vmId,
        double callbackId,
        bool isError,
        const std::string& payloadJson,
        const uint8_t* bufferData,
        size_t bufferLen
    );
    bool DrainMicrotasks(const std::string& vmId);
    bool DestroyVM(const std::string& vmId);
    std::string GetLastError();

    static std::string EscapeJsonString(const std::string& input);
    static std::string MakeOkJson(const std::string& value);
    static std::string MakeErrorJson(const std::string& error);

private:
    JsvmPluginEngine() = default;
    ~JsvmPluginEngine();

    bool EnsureInitialized();
    bool EnsureHostEnvCleanupHookLocked(napi_env hostEnv);
    void HandleHostEnvCleanup(napi_env hostEnv);
    void DestroyInstanceResources(PluginVMInstance* instance);
    void ReleaseHostBridgeLocked(PluginVMInstance* instance);
    void FinalizeIfPendingDestroyLocked(const std::string& vmId);

    static void OnHostEnvCleanup(void* arg);
    static bool CheckOwnerThread(const PluginVMInstance* instance, const char* op);
    static JSVM_Value JSVM_CDECL HostSyncTrampoline(JSVM_Env env, JSVM_CallbackInfo info);
    static std::string JsvmValueToUtf8(JSVM_Env env, JSVM_Value value);
    static std::string FormatJsvmValueForEval(JSVM_Env env, JSVM_Value value);
    static std::string ExtractJsvmException(JSVM_Env env, JSVM_Status fallbackStatus);
    static std::string NapiValueToUtf8(napi_env env, napi_value value);
    static std::string ExtractNapiException(napi_env env);

    std::once_flag initOnceFlag_;
    bool initialized_ = false;
    std::string lastError_;
    std::recursive_mutex mutex_;
    std::unordered_map<std::string, std::unique_ptr<PluginVMInstance>> vms_;
    std::unordered_set<napi_env> hookedHostEnvs_;
};

} // namespace molly::jsvm

#endif // MOLLY_MUSIC_JSVM_PLUGIN_ENGINE_H
