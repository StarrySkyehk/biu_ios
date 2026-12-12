import { getIOSMediaUrl, isIOS } from "./env";
import { invokeNative, onNativeEvent } from "./ios-bridge";

type AudioEventListener = EventListenerOrEventListenerObject;

interface ListenerEntry {
  listener: AudioEventListener;
  once?: boolean;
}

export class IOSAudioAdapter {
  public preload: string = "metadata";
  public controls: boolean = false;
  public crossOrigin: string | null = "anonymous";

  private _src: string = "";
  private _loadedSrc: string = "";
  private _codecHint: string | undefined;
  private _currentTime: number = 0;
  private _duration: number = Number.NaN;
  private _paused: boolean = true;
  private _muted: boolean = false;
  private _volume: number = 0.5;
  private _playbackRate: number = 1;
  private _loop: boolean = false;
  private _readyState: number = 0;
  private _pendingSeek: number | null = null;
  private _loadPromise: Promise<void> | null = null;
  private _loadSeq: number = 0;

  private listeners = new Map<string, ListenerEntry[]>();
  private unsubscribers: VoidFunction[] = [];

  public ondurationchange: ((this: GlobalEventHandlers, ev: Event) => any) | null = null;
  public ontimeupdate: ((this: GlobalEventHandlers, ev: Event) => any) | null = null;
  public onwaiting: ((this: GlobalEventHandlers, ev: Event) => any) | null = null;
  public onplaying: ((this: GlobalEventHandlers, ev: Event) => any) | null = null;
  public onseeked: ((this: GlobalEventHandlers, ev: Event) => any) | null = null;
  public onratechange: ((this: GlobalEventHandlers, ev: Event) => any) | null = null;
  public onplay: ((this: GlobalEventHandlers, ev: Event) => any) | null = null;
  public onpause: ((this: GlobalEventHandlers, ev: Event) => any) | null = null;
  public onended: ((this: GlobalEventHandlers, ev: Event) => any) | null = null;
  public onerror: ((this: GlobalEventHandlers, ev: Event) => any) | null = null;
  public onloadedmetadata: ((this: GlobalEventHandlers, ev: Event) => any) | null = null;

  constructor() {
    this.bindNativeEvents();
  }

  private bindNativeEvents(): void {
    this.unsubscribers.push(
      onNativeEvent<{ currentTime?: number }>("audio:timeupdate", payload => {
        if (typeof payload?.currentTime === "number" && Number.isFinite(payload.currentTime)) {
          this._currentTime = Math.max(0, payload.currentTime);
        }
        this.dispatch("timeupdate");
      }),
      onNativeEvent<{ duration?: number }>("audio:durationchange", payload => {
        if (typeof payload?.duration === "number" && Number.isFinite(payload.duration) && payload.duration > 0) {
          this._duration = payload.duration;
          this.dispatch("durationchange");
        }
      }),
      onNativeEvent<{ duration?: number }>("audio:loadedmetadata", payload => {
        this._readyState = Math.max(this._readyState, 1);
        if (typeof payload?.duration === "number" && Number.isFinite(payload.duration) && payload.duration > 0) {
          this._duration = payload.duration;
        }
        this.dispatch("loadedmetadata");
      }),
      onNativeEvent("audio:play", () => {
        this._paused = false;
        this._readyState = 4;
        this.dispatch("play");
      }),
      onNativeEvent("audio:pause", () => {
        this._paused = true;
        this.dispatch("pause");
      }),
      onNativeEvent("audio:ended", () => {
        this._paused = true;
        this.dispatch("ended");
      }),
      onNativeEvent("audio:waiting", () => {
        this.dispatch("waiting");
      }),
      onNativeEvent("audio:playing", () => {
        this._paused = false;
        this._readyState = 4;
        this.dispatch("playing");
      }),
      onNativeEvent<{ currentTime?: number }>("audio:seeked", payload => {
        if (typeof payload?.currentTime === "number" && Number.isFinite(payload.currentTime)) {
          this._currentTime = Math.max(0, payload.currentTime);
        }
        this.dispatch("seeked");
      }),
      onNativeEvent<{ rate?: number }>("audio:ratechange", payload => {
        if (typeof payload?.rate === "number" && Number.isFinite(payload.rate)) {
          this._playbackRate = payload.rate;
        }
        this.dispatch("ratechange");
      }),
      onNativeEvent<{ message?: string }>("audio:error", () => {
        this.dispatch("error");
      }),
    );
  }

  public setCodecHint(codec?: string): void {
    this._codecHint = codec;
  }

  get src(): string {
    return this._src;
  }

  set src(value: string) {
    const next = value || "";
    this._src = next;
    if (!next) {
      this._loadedSrc = "";
      this._codecHint = undefined;
      this._duration = Number.NaN;
      this._currentTime = 0;
      this._paused = true;
      this._readyState = 0;
      this._pendingSeek = null;
      this._loadPromise = null;
      this._loadSeq += 1;
      void invokeNative("audio.clear").catch(() => {});
      return;
    }

    if (this._loadedSrc !== next) {
      this._readyState = 0;
      this._loadPromise = null;
    }
  }

  get currentTime(): number {
    return this._currentTime;
  }

  set currentTime(value: number) {
    const next = Math.max(0, Number.isFinite(value) ? value : 0);
    this._currentTime = next;
    if (this._src && this._loadedSrc === this._src) {
      void invokeNative("audio.seek", { time: next }).catch(() => {});
    } else {
      this._pendingSeek = next;
    }
  }

  get duration(): number {
    return this._duration;
  }

  get paused(): boolean {
    return this._paused;
  }

