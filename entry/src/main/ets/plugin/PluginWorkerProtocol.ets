/**
 * Strictly typed message protocol between main-thread PluginVM proxies
 * and the dedicated shared PluginWorker JSVM execution thread.
 * Strict ArkTS compliant (no any/unknown).
 */

export type MainToWorkerMsgType =
  | 'create'
  | 'call'
  | 'set_language'
  | 'set_setting'
  | 'set_remote_bridge'
  | 'destroy'
  | 'host_async_reply'
  | 'ping';

export interface MainToWorkerMsg {
  type: MainToWorkerMsgType;
  vmId?: string;
  gen?: number;
  pluginId?: string;
  mainRelPath?: string;
  pluginDir?: string;
  dataDir?: string;
  networkPermissions?: string[];
  processPermissions?: string[];
  hasRemoteBridge?: boolean;
  language?: string;
  localeDictJson?: string;
  settingsJson?: string;
  storageJson?: string;
  memoryLimitMB?: number;
  callId?: number;
  method?: string;
  paramsJson?: string;
  key?: string;
  value?: string;
  callbackId?: number;
  isError?: boolean;
  payloadJson?: string;
  pingId?: number;
}

export type WorkerToMainMsgType =
  | 'pong'
  | 'created'
  | 'call_done'
  | 'storage_sync'
  | 'log'
  | 'open_url'
  | 'signin_prompt'
  | 'virtual_register'
  | 'virtual_unregister'
  | 'host_async_req';

export interface WorkerToMainMsg {
  type: WorkerToMainMsgType;
  pingId?: number;
  vmId?: string;
  gen?: number;
  ok?: boolean;
  error?: string;
  callId?: number;
  json?: string;
  code?: string;
  message?: string;
  storageOp?: 'set' | 'remove';
  key?: string;
  valueJson?: string;
  pluginId?: string;
  level?: string;
  url?: string;
  qr?: string;
  text?: string;
  localUrl?: string;
  inputUrl?: string;
  headersJson?: string;
  callbackId?: number;
  hostOp?: 'async_wait_redirect' | 'async_web_signin' | 'async_spawn_exec';
  payloadJson?: string;
}
