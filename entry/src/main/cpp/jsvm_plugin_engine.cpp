#include "jsvm_plugin_engine.h"
#include "jsvm_dynamic_loader.h"

#include <cstdio>
#include <cstring>
#include <utility>
#include <vector>

#include <hilog/log.h>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x3201
#define LOG_TAG "MollyJSVM"

#define OH_JSVM_CallFunction (::molly::jsvm::GetJsvmApi().CallFunction)
#define OH_JSVM_CloseEnvScope (::molly::jsvm::GetJsvmApi().CloseEnvScope)
#define OH_JSVM_CloseHandleScope (::molly::jsvm::GetJsvmApi().CloseHandleScope)
#define OH_JSVM_CloseVMScope (::molly::jsvm::GetJsvmApi().CloseVMScope)
#define OH_JSVM_CoerceToString (::molly::jsvm::GetJsvmApi().CoerceToString)
#define OH_JSVM_CompileScriptWithOrigin (::molly::jsvm::GetJsvmApi().CompileScriptWithOrigin)
#define OH_JSVM_CreateArraybuffer (::molly::jsvm::GetJsvmApi().CreateArraybuffer)
#define OH_JSVM_CreateDouble (::molly::jsvm::GetJsvmApi().CreateDouble)
#define OH_JSVM_CreateEnv (::molly::jsvm::GetJsvmApi().CreateEnv)
#define OH_JSVM_CreateFunction (::molly::jsvm::GetJsvmApi().CreateFunction)
#define OH_JSVM_CreateStringUtf8 (::molly::jsvm::GetJsvmApi().CreateStringUtf8)
#define OH_JSVM_CreateVM (::molly::jsvm::GetJsvmApi().CreateVM)
#define OH_JSVM_DestroyEnv (::molly::jsvm::GetJsvmApi().DestroyEnv)
#define OH_JSVM_DestroyVM (::molly::jsvm::GetJsvmApi().DestroyVM)
#define OH_JSVM_GetAndClearLastException (::molly::jsvm::GetJsvmApi().GetAndClearLastException)
#define OH_JSVM_GetBoolean (::molly::jsvm::GetJsvmApi().GetBoolean)
#define OH_JSVM_GetCbInfo (::molly::jsvm::GetJsvmApi().GetCbInfo)
#define OH_JSVM_GetGlobal (::molly::jsvm::GetJsvmApi().GetGlobal)
#define OH_JSVM_GetLastErrorInfo (::molly::jsvm::GetJsvmApi().GetLastErrorInfo)
#define OH_JSVM_GetNamedProperty (::molly::jsvm::GetJsvmApi().GetNamedProperty)
#define OH_JSVM_GetValueStringUtf8 (::molly::jsvm::GetJsvmApi().GetValueStringUtf8)
#define OH_JSVM_Init (::molly::jsvm::GetJsvmApi().Init)
#define OH_JSVM_IsExceptionPending (::molly::jsvm::GetJsvmApi().IsExceptionPending)
#define OH_JSVM_JsonStringify (::molly::jsvm::GetJsvmApi().JsonStringify)
#define OH_JSVM_OpenEnvScope (::molly::jsvm::GetJsvmApi().OpenEnvScope)
#define OH_JSVM_OpenHandleScope (::molly::jsvm::GetJsvmApi().OpenHandleScope)
#define OH_JSVM_OpenVMScope (::molly::jsvm::GetJsvmApi().OpenVMScope)
#define OH_JSVM_PerformMicrotaskCheckpoint (::molly::jsvm::GetJsvmApi().PerformMicrotaskCheckpoint)
#define OH_JSVM_PumpMessageLoop (::molly::jsvm::GetJsvmApi().PumpMessageLoop)
#define OH_JSVM_RunScript (::molly::jsvm::GetJsvmApi().RunScript)
#define OH_JSVM_SetNamedProperty (::molly::jsvm::GetJsvmApi().SetNamedProperty)
#define OH_JSVM_ThrowError (::molly::jsvm::GetJsvmApi().ThrowError)
#define OH_JSVM_Typeof (::molly::jsvm::GetJsvmApi().Typeof)

namespace molly::jsvm {

namespace {

constexpr int32_t kDefaultMemoryLimitMB = 128;
constexpr int32_t kMaxMemoryLimitMB = 1024;
constexpr int kMaxPumpIterations = 256;

class ScopedJsvmContext {
public:
    ScopedJsvmContext(JSVM_VM vm, JSVM_Env env) : vm_(vm), env_(env) {
        if (vm_ == nullptr || env_ == nullptr) {
            return;
        }
        if (OH_JSVM_OpenVMScope(vm_, &vmScope_) != JSVM_OK) {
            return;
        }
        vmScopeOpen_ = true;

        if (OH_JSVM_OpenEnvScope(env_, &envScope_) != JSVM_OK) {
            return;
        }
        envScopeOpen_ = true;

        if (OH_JSVM_OpenHandleScope(env_, &handleScope_) != JSVM_OK) {
            return;
        }
        handleScopeOpen_ = true;
    }

    ~ScopedJsvmContext() {
        if (handleScopeOpen_) {
            OH_JSVM_CloseHandleScope(env_, handleScope_);
        }
        if (envScopeOpen_) {
            OH_JSVM_CloseEnvScope(env_, envScope_);
        }
        if (vmScopeOpen_) {
            OH_JSVM_CloseVMScope(vm_, vmScope_);
        }
    }

    ScopedJsvmContext(const ScopedJsvmContext&) = delete;
    ScopedJsvmContext& operator=(const ScopedJsvmContext&) = delete;

    bool IsValid() const {
        return vmScopeOpen_ && envScopeOpen_ && handleScopeOpen_;
    }

private:
    JSVM_VM vm_ = nullptr;
    JSVM_Env env_ = nullptr;
    JSVM_VMScope vmScope_ = nullptr;
    JSVM_EnvScope envScope_ = nullptr;
    JSVM_HandleScope handleScope_ = nullptr;
    bool vmScopeOpen_ = false;
    bool envScopeOpen_ = false;
    bool handleScopeOpen_ = false;
};

class ScopedActiveGuard {
public:
    explicit ScopedActiveGuard(PluginVMInstance* instance) : instance_(instance) {
        if (instance_ != nullptr) {
            ++instance_->activeDepth;
        }
    }

