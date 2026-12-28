export const createVM: (vmId: string, memoryLimitMB: number) => boolean;
export const registerHostBridge: (
  vmId: string,
  syncHandler: (op: string, payloadJson: string) => string
) => boolean;
export const evalScript: (vmId: string, code: string, filename: string) => string;
export const resolveAsync: (
  vmId: string,
  callbackId: number,
  isError: boolean,
  payloadJson: string
) => boolean;
export const resolveAsyncBinary: (
  vmId: string,
  callbackId: number,
  payloadJson: string,
  bodyBuffer: ArrayBuffer
) => boolean;
export const drainMicrotasks: (vmId: string) => boolean;
export const destroyVM: (vmId: string) => boolean;
export const getLastError: () => string;