  get readyState(): number {
    return this._readyState;
  }

  get volume(): number {
    return this._volume;
  }

  set volume(value: number) {
    const next = Math.max(0, Math.min(1, Number.isFinite(value) ? value : 1));
    this._volume = next;
    void invokeNative("audio.setVolume", { volume: next }).catch(() => {});
  }

  get muted(): boolean {
    return this._muted;
  }

  set muted(value: boolean) {
    const next = Boolean(value);
    this._muted = next;
    void invokeNative("audio.setMuted", { muted: next }).catch(() => {});
  }

  get playbackRate(): number {
    return this._playbackRate;
  }

  set playbackRate(value: number) {
    const next = Number.isFinite(value) && value > 0 ? value : 1;
    this._playbackRate = next;
    void invokeNative("audio.setRate", { rate: next }).catch(() => {});
  }

  get loop(): boolean {
    return this._loop;
  }

  set loop(value: boolean) {
    const next = Boolean(value);
    this._loop = next;
    void invokeNative("audio.setLoop", { loop: next }).catch(() => {});
  }

  public load(): void {
    if (!this._src) return;
    const targetSrc = this._src;
    this._loadedSrc = targetSrc;
    const seekTime = this._pendingSeek ?? (this._currentTime > 0 ? this._currentTime : 0);
    this._pendingSeek = null;
    const seq = ++this._loadSeq;
    const playbackUrl = getIOSMediaUrl(targetSrc, this._codecHint);

    this._loadPromise = invokeNative("audio.load", {
      url: playbackUrl,
      rawUrl: targetSrc,
      seekTime,
      rate: this._playbackRate,
      volume: this._volume,
      muted: this._muted,
      loop: this._loop,
    }).then(() => {
      if (seq === this._loadSeq) {
        this._readyState = Math.max(this._readyState, 1);
      }
    });
  }

  public async play(): Promise<void> {
    if (!this._src) {
      throw new DOMException("No audio source available", "NotSupportedError");
    }

    const srcAtStart = this._src;
    if (this._loadedSrc !== srcAtStart || !this._loadPromise) {
      this.load();
    }

    try {
      await this._loadPromise;
    } catch (error) {
      if (this._src !== srcAtStart) {
        throw new DOMException("The play() request was interrupted by a new load request.", "AbortError");
      }
      const message = error instanceof Error ? error.message : String(error);
      throw new DOMException(message || "Failed to load audio", "NotSupportedError");
    }

    if (this._src !== srcAtStart) {
      throw new DOMException("The play() request was interrupted by a new load request.", "AbortError");
    }

    try {
      await invokeNative("audio.play");
      this._paused = false;
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      if (message.toLowerCase().includes("support") || message.toLowerCase().includes("format")) {
        throw new DOMException(message, "NotSupportedError");
      }
      throw error;
    }
  }

  public pause(): void {
    this._paused = true;
    void invokeNative("audio.pause").catch(() => {});
  }

  public addEventListener(
    type: string,
    listener: AudioEventListener | null,
    options?: boolean | AddEventListenerOptions,
  ): void {
    if (!listener) return;
    const entries = this.listeners.get(type) ?? [];
    if (entries.some(entry => entry.listener === listener)) return;
    const once = typeof options === "object" && Boolean(options?.once);
    entries.push({ listener, once });
    this.listeners.set(type, entries);
  }

  public removeEventListener(type: string, listener: AudioEventListener | null): void {
    if (!listener) return;
    const entries = this.listeners.get(type);
    if (!entries?.length) return;
    const next = entries.filter(entry => entry.listener !== listener);
    if (next.length) {
      this.listeners.set(type, next);
    } else {
      this.listeners.delete(type);
    }
  }

  private dispatch(type: string): void {
    const event = new Event(type);
    const propHandler = (this as Record<string, unknown>)[`on${type}`];
    if (typeof propHandler === "function") {
      try {
        (propHandler as (ev: Event) => void).call(this, event);
      } catch (error) {
        console.error(`[ios-audio] on${type} handler failed:`, error);
      }
    }

    const entries = this.listeners.get(type);
    if (!entries?.length) return;
    const snapshot = [...entries];
    for (const entry of snapshot) {
      if (entry.once) {
        this.removeEventListener(type, entry.listener);
      }
      try {
        if (typeof entry.listener === "function") {
          entry.listener.call(this, event);
        } else if (typeof entry.listener?.handleEvent === "function") {
          entry.listener.handleEvent(event);
        }
      } catch (error) {
        console.error(`[ios-audio] listener for ${type} failed:`, error);
      }
    }
  }

  public destroy(): void {
    this.unsubscribers.forEach(unsub => unsub());
    this.unsubscribers = [];
    this.listeners.clear();
  }
}

export function createIOSAudioAdapter(): IOSAudioAdapter {
  return new IOSAudioAdapter();
}

export function syncIOSNowPlayingMetadata(metadata: { title: string; artist?: string; cover?: string }): void {
  if (!isIOS()) return;
  void invokeNative("audio.setMetadata", {
    title: metadata.title || "Biu",
    artist: metadata.artist || "",
    cover: metadata.cover || "",
  }).catch(() => {});
}

export function syncIOSTheme(theme: {
  isDark: boolean;
  backgroundColor?: string;
  lightContentStatusBar?: boolean;
}): void {
  if (!isIOS()) return;
  void invokeNative("app.setTheme", theme).catch(() => {});
}

export async function shareIOSTextFile(filename: string, content: string): Promise<boolean> {
  if (!isIOS()) return false;
  return invokeNative<boolean>("dialog.shareTextFile", { filename, content });
}