    ~ScopedActiveGuard() {
        if (instance_ != nullptr && instance_->activeDepth > 0) {
            --instance_->activeDepth;
        }
    }

    ScopedActiveGuard(const ScopedActiveGuard&) = delete;
    ScopedActiveGuard& operator=(const ScopedActiveGuard&) = delete;

private:
    PluginVMInstance* instance_ = nullptr;
};

struct HostEnvCleanupContext {
    JsvmPluginEngine* engine = nullptr;
    napi_env env = nullptr;
};

} // namespace

JsvmPluginEngine& JsvmPluginEngine::Instance() {
    // Heap-allocated process-lifetime singleton: intentionally never destroyed
    // during __cxa_finalize so process exit never touches torn-down napi_env or V8 state.
    static JsvmPluginEngine* engine = new JsvmPluginEngine();
    return *engine;
}

JsvmPluginEngine::~JsvmPluginEngine() = default;

bool JsvmPluginEngine::CheckOwnerThread(const PluginVMInstance* instance, const char* op) {
    if (instance == nullptr) {
        return false;
    }
    if (std::this_thread::get_id() != instance->ownerThreadId) {
        OH_LOG_ERROR(LOG_APP, "%{public}s rejected: cross-thread access on vm=%{public}s",
                     op, instance->vmId.c_str());
        return false;
    }
    return true;
}

bool JsvmPluginEngine::EnsureHostEnvCleanupHookLocked(napi_env hostEnv) {
    if (hostEnv == nullptr) {
        return false;
    }
    if (hookedHostEnvs_.find(hostEnv) != hookedHostEnvs_.end()) {
        return true;
    }
    auto* ctx = new HostEnvCleanupContext{this, hostEnv};
    const napi_status status = napi_add_env_cleanup_hook(hostEnv, &JsvmPluginEngine::OnHostEnvCleanup, ctx);
    if (status != napi_ok) {
        delete ctx;
        OH_LOG_WARN(LOG_APP, "napi_add_env_cleanup_hook failed status=%{public}d", static_cast<int>(status));
        return false;
    }
    hookedHostEnvs_.insert(hostEnv);
    return true;
}

void JsvmPluginEngine::OnHostEnvCleanup(void* arg) {
    std::unique_ptr<HostEnvCleanupContext> ctx(static_cast<HostEnvCleanupContext*>(arg));
    if (!ctx || ctx->engine == nullptr || ctx->env == nullptr) {
        return;
    }
    ctx->engine->HandleHostEnvCleanup(ctx->env);
}

void JsvmPluginEngine::HandleHostEnvCleanup(napi_env hostEnv) {
    std::lock_guard<std::recursive_mutex> lock(mutex_);
    hookedHostEnvs_.erase(hostEnv);

    std::vector<std::unique_ptr<PluginVMInstance>> toDestroy;
    for (auto it = vms_.begin(); it != vms_.end();) {
        PluginVMInstance* instance = it->second.get();
        if (instance != nullptr && instance->hostNapiEnv == hostEnv) {
            // hostEnv is still valid during the cleanup hook: release N-API ref and null pointers now.
            ReleaseHostBridgeLocked(instance);
            if (instance->activeDepth > 0) {
                instance->pendingDestroy = true;
                ++it;
            } else {
                toDestroy.push_back(std::move(it->second));
                it = vms_.erase(it);
            }
        } else {
            ++it;
        }
    }

    for (auto& owned : toDestroy) {
        OH_LOG_INFO(LOG_APP, "Host env cleanup destroying JSVM instance vm=%{public}s",
                    owned->vmId.c_str());
        DestroyInstanceResources(owned.get());
    }
}

std::string JsvmPluginEngine::GetLastError() {
    std::lock_guard<std::recursive_mutex> lock(mutex_);
    if (!lastError_.empty()) {
        return lastError_;
    }
    const JsvmApiTable& api = GetJsvmApi();
    return api.loadError;
}

bool JsvmPluginEngine::EnsureInitialized() {
    std::call_once(initOnceFlag_, [this]() {
        const JsvmApiTable& api = GetJsvmApi();
        if (!api.loaded) {
            initialized_ = false;
            std::lock_guard<std::recursive_mutex> lock(mutex_);
            lastError_ = api.loadError;
            OH_LOG_ERROR(LOG_APP, "Failed to dynamically load libjsvm.so: %{public}s",
                         api.loadError.c_str());
            return;
        }

        OH_LOG_INFO(LOG_APP, "Loaded libjsvm.so dynamically from %{public}s", api.loadedFrom.c_str());
        const JSVM_Status status = OH_JSVM_Init(nullptr);
        if (status == JSVM_OK) {
            initialized_ = true;
            OH_LOG_INFO(LOG_APP, "OH_JSVM_Init completed with status=%{public}d", static_cast<int>(status));
        } else if (status == JSVM_GENERIC_FAILURE) {
            // Per OH_JSVM_Init header docs, JSVM_GENERIC_FAILURE indicates the process already completed JSVM init.
            initialized_ = true;
            OH_LOG_WARN(LOG_APP, "OH_JSVM_Init returned JSVM_GENERIC_FAILURE (likely already initialized)");
        } else {
            initialized_ = false;
            std::lock_guard<std::recursive_mutex> lock(mutex_);
            lastError_ = "OH_JSVM_Init failed with status=" + std::to_string(static_cast<int>(status));
            OH_LOG_ERROR(LOG_APP, "OH_JSVM_Init failed with status=%{public}d", static_cast<int>(status));
        }
    });
    return initialized_;
}

void JsvmPluginEngine::ReleaseHostBridgeLocked(PluginVMInstance* instance) {
    if (instance == nullptr) {
        return;
    }
    if (instance->syncHandlerRef != nullptr && instance->hostNapiEnv != nullptr) {
        const napi_status delStatus = napi_delete_reference(instance->hostNapiEnv, instance->syncHandlerRef);
        if (delStatus != napi_ok) {
            OH_LOG_WARN(LOG_APP, "napi_delete_reference failed for vm=%{public}s status=%{public}d",
                        instance->vmId.c_str(), static_cast<int>(delStatus));
        }
    }
    instance->syncHandlerRef = nullptr;
    instance->hostNapiEnv = nullptr;
}

void JsvmPluginEngine::DestroyInstanceResources(PluginVMInstance* instance) {
    if (instance == nullptr) {
        return;
    }
    if (instance->env != nullptr && instance->vm != nullptr) {
        JSVM_VMScope vmScope = nullptr;
        if (OH_JSVM_OpenVMScope(instance->vm, &vmScope) == JSVM_OK) {
            const JSVM_Status envStatus = OH_JSVM_DestroyEnv(instance->env);
            if (envStatus != JSVM_OK) {
                OH_LOG_WARN(LOG_APP, "OH_JSVM_DestroyEnv failed for vm=%{public}s status=%{public}d",
                            instance->vmId.c_str(), static_cast<int>(envStatus));
            }
            instance->env = nullptr;
            OH_JSVM_CloseVMScope(instance->vm, vmScope);
        } else {
            OH_LOG_WARN(LOG_APP,
                        "OH_JSVM_OpenVMScope failed during DestroyInstanceResources for vm=%{public}s; skipping OH_JSVM_DestroyEnv",
                        instance->vmId.c_str());
            instance->env = nullptr;
        }
    }
    if (instance->vm != nullptr) {
        const JSVM_Status vmStatus = OH_JSVM_DestroyVM(instance->vm);
        if (vmStatus != JSVM_OK) {
            OH_LOG_WARN(LOG_APP, "OH_JSVM_DestroyVM failed for vm=%{public}s status=%{public}d",
                        instance->vmId.c_str(), static_cast<int>(vmStatus));
        }
        instance->vm = nullptr;
    }
}

void JsvmPluginEngine::FinalizeIfPendingDestroyLocked(const std::string& vmId) {
    auto it = vms_.find(vmId);
    if (it == vms_.end()) {
        return;
    }
    PluginVMInstance* instance = it->second.get();
    if (instance->pendingDestroy && instance->activeDepth == 0) {
        std::unique_ptr<PluginVMInstance> owned = std::move(it->second);
        vms_.erase(it);
        ReleaseHostBridgeLocked(owned.get());
        DestroyInstanceResources(owned.get());
    }
}

bool JsvmPluginEngine::CreateVM(const std::string& vmId, int32_t memoryLimitMB) {
    if (vmId.empty()) {
        std::lock_guard<std::recursive_mutex> lock(mutex_);
        lastError_ = "CreateVM called with empty vmId";
        OH_LOG_ERROR(LOG_APP, "CreateVM called with empty vmId");
        return false;
    }
    if (!EnsureInitialized()) {
        return false;
    }

    std::lock_guard<std::recursive_mutex> lock(mutex_);
    lastError_.clear();
    auto existingIt = vms_.find(vmId);
    if (existingIt != vms_.end()) {
        if (!CheckOwnerThread(existingIt->second.get(), "CreateVM")) {
            lastError_ = "CreateVM called from non-owner thread for vm=" + vmId;
            return false;
        }
        if (existingIt->second->activeDepth > 0) {
            lastError_ = "Cannot recreate active VM vmId=" + vmId;
            OH_LOG_ERROR(LOG_APP, "Cannot recreate active VM vmId=%{public}s", vmId.c_str());
            return false;
        }
        if (!DestroyVM(vmId)) {
            lastError_ = "Failed to destroy existing VM before recreation vmId=" + vmId;
            return false;
        }
    }

    auto instance = std::make_unique<PluginVMInstance>();
    instance->vmId = vmId;
    instance->ownerThreadId = std::this_thread::get_id();

    JSVM_CreateVMOptions options{};
    std::memset(&options, 0, sizeof(options));
    const int32_t effectiveMB = (memoryLimitMB > 0)
        ? ((memoryLimitMB > kMaxMemoryLimitMB) ? kMaxMemoryLimitMB : memoryLimitMB)
        : kDefaultMemoryLimitMB;
    options.maxOldGenerationSize = static_cast<size_t>(effectiveMB) * 1024U * 1024U;

    JSVM_Status status = OH_JSVM_CreateVM(&options, &instance->vm);
    if (status != JSVM_OK || instance->vm == nullptr) {
        lastError_ = "OH_JSVM_CreateVM failed status=" + std::to_string(static_cast<int>(status));
        OH_LOG_ERROR(LOG_APP, "OH_JSVM_CreateVM failed for vm=%{public}s status=%{public}d",
                     vmId.c_str(), static_cast<int>(status));
        return false;
    }

    {
        JSVM_VMScope vmScope = nullptr;
        status = OH_JSVM_OpenVMScope(instance->vm, &vmScope);
        if (status != JSVM_OK) {
            lastError_ = "OH_JSVM_OpenVMScope failed status=" + std::to_string(static_cast<int>(status));
            OH_LOG_ERROR(LOG_APP, "OH_JSVM_OpenVMScope failed during CreateVM status=%{public}d",
                         static_cast<int>(status));
            DestroyInstanceResources(instance.get());
            return false;
        }

        status = OH_JSVM_CreateEnv(instance->vm, 0, nullptr, &instance->env);
        OH_JSVM_CloseVMScope(instance->vm, vmScope);
        if (status != JSVM_OK || instance->env == nullptr) {
            lastError_ = "OH_JSVM_CreateEnv failed status=" + std::to_string(static_cast<int>(status));
            OH_LOG_ERROR(LOG_APP, "OH_JSVM_CreateEnv failed for vm=%{public}s status=%{public}d",
                         vmId.c_str(), static_cast<int>(status));
            DestroyInstanceResources(instance.get());
            return false;
        }
    }

    instance->hostSyncCallback.callback = &JsvmPluginEngine::HostSyncTrampoline;
    instance->hostSyncCallback.data = instance.get();

    bool setupOk = false;
    {
        ScopedJsvmContext ctx(instance->vm, instance->env);
        if (!ctx.IsValid()) {
            lastError_ = "Failed to open JSVM context during CreateVM";
            OH_LOG_ERROR(LOG_APP, "Failed to open JSVM context during CreateVM for vm=%{public}s", vmId.c_str());
        } else {
            JSVM_Value globalObj = nullptr;
            status = OH_JSVM_GetGlobal(instance->env, &globalObj);
            if (status != JSVM_OK || globalObj == nullptr) {
                lastError_ = "OH_JSVM_GetGlobal failed status=" + std::to_string(static_cast<int>(status));
                OH_LOG_ERROR(LOG_APP, "OH_JSVM_GetGlobal failed for vm=%{public}s status=%{public}d",
                             vmId.c_str(), static_cast<int>(status));
            } else {
                JSVM_Value hostSyncFn = nullptr;
                status = OH_JSVM_CreateFunction(
                    instance->env,
                    "__molly_host_sync",
                    JSVM_AUTO_LENGTH,
                    &instance->hostSyncCallback,
                    &hostSyncFn);
                if (status != JSVM_OK || hostSyncFn == nullptr) {
                    lastError_ = "OH_JSVM_CreateFunction failed status=" + std::to_string(static_cast<int>(status));
                    OH_LOG_ERROR(LOG_APP, "OH_JSVM_CreateFunction failed for vm=%{public}s status=%{public}d",
                                 vmId.c_str(), static_cast<int>(status));
                } else {
                    status = OH_JSVM_SetNamedProperty(instance->env, globalObj, "__molly_host_sync", hostSyncFn);
                    if (status != JSVM_OK) {
                        lastError_ = "OH_JSVM_SetNamedProperty(__molly_host_sync) failed status=" + std::to_string(static_cast<int>(status));
                        OH_LOG_ERROR(LOG_APP, "OH_JSVM_SetNamedProperty(__molly_host_sync) failed for vm=%{public}s status=%{public}d",
                                     vmId.c_str(), static_cast<int>(status));
                    } else {
                        setupOk = true;
                    }
                }
            }
        }
    }

    if (!setupOk) {
        DestroyInstanceResources(instance.get());
        return false;
    }

    vms_.emplace(vmId, std::move(instance));
    OH_LOG_INFO(LOG_APP, "Created JSVM instance vm=%{public}s memoryLimitMB=%{public}d",
                vmId.c_str(), memoryLimitMB);
    return true;
}

bool JsvmPluginEngine::RegisterHostBridge(const std::string& vmId, napi_env hostEnv, napi_value syncHandler) {
    if (vmId.empty() || hostEnv == nullptr || syncHandler == nullptr) {
        return false;
    }

    std::lock_guard<std::recursive_mutex> lock(mutex_);
    auto it = vms_.find(vmId);
    if (it == vms_.end() || it->second->pendingDestroy) {
        OH_LOG_ERROR(LOG_APP, "RegisterHostBridge: VM not found vm=%{public}s", vmId.c_str());
        return false;
    }

    PluginVMInstance* instance = it->second.get();
    if (!CheckOwnerThread(instance, "RegisterHostBridge")) {
        return false;
    }

    napi_valuetype valueType = napi_undefined;
    if (napi_typeof(hostEnv, syncHandler, &valueType) != napi_ok || valueType != napi_function) {
        OH_LOG_ERROR(LOG_APP, "RegisterHostBridge: syncHandler is not a function for vm=%{public}s", vmId.c_str());
        return false;
    }

    ReleaseHostBridgeLocked(instance);

    napi_ref ref = nullptr;
    const napi_status status = napi_create_reference(hostEnv, syncHandler, 1, &ref);
    if (status != napi_ok || ref == nullptr) {
        OH_LOG_ERROR(LOG_APP, "napi_create_reference failed for vm=%{public}s status=%{public}d",
                     vmId.c_str(), static_cast<int>(status));
        return false;
    }

    if (!EnsureHostEnvCleanupHookLocked(hostEnv)) {
        const napi_status delStatus = napi_delete_reference(hostEnv, ref);
        if (delStatus != napi_ok) {
            OH_LOG_WARN(LOG_APP, "napi_delete_reference rollback failed for vm=%{public}s status=%{public}d",
                        vmId.c_str(), static_cast<int>(delStatus));
        }
        OH_LOG_ERROR(LOG_APP, "RegisterHostBridge: failed to install env cleanup hook for vm=%{public}s",
                     vmId.c_str());
        return false;
    }
    instance->hostNapiEnv = hostEnv;
    instance->syncHandlerRef = ref;
    return true;
}

std::string JsvmPluginEngine::EvalScript(const std::string& vmId, const std::string& code, const std::string& filename) {
    std::lock_guard<std::recursive_mutex> lock(mutex_);
    auto it = vms_.find(vmId);
    if (it == vms_.end() || it->second->pendingDestroy) {
        return MakeErrorJson("VM not found: " + vmId);
    }

    PluginVMInstance* instance = it->second.get();
    if (!CheckOwnerThread(instance, "EvalScript")) {
        return MakeErrorJson("Cross-thread access rejected for VM: " + vmId);
    }
    std::string response;

    {
        ScopedActiveGuard activeGuard(instance);
        ScopedJsvmContext ctx(instance->vm, instance->env);
        if (!ctx.IsValid()) {
            response = MakeErrorJson("Failed to open JSVM scope");
        } else {
            JSVM_Value codeVal = nullptr;
            JSVM_Status status = OH_JSVM_CreateStringUtf8(instance->env, code.c_str(), code.size(), &codeVal);
            if (status != JSVM_OK || codeVal == nullptr) {
                response = MakeErrorJson(ExtractJsvmException(instance->env, status));
            } else {
                JSVM_ScriptOrigin origin{};
                origin.sourceMapUrl = nullptr;
                origin.resourceName = filename.empty() ? "<anonymous>" : filename.c_str();
                origin.resourceLineOffset = 0;
                origin.resourceColumnOffset = 0;

                bool cacheRejected = false;
                JSVM_Script script = nullptr;
                status = OH_JSVM_CompileScriptWithOrigin(
                    instance->env,
                    codeVal,
                    nullptr,
                    0,
                    false,
                    &cacheRejected,
                    &origin,
                    &script);

                if (status != JSVM_OK || script == nullptr) {
                    response = MakeErrorJson(ExtractJsvmException(instance->env, status));
                } else {
                    JSVM_Value evalResult = nullptr;
                    status = OH_JSVM_RunScript(instance->env, script, &evalResult);
                    if (status != JSVM_OK) {
                        response = MakeErrorJson(ExtractJsvmException(instance->env, status));
                    } else {
                        bool pending = false;
                        if (OH_JSVM_IsExceptionPending(instance->env, &pending) == JSVM_OK && pending) {
                            response = MakeErrorJson(ExtractJsvmException(instance->env, JSVM_PENDING_EXCEPTION));
                        } else {
                            const std::string valueStr = FormatJsvmValueForEval(instance->env, evalResult);
                            const JSVM_Status mtStatus = OH_JSVM_PerformMicrotaskCheckpoint(instance->vm);
                            if (mtStatus != JSVM_OK) {
                                const std::string mtErr = ExtractJsvmException(instance->env, mtStatus);
                                OH_LOG_WARN(LOG_APP, "Microtask checkpoint warning in evalScript vm=%{public}s: %{public}s",
                                            vmId.c_str(), mtErr.c_str());
                            } else {
                                bool mtPending = false;
                                if (OH_JSVM_IsExceptionPending(instance->env, &mtPending) == JSVM_OK && mtPending) {
                                    const std::string mtErr = ExtractJsvmException(instance->env, JSVM_PENDING_EXCEPTION);
                                    OH_LOG_WARN(LOG_APP, "Unhandled microtask exception in evalScript vm=%{public}s: %{public}s",
                                                vmId.c_str(), mtErr.c_str());
                                }
                            }
                            response = MakeOkJson(valueStr);
                        }
                    }
                }
            }
        }
    }

    FinalizeIfPendingDestroyLocked(vmId);
    return response;
}

bool JsvmPluginEngine::ResolveAsync(const std::string& vmId, double callbackId, bool isError, const std::string& payloadJson) {
    return ResolveAsyncWithBuffer(vmId, callbackId, isError, payloadJson, nullptr, 0);
}

bool JsvmPluginEngine::ResolveAsyncWithBuffer(
    const std::string& vmId,
    double callbackId,
    bool isError,
    const std::string& payloadJson,
    const uint8_t* bufferData,
    size_t bufferLen
) {
    std::lock_guard<std::recursive_mutex> lock(mutex_);
    auto it = vms_.find(vmId);
    if (it == vms_.end() || it->second->pendingDestroy) {
        OH_LOG_WARN(LOG_APP, "ResolveAsync: VM not found vm=%{public}s", vmId.c_str());
        return false;
    }

    PluginVMInstance* instance = it->second.get();
    if (!CheckOwnerThread(instance, "ResolveAsync")) {
        return false;
    }
    bool ok = false;

    {
        ScopedActiveGuard activeGuard(instance);
        ScopedJsvmContext ctx(instance->vm, instance->env);
        if (!ctx.IsValid()) {
            OH_LOG_ERROR(LOG_APP, "ResolveAsync: failed to open JSVM context for vm=%{public}s", vmId.c_str());
        } else {
            JSVM_Value globalObj = nullptr;
            JSVM_Status status = OH_JSVM_GetGlobal(instance->env, &globalObj);
            if (status == JSVM_OK && globalObj != nullptr) {
                JSVM_Value resolveFn = nullptr;
                status = OH_JSVM_GetNamedProperty(instance->env, globalObj, "__molly_resolve_async", &resolveFn);
                if (status == JSVM_OK && resolveFn != nullptr) {
                    JSVM_ValueType fnType = JSVM_UNDEFINED;
                    if (OH_JSVM_Typeof(instance->env, resolveFn, &fnType) == JSVM_OK && fnType == JSVM_FUNCTION) {
                        JSVM_Value args[4] = {nullptr, nullptr, nullptr, nullptr};
                        const JSVM_Status s0 = OH_JSVM_CreateDouble(instance->env, callbackId, &args[0]);
                        const JSVM_Status s1 = OH_JSVM_GetBoolean(instance->env, isError, &args[1]);
                        const JSVM_Status s2 = OH_JSVM_CreateStringUtf8(
                            instance->env, payloadJson.c_str(), payloadJson.size(), &args[2]);

                        size_t argc = 3;
                        bool argsOk = (s0 == JSVM_OK && s1 == JSVM_OK && s2 == JSVM_OK);
                        if (argsOk && bufferData != nullptr && bufferLen > 0) {
                            void* dstData = nullptr;
                            const JSVM_Status s3 = OH_JSVM_CreateArraybuffer(
                                instance->env, bufferLen, &dstData, &args[3]);
                            if (s3 == JSVM_OK && dstData != nullptr) {
                                std::memcpy(dstData, bufferData, bufferLen);
                                argc = 4;
                            } else {
                                OH_LOG_ERROR(LOG_APP,
                                             "ResolveAsyncWithBuffer: CreateArraybuffer failed vm=%{public}s bytes=%{public}zu status=%{public}d",
                                             vmId.c_str(), bufferLen, static_cast<int>(s3));
                                argsOk = false;
                            }
                        }

                        if (argsOk) {
                            JSVM_Value callResult = nullptr;
                            status = OH_JSVM_CallFunction(instance->env, globalObj, resolveFn, argc, args, &callResult);
                            if (status != JSVM_OK) {
                                const std::string err = ExtractJsvmException(instance->env, status);
                                OH_LOG_ERROR(LOG_APP, "ResolveAsync call failed vm=%{public}s: %{public}s",
                                             vmId.c_str(), err.c_str());
                            } else {
                                bool pending = false;
                                if (OH_JSVM_IsExceptionPending(instance->env, &pending) == JSVM_OK && pending) {
                                    const std::string err = ExtractJsvmException(instance->env, JSVM_PENDING_EXCEPTION);
                                    OH_LOG_ERROR(LOG_APP, "ResolveAsync threw exception vm=%{public}s: %{public}s",
                                                 vmId.c_str(), err.c_str());
                                } else {
                                    ok = true;
                                }
                            }

                            const JSVM_Status mtStatus = OH_JSVM_PerformMicrotaskCheckpoint(instance->vm);
                            if (mtStatus != JSVM_OK) {
                                const std::string mtErr = ExtractJsvmException(instance->env, mtStatus);
                                OH_LOG_WARN(LOG_APP, "ResolveAsync microtask checkpoint error vm=%{public}s: %{public}s",
                                            vmId.c_str(), mtErr.c_str());
                            } else {
                                bool mtPending = false;
                                if (OH_JSVM_IsExceptionPending(instance->env, &mtPending) == JSVM_OK && mtPending) {
                                    const std::string mtErr = ExtractJsvmException(instance->env, JSVM_PENDING_EXCEPTION);
                                    OH_LOG_WARN(LOG_APP, "ResolveAsync unhandled microtask error vm=%{public}s: %{public}s",
                                                vmId.c_str(), mtErr.c_str());
                                }
                            }
                        } else {
                            OH_LOG_ERROR(LOG_APP, "ResolveAsync failed to create arguments for vm=%{public}s", vmId.c_str());
                        }
                    } else {
                        OH_LOG_WARN(LOG_APP, "ResolveAsync: __molly_resolve_async is not a function on vm=%{public}s",
                                    vmId.c_str());
                    }
                } else {
                    const std::string err = ExtractJsvmException(instance->env, status);
                    OH_LOG_ERROR(LOG_APP, "ResolveAsync: failed to lookup __molly_resolve_async vm=%{public}s: %{public}s",
                                 vmId.c_str(), err.c_str());
                }
            }
        }
    }

    FinalizeIfPendingDestroyLocked(vmId);
    return ok;
}

bool JsvmPluginEngine::DrainMicrotasks(const std::string& vmId) {
    std::lock_guard<std::recursive_mutex> lock(mutex_);
    auto it = vms_.find(vmId);
    if (it == vms_.end() || it->second->pendingDestroy) {
        return false;
    }

    PluginVMInstance* instance = it->second.get();
    if (!CheckOwnerThread(instance, "DrainMicrotasks")) {
        return false;
    }
    bool ok = false;

    {
        ScopedActiveGuard activeGuard(instance);
        ScopedJsvmContext ctx(instance->vm, instance->env);
        if (ctx.IsValid()) {
            for (int i = 0; i < kMaxPumpIterations; ++i) {
                bool pumped = false;
                const JSVM_Status pumpStatus = OH_JSVM_PumpMessageLoop(instance->vm, &pumped);
                if (pumpStatus != JSVM_OK || !pumped) {
                    break;
                }
            }

            const JSVM_Status mtStatus = OH_JSVM_PerformMicrotaskCheckpoint(instance->vm);
            if (mtStatus != JSVM_OK) {
                const std::string err = ExtractJsvmException(instance->env, mtStatus);
                OH_LOG_WARN(LOG_APP, "DrainMicrotasks checkpoint failed vm=%{public}s: %{public}s",
                            vmId.c_str(), err.c_str());
            } else {
                bool pending = false;
                if (OH_JSVM_IsExceptionPending(instance->env, &pending) == JSVM_OK && pending) {
                    const std::string err = ExtractJsvmException(instance->env, JSVM_PENDING_EXCEPTION);
                    OH_LOG_WARN(LOG_APP, "DrainMicrotasks unhandled exception vm=%{public}s: %{public}s",
                                vmId.c_str(), err.c_str());
                }
                ok = true;
            }
        }
    }

    FinalizeIfPendingDestroyLocked(vmId);
    return ok;
}

bool JsvmPluginEngine::DestroyVM(const std::string& vmId) {
    std::lock_guard<std::recursive_mutex> lock(mutex_);
    auto it = vms_.find(vmId);
    if (it == vms_.end()) {
        return false;
    }

    PluginVMInstance* instance = it->second.get();
    if (!CheckOwnerThread(instance, "DestroyVM")) {
        return false;
    }
    ReleaseHostBridgeLocked(instance);

    if (instance->activeDepth > 0) {
        instance->pendingDestroy = true;
        OH_LOG_INFO(LOG_APP, "Deferred DestroyVM for active vm=%{public}s", vmId.c_str());
        return true;
    }

    std::unique_ptr<PluginVMInstance> owned = std::move(it->second);
    vms_.erase(it);
    DestroyInstanceResources(owned.get());
    OH_LOG_INFO(LOG_APP, "Destroyed JSVM instance vm=%{public}s", vmId.c_str());
    return true;
}

JSVM_Value JSVM_CDECL JsvmPluginEngine::HostSyncTrampoline(JSVM_Env env, JSVM_CallbackInfo info) {
    size_t argc = 2;
    JSVM_Value argv[2] = {nullptr, nullptr};
    void* data = nullptr;

    const JSVM_Status cbStatus = OH_JSVM_GetCbInfo(env, info, &argc, argv, nullptr, &data);
    if (cbStatus != JSVM_OK || data == nullptr) {
        OH_JSVM_ThrowError(env, nullptr, "Invalid __molly_host_sync callback context");
        return nullptr;
    }

    auto* instance = static_cast<PluginVMInstance*>(data);
    if (!CheckOwnerThread(instance, "HostSyncTrampoline")) {
        OH_JSVM_ThrowError(env, nullptr, "Cross-thread host bridge invocation rejected");
        return nullptr;
    }
    if (instance->pendingDestroy || instance->hostNapiEnv == nullptr || instance->syncHandlerRef == nullptr) {
        OH_JSVM_ThrowError(env, nullptr, "Host bridge is not registered");
        return nullptr;
    }

    std::string op;
    std::string payloadJson;
    if (argc >= 1 && argv[0] != nullptr) {
        op = JsvmValueToUtf8(env, argv[0]);
    }
    if (argc >= 2 && argv[1] != nullptr) {
        payloadJson = JsvmValueToUtf8(env, argv[1]);
    }

    napi_env hostEnv = instance->hostNapiEnv;
    napi_handle_scope napiScope = nullptr;
    if (napi_open_handle_scope(hostEnv, &napiScope) != napi_ok || napiScope == nullptr) {
        OH_JSVM_ThrowError(env, nullptr, "Failed to open N-API handle scope in __molly_host_sync");
        return nullptr;
    }

    std::string hostResult;
    std::string hostError;
    bool callSucceeded = false;

    napi_value handlerFn = nullptr;
    if (napi_get_reference_value(hostEnv, instance->syncHandlerRef, &handlerFn) == napi_ok && handlerFn != nullptr) {
        napi_value napiArgs[2] = {nullptr, nullptr};
        napi_value undefinedVal = nullptr;
        const napi_status s0 = napi_create_string_utf8(hostEnv, op.c_str(), op.size(), &napiArgs[0]);
        const napi_status s1 = napi_create_string_utf8(hostEnv, payloadJson.c_str(), payloadJson.size(), &napiArgs[1]);
        const napi_status s2 = napi_get_undefined(hostEnv, &undefinedVal);

        if (s0 == napi_ok && s1 == napi_ok && s2 == napi_ok) {
            napi_value napiReturn = nullptr;
            const napi_status callStatus = napi_call_function(hostEnv, undefinedVal, handlerFn, 2, napiArgs, &napiReturn);

            bool pendingExc = false;
            const bool hasPending = (napi_is_exception_pending(hostEnv, &pendingExc) == napi_ok && pendingExc);
            if (callStatus != napi_ok || hasPending) {
                hostError = ExtractNapiException(hostEnv);
                if (hostError.empty()) {
                    hostError = "Host sync handler threw an error";
                }
            } else {
                hostResult = NapiValueToUtf8(hostEnv, napiReturn);
                callSucceeded = true;
            }
        } else {
            hostError = "Failed to marshal arguments to ArkTS host bridge";
        }
    } else {
        hostError = "Host sync handler reference is no longer valid";
    }

    napi_close_handle_scope(hostEnv, napiScope);

    if (!callSucceeded) {
        OH_JSVM_ThrowError(env, nullptr, hostError.c_str());
        return nullptr;
    }

    JSVM_Value jsvmResult = nullptr;
    if (OH_JSVM_CreateStringUtf8(env, hostResult.c_str(), hostResult.size(), &jsvmResult) != JSVM_OK) {
        OH_JSVM_ThrowError(env, nullptr, "Failed to create JSVM return string");
        return nullptr;
    }
    return jsvmResult;
}

std::string JsvmPluginEngine::JsvmValueToUtf8(JSVM_Env env, JSVM_Value value) {
    if (env == nullptr || value == nullptr) {
        return "";
    }

    JSVM_ValueType valueType = JSVM_UNDEFINED;
    if (OH_JSVM_Typeof(env, value, &valueType) != JSVM_OK) {
        return "";
    }

    if (valueType == JSVM_UNDEFINED || valueType == JSVM_NULL) {
        return "";
    }

    JSVM_Value strVal = value;
    if (valueType != JSVM_STRING) {
        if (valueType == JSVM_SYMBOL) {
            return "[symbol]";
        }
        if (OH_JSVM_CoerceToString(env, value, &strVal) != JSVM_OK || strVal == nullptr) {
            bool pending = false;
            if (OH_JSVM_IsExceptionPending(env, &pending) == JSVM_OK && pending) {
                JSVM_Value ignored = nullptr;
                OH_JSVM_GetAndClearLastException(env, &ignored);
            }
            return "";
        }
    }

    size_t byteLen = 0;
    if (OH_JSVM_GetValueStringUtf8(env, strVal, nullptr, 0, &byteLen) != JSVM_OK) {
        return "";
    }
    if (byteLen == 0) {
        return "";
    }

    std::string out(byteLen, '\0');
    size_t copied = 0;
    if (OH_JSVM_GetValueStringUtf8(env, strVal, out.data(), byteLen + 1, &copied) != JSVM_OK) {
        return "";
    }
    out.resize(copied);
    return out;
}

std::string JsvmPluginEngine::FormatJsvmValueForEval(JSVM_Env env, JSVM_Value value) {
    if (env == nullptr || value == nullptr) {
        return "";
    }

    JSVM_ValueType valueType = JSVM_UNDEFINED;
    if (OH_JSVM_Typeof(env, value, &valueType) != JSVM_OK) {
        return "";
    }

    switch (valueType) {
        case JSVM_UNDEFINED:
            return "undefined";
        case JSVM_NULL:
            return "null";
        case JSVM_STRING:
            return JsvmValueToUtf8(env, value);
        case JSVM_OBJECT: {
            JSVM_Value jsonVal = nullptr;
            if (OH_JSVM_JsonStringify(env, value, &jsonVal) == JSVM_OK && jsonVal != nullptr) {
                JSVM_ValueType jsonType = JSVM_UNDEFINED;
                if (OH_JSVM_Typeof(env, jsonVal, &jsonType) == JSVM_OK && jsonType == JSVM_STRING) {
                    return JsvmValueToUtf8(env, jsonVal);
                }
            } else {
                bool pending = false;
                if (OH_JSVM_IsExceptionPending(env, &pending) == JSVM_OK && pending) {
                    JSVM_Value ignored = nullptr;
                    OH_JSVM_GetAndClearLastException(env, &ignored);
                }
            }
            return JsvmValueToUtf8(env, value);
        }
        default:
            return JsvmValueToUtf8(env, value);
    }
}

std::string JsvmPluginEngine::ExtractJsvmException(JSVM_Env env, JSVM_Status fallbackStatus) {
    if (env == nullptr) {
        return "JSVM error (status=" + std::to_string(static_cast<int>(fallbackStatus)) + ")";
    }

    JSVM_Value exception = nullptr;
    const JSVM_Status excStatus = OH_JSVM_GetAndClearLastException(env, &exception);
    if (excStatus == JSVM_OK && exception != nullptr) {
        JSVM_ValueType excType = JSVM_UNDEFINED;
        if (OH_JSVM_Typeof(env, exception, &excType) == JSVM_OK && excType != JSVM_UNDEFINED) {
            if (excType == JSVM_OBJECT) {
                std::string nameStr;
                std::string messageStr;
                std::string stackStr;

                JSVM_Value propVal = nullptr;
                if (OH_JSVM_GetNamedProperty(env, exception, "name", &propVal) == JSVM_OK && propVal != nullptr) {
                    nameStr = JsvmValueToUtf8(env, propVal);
                }
                propVal = nullptr;
                if (OH_JSVM_GetNamedProperty(env, exception, "message", &propVal) == JSVM_OK && propVal != nullptr) {
                    messageStr = JsvmValueToUtf8(env, propVal);
                }
                propVal = nullptr;
                if (OH_JSVM_GetNamedProperty(env, exception, "stack", &propVal) == JSVM_OK && propVal != nullptr) {
                    stackStr = JsvmValueToUtf8(env, propVal);
                }

                // Clear any secondary exception triggered by property getters.
                bool pending = false;
                if (OH_JSVM_IsExceptionPending(env, &pending) == JSVM_OK && pending) {
                    JSVM_Value ignored = nullptr;
                    OH_JSVM_GetAndClearLastException(env, &ignored);
                }

                if (!stackStr.empty()) {
                    if (!messageStr.empty() && stackStr.find(messageStr) == std::string::npos) {
                        return messageStr + "\n" + stackStr;
                    }
                    return stackStr;
                }
                if (!messageStr.empty()) {
                    return nameStr.empty() ? messageStr : (nameStr + ": " + messageStr);
                }
            }
            const std::string coerced = JsvmValueToUtf8(env, exception);
            if (!coerced.empty()) {
                return coerced;
            }
        }
    }

    const JSVM_ExtendedErrorInfo* errInfo = nullptr;
    if (OH_JSVM_GetLastErrorInfo(env, &errInfo) == JSVM_OK && errInfo != nullptr && errInfo->errorMessage != nullptr) {
        return std::string(errInfo->errorMessage);
    }

    return "JSVM error (status=" + std::to_string(static_cast<int>(fallbackStatus)) + ")";
}

std::string JsvmPluginEngine::NapiValueToUtf8(napi_env env, napi_value value) {
    if (env == nullptr || value == nullptr) {
        return "";
    }

    napi_valuetype valueType = napi_undefined;
    if (napi_typeof(env, value, &valueType) != napi_ok) {
        return "";
    }
    if (valueType == napi_undefined || valueType == napi_null) {
        return "";
    }

    napi_value strVal = value;
    if (valueType != napi_string) {
        if (valueType == napi_symbol) {
            return "[symbol]";
        }
        if (napi_coerce_to_string(env, value, &strVal) != napi_ok || strVal == nullptr) {
            bool pending = false;
            if (napi_is_exception_pending(env, &pending) == napi_ok && pending) {
                napi_value ignored = nullptr;
                napi_get_and_clear_last_exception(env, &ignored);
            }
            return "";
        }
    }

    size_t byteLen = 0;
    if (napi_get_value_string_utf8(env, strVal, nullptr, 0, &byteLen) != napi_ok) {
        return "";
    }
    if (byteLen == 0) {
        return "";
    }

    std::string out(byteLen, '\0');
    size_t copied = 0;
    if (napi_get_value_string_utf8(env, strVal, out.data(), byteLen + 1, &copied) != napi_ok) {
        return "";
    }
    out.resize(copied);
    return out;
}

std::string JsvmPluginEngine::ExtractNapiException(napi_env env) {
    if (env == nullptr) {
        return "";
    }
    napi_value exception = nullptr;
    if (napi_get_and_clear_last_exception(env, &exception) != napi_ok || exception == nullptr) {
        return "";
    }

    auto clearPending = [env]() {
        bool pending = false;
        if (napi_is_exception_pending(env, &pending) == napi_ok && pending) {
            napi_value ignored = nullptr;
            napi_get_and_clear_last_exception(env, &ignored);
        }
    };

    napi_valuetype excType = napi_undefined;
    if (napi_typeof(env, exception, &excType) == napi_ok && excType == napi_object) {
        napi_value stackVal = nullptr;
        if (napi_get_named_property(env, exception, "stack", &stackVal) == napi_ok && stackVal != nullptr) {
            const std::string stackStr = NapiValueToUtf8(env, stackVal);
            if (!stackStr.empty()) {
                clearPending();
                return stackStr;
            }
        }
        napi_value msgVal = nullptr;
        if (napi_get_named_property(env, exception, "message", &msgVal) == napi_ok && msgVal != nullptr) {
            const std::string msgStr = NapiValueToUtf8(env, msgVal);
            if (!msgStr.empty()) {
                clearPending();
                return msgStr;
            }
        }
    }
    const std::string fallback = NapiValueToUtf8(env, exception);
    clearPending();
    return fallback;
}

std::string JsvmPluginEngine::EscapeJsonString(const std::string& input) {
    std::string out;
    out.reserve(input.size() + 16);
    for (unsigned char ch : input) {
        switch (ch) {
            case '"':
                out.append("\\\"");
                break;
            case '\\':
                out.append("\\\\");
                break;
            case '\b':
                out.append("\\b");
                break;
            case '\f':
                out.append("\\f");
                break;
            case '\n':
                out.append("\\n");
                break;
            case '\r':
                out.append("\\r");
                break;
            case '\t':
                out.append("\\t");
                break;
            default:
                if (ch < 0x20) {
                    char buf[7];
                    std::snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned int>(ch));
                    out.append(buf);
                } else {
                    out.push_back(static_cast<char>(ch));
                }
                break;
        }
    }
    return out;
}

std::string JsvmPluginEngine::MakeOkJson(const std::string& value) {
    return "{\"ok\":true,\"value\":\"" + EscapeJsonString(value) + "\"}";
}

std::string JsvmPluginEngine::MakeErrorJson(const std::string& error) {
    return "{\"ok\":false,\"error\":\"" + EscapeJsonString(error) + "\"}";
}

} // namespace molly::jsvm
