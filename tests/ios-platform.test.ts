import type { AxiosHeaders, InternalAxiosRequestConfig } from "axios";

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import {
  getIOSBaseUrl,
  getIOSMediaUrl,
  getIOSProxyUrl,
  isIOS,
  isIOSLoopbackUrl,
  unwrapIOSProxyUrl,
} from "@/platform/env";
import { IOSAudioAdapter, shareIOSTextFile, syncIOSNowPlayingMetadata } from "@/platform/ios-audio-adapter";
import { emitNativeEventForTest } from "@/platform/ios-bridge";
import { createIOSElectronShim } from "@/platform/ios-electron-shim";
import { apiRequest, iosProxyRequestInterceptor } from "@/service/request";
import { StoreNameMap } from "@shared/store";

type NativeHandlerCall = {
  id: number;
  method: string;
  params: Record<string, unknown>;
};

describe("iOS platform adaptation", () => {
  const originalRuntime = window.__BIU_IOS__;
  const originalWebkit = window.webkit;
  const originalFetch = globalThis.fetch;

  function installMockIOSBridge(onCall?: (call: NativeHandlerCall) => unknown | Promise<unknown>): NativeHandlerCall[] {
    const calls: NativeHandlerCall[] = [];
    window.__BIU_IOS__ = {
      port: 19288,
      version: "3.1.0",
      systemVersion: "18.1",
      deviceType: "iphone",
      documentsDir: "/var/mobile/Containers/Data/Application/TEST/Documents",
    };

    window.webkit = {
      messageHandlers: {
        biu: {
          postMessage: raw => {
            const call = raw as NativeHandlerCall;
            calls.push(call);
            Promise.resolve()
              .then(() => (onCall ? onCall(call) : undefined))
              .then(res => window.__biuNativeResolve?.(call.id, res))
              .catch(err => window.__biuNativeReject?.(call.id, err instanceof Error ? err.message : String(err)));
          },
        },
      },
    };

    return calls;
  }

  beforeEach(() => {
    window.__BIU_IOS__ = undefined;
    window.webkit = undefined;
  });

  afterEach(() => {
    window.__BIU_IOS__ = originalRuntime;
    window.webkit = originalWebkit;
    globalThis.fetch = originalFetch;
    vi.restoreAllMocks();
  });

  describe("env URL helpers", () => {
    it("detects iOS runtime and computes loopback base URL", () => {
      expect(isIOS()).toBe(false);
      expect(getIOSBaseUrl()).toBe("");

      installMockIOSBridge();
      expect(isIOS()).toBe(true);
      expect(getIOSBaseUrl()).toBe("http://127.0.0.1:19288");
      expect(isIOSLoopbackUrl("http://127.0.0.1:19288/__proxy__?url=a")).toBe(true);
      expect(isIOSLoopbackUrl("https://api.bilibili.com/x/web-interface/nav")).toBe(false);
    });

    it("wraps and unwraps external proxy URLs without double-wrapping", () => {
      installMockIOSBridge();
      const proxied = getIOSProxyUrl("//api.bilibili.com/x/web-interface/view?bvid=BV1xx411c7mD");
      expect(proxied).toBe(
        "http://127.0.0.1:19288/__proxy__?url=https%3A%2F%2Fapi.bilibili.com%2Fx%2Fweb-interface%2Fview%3Fbvid%3DBV1xx411c7mD",
      );
      expect(getIOSProxyUrl(proxied)).toBe(proxied);
      expect(unwrapIOSProxyUrl(proxied)).toBe("https://api.bilibili.com/x/web-interface/view?bvid=BV1xx411c7mD");
    });

    it("maps remote codecs and local sandbox file paths to dedicated media endpoints", () => {
      installMockIOSBridge();
      expect(getIOSMediaUrl("https://upos-sz-mirror.bilivideo.com/test.m4s?token=1", "fLaC")).toBe(
        "http://127.0.0.1:19288/__media__/stream.flac?url=https%3A%2F%2Fupos-sz-mirror.bilivideo.com%2Ftest.m4s%3Ftoken%3D1&codec=fLaC",
      );
      expect(getIOSMediaUrl("https://upos-sz-mirror.bilivideo.com/test.m4s", "mp4a.40.2")).toBe(
        "http://127.0.0.1:19288/__media__/stream.m4a?url=https%3A%2F%2Fupos-sz-mirror.bilivideo.com%2Ftest.m4s&codec=mp4a.40.2",
      );
      expect(getIOSMediaUrl("/var/mobile/Documents/BiuMusic/song.mp3")).toBe(
        "http://127.0.0.1:19288/__local__?path=%2Fvar%2Fmobile%2FDocuments%2FBiuMusic%2Fsong.mp3",
      );
    });
  });

  describe("iosProxyRequestInterceptor", () => {
    it("rewrites Bilibili requests with serialized query params and disables browser credentials", () => {
      installMockIOSBridge();

      const config = {
        baseURL: "https://api.bilibili.com",
        url: "/x/web-interface/view",
        params: { bvid: "BV1xx411c7mD", p: 2 },
        headers: {} as AxiosHeaders,
        withCredentials: true,
      } as InternalAxiosRequestConfig;

      const updated = iosProxyRequestInterceptor(config);
      expect(updated.withCredentials).toBe(false);
      expect(updated.baseURL).toBeUndefined();
      expect(updated.params).toBeUndefined();
      expect(updated.url).toBe(
        "http://127.0.0.1:19288/__proxy__?url=https%3A%2F%2Fapi.bilibili.com%2Fx%2Fweb-interface%2Fview%3Fbvid%3DBV1xx411c7mD%26p%3D2",
      );

      // Re-running on an already-proxied retry config preserves the original URL instead of double-wrapping
      const retried = iosProxyRequestInterceptor({
        ...updated,
        headers: {} as AxiosHeaders,
      });
      expect(retried.url).toBe(updated.url);
    });

    it("keeps LIFO order on apiRequest so iosProxyRequestInterceptor executes last", () => {
      const handlers = (
        apiRequest.interceptors.request as unknown as {
          handlers?: { fulfilled?: unknown }[];
        }
      ).handlers;
      expect(handlers?.[0]?.fulfilled).toBe(iosProxyRequestInterceptor);
    });
  });

  describe("IOSAudioAdapter", () => {
    it("dispatches native load/play and syncs playback events and metadata", async () => {
      const calls = installMockIOSBridge();
      const adapter = new IOSAudioAdapter();
      const events: string[] = [];

      adapter.addEventListener("loadedmetadata", () => events.push("loadedmetadata"));
      adapter.addEventListener("play", () => events.push("play"));
      adapter.addEventListener("timeupdate", () => events.push("timeupdate"));
      adapter.addEventListener("ended", () => events.push("ended"));

      adapter.setCodecHint("mp4a.40.2");
      adapter.src = "https://upos.bilivideo.com/audio.m4s";
      await adapter.play();

      const loadCall = calls.find(c => c.method === "audio.load");
      expect(loadCall?.params.url).toBe(
        "http://127.0.0.1:19288/__media__/stream.m4a?url=https%3A%2F%2Fupos.bilivideo.com%2Faudio.m4s&codec=mp4a.40.2",
      );
      expect(calls.some(c => c.method === "audio.play")).toBe(true);

      emitNativeEventForTest("audio:loadedmetadata", { duration: 215.5 });
      emitNativeEventForTest("audio:play", null);
      emitNativeEventForTest("audio:timeupdate", { currentTime: 42.2 });
      emitNativeEventForTest("audio:ended", null);

      expect(adapter.duration).toBe(215.5);
      expect(adapter.currentTime).toBe(42.2);
      expect(adapter.paused).toBe(true);
      expect(events).toEqual(["loadedmetadata", "play", "timeupdate", "ended"]);

      syncIOSNowPlayingMetadata({
        title: "Test Track",
        artist: "Test Artist",
        cover: "https://i0.hdslb.com/cover.jpg",
      });
      const metaCall = calls.find(c => c.method === "audio.setMetadata");
      expect(metaCall?.params).toEqual({
        title: "Test Track",
        artist: "Test Artist",
        cover: "https://i0.hdslb.com/cover.jpg",
      });

      await shareIOSTextFile("biu-settings.json", "{}");
      expect(calls.some(c => c.method === "dialog.shareTextFile")).toBe(true);

      adapter.destroy();
    });

    it("throws NotSupportedError when native audio.load fails", async () => {
      installMockIOSBridge(call => {
        if (call.method === "audio.load") {
          throw new Error("NotSupportedError: FLAC unsupported");
        }
      });

      const adapter = new IOSAudioAdapter();
      adapter.setCodecHint("fLaC");
      adapter.src = "https://upos.bilivideo.com/flac.m4s";

      await expect(adapter.play()).rejects.toMatchObject({
        name: "NotSupportedError",
      });
      adapter.destroy();
    });
  });

  describe("createIOSElectronShim", () => {
    it("provides iOS platform metadata, merged Documents/BiuMusic defaults, furigana, and proxied translation", async () => {
      const calls = installMockIOSBridge(call => {
        if (call.method === "store.get") return undefined;
        if (call.method === "furigana.convert") {
          return "<ruby>桜<rp>(</rp><rt>さくら</rt><rp>)</rp></ruby>";
        }
        return undefined;
      });

      globalThis.fetch = vi.fn(
        async () =>
          new Response(JSON.stringify([{ translations: [{ text: "你好" }] }]), {
            status: 200,
            headers: { "Content-Type": "application/json" },
          }),
      ) as typeof fetch;

      const api = createIOSElectronShim();
      expect(api.getPlatform()).toBe("ios");
      expect(api.getSystemVersion()).toBe("18.1");
      expect(api.isSupportAutoUpdate()).toBe(false);

      const settingsStore = await api.getStore(StoreNameMap.AppSettings);
      expect(settingsStore?.appSettings?.downloadPath).toBe(
        "/var/mobile/Containers/Data/Application/TEST/Documents/BiuMusic",
      );
      expect(settingsStore?.appSettings?.localMusicDirs).toEqual([
        "/var/mobile/Containers/Data/Application/TEST/Documents/BiuMusic",
      ]);

      const ruby = await api.addFurigana("桜");
      expect(ruby).toContain("<rt>さくら</rt>");
      expect(calls.some(c => c.method === "furigana.convert")).toBe(true);

      const translated = await api.translateLyrics(["こんにちは"]);
      expect(translated).toEqual(["你好"]);
      expect(globalThis.fetch).toHaveBeenCalledWith(
        expect.stringContaining("http://127.0.0.1:19288/__proxy__?url=https%3A%2F%2Fedge.microsoft.com"),
        expect.anything(),
      );
    });
  });
});
