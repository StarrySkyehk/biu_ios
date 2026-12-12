type PendingRequest = {
  resolve: (value: any) => void;
  reject: (reason?: any) => void;
};

type NativeEventListener = (payload: any) => void;

const pendingRequests = new Map<number, PendingRequest>();
const eventListeners = new Map<string, Set<NativeEventListener>>();
let requestSeq = 0;
let bridgeInstalled = false;

declare global {
  interface Window {
    __biuNativeResolve?: (id: number, payload: unknown) => void;
    __biuNativeReject?: (id: number, message: string) => void;
    __biuNativeEvent?: (eventName: string, payload: unknown) => void;
  }
}

export function ensureNativeBridgeGlobals(): void {
  if (typeof window === "undefined" || bridgeInstalled) return;
  bridgeInstalled = true;

  window.__biuNativeResolve = (id: number, payload: unknown) => {
    const entry = pendingRequests.get(id);
    if (!entry) return;
    pendingRequests.delete(id);
    entry.resolve(payload);
  };

  window.__biuNativeReject = (id: number, message: string) => {
    const entry = pendingRequests.get(id);
    if (!entry) return;
    pendingRequests.delete(id);
    entry.reject(new Error(message || "Native call failed"));
  };

  window.__biuNativeEvent = (eventName: string, payload: unknown) => {
    const listeners = eventListeners.get(eventName);
    if (!listeners?.size) return;
    listeners.forEach(listener => {
      try {
        listener(payload);
      } catch (error) {
        console.error(`[ios-bridge] event listener failed for ${eventName}:`, error);
      }
    });
  };
}

export function invokeNative<T = unknown>(method: string, params?: Record<string, unknown>): Promise<T> {
  ensureNativeBridgeGlobals();

  const handler = typeof window !== "undefined" ? window.webkit?.messageHandlers?.biu : undefined;
  if (!handler) {
    return Promise.reject(new Error(`iOS native bridge unavailable for method: ${method}`));
  }

  const id = ++requestSeq;
  return new Promise<T>((resolve, reject) => {
    pendingRequests.set(id, { resolve, reject });
    try {
      handler.postMessage({ id, method, params: params ?? {} });
    } catch (error) {
      pendingRequests.delete(id);
      reject(error instanceof Error ? error : new Error(String(error)));
    }
  });
}

export function onNativeEvent<T = unknown>(eventName: string, listener: (payload: T) => void): VoidFunction {
  ensureNativeBridgeGlobals();

  let listeners = eventListeners.get(eventName);
  if (!listeners) {
    listeners = new Set();
    eventListeners.set(eventName, listeners);
  }
  listeners.add(listener as NativeEventListener);

  return () => {
    const current = eventListeners.get(eventName);
    if (!current) return;
    current.delete(listener as NativeEventListener);
    if (current.size === 0) {
      eventListeners.delete(eventName);
    }
  };
}

export function emitNativeEventForTest(eventName: string, payload: unknown): void {
  ensureNativeBridgeGlobals();
  window.__biuNativeEvent?.(eventName, payload);
}
