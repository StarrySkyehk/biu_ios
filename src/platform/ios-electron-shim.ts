import { defaultAppSettings } from "@shared/settings/app-settings";
import { StoreNameMap } from "@shared/store";

import { getIOSProxyUrl, getIOSRuntime, isIOS } from "./env";
import { invokeNative, onNativeEvent } from "./ios-bridge";

const BING_TRANSLATE_URL = "https://edge.microsoft.com/translate/translatetext";
const MAX_TRANSLATE_ITEMS = 20;
const MAX_TRANSLATE_CHARS = 3000;

interface TranslateTextResponseItem {
  translations?: { text?: string }[];
}

function splitTranslateChunks(texts: string[]): string[][] {
  const chunks: string[][] = [];
  let current: string[] = [];
  let chars = 0;

  for (const text of texts) {
    if (current.length >= MAX_TRANSLATE_ITEMS || (current.length && chars + text.length > MAX_TRANSLATE_CHARS)) {
      chunks.push(current);
      current = [];
      chars = 0;
    }
    current.push(text);
    chars += text.length;
  }
  if (current.length) chunks.push(current);
  return chunks;
}

async function fetchProxiedJson<T>(url: string, init?: RequestInit): Promise<T> {
  const res = await fetch(getIOSProxyUrl(url), init);
  if (!res.ok) {
    throw new Error(`HTTP ${res.status}`);
  }
  return (await res.json()) as T;
}

function getIOSDefaultMusicDir(): string {
  const docs = getIOSRuntime()?.documentsDir;
  if (!docs) return "";
  return `${docs.replace(/\/+$/, "")}/BiuMusic`;
}

function mergeIOSAppSettingsDefaults(rawStore: StoreDataMap[StoreNameMap.AppSettings] | undefined) {
  const defaultDir = getIOSDefaultMusicDir();
  const baseSettings = rawStore?.appSettings;
  const mergedSettings: AppSettings = {
    ...defaultAppSettings,
    ...(baseSettings || {}),
    downloadPath: baseSettings?.downloadPath || defaultDir,
    localMusicDirs: baseSettings?.localMusicDirs?.length ? baseSettings.localMusicDirs : defaultDir ? [defaultDir] : [],
  };
  return { appSettings: mergedSettings };
}

function generateDownloadId(): string {
  return `${Date.now()}-${Math.random().toString(36).slice(2, 10)}`;
}

async function resolveDownloadPayload(media: MediaDownloadInfo) {
  const { getAudioUrl, getDashUrl } = await import("@/common/utils/audio");
  const { VideoFnval } = await import("@/common/constants/video");
  const { getPlayerPlayurl } = await import("@/service/player-playurl");
  const { getWebInterfaceView } = await import("@/service/web-interface-view");
  const { useSettings } = await import("@/store/settings");

  const id = generateDownloadId();
  const createdTime = Date.now();
  const audioQuality = useSettings.getState().audioQuality;

  let cid = media.cid;
  if (media.bvid && !cid) {
    const viewRes = await getWebInterfaceView({ bvid: media.bvid });
    cid = viewRes?.data?.pages?.[0]?.cid;
  }

  let audioUrl: string | undefined;
  let videoUrl: string | undefined;
  let audioCodecs: string | undefined;
  let audioBandwidth: number | undefined;
  let videoResolution: string | undefined;

  if (media.outputFileType === "video" && media.bvid && cid) {
    // Use single-file MP4 (fnval=1) on iOS so downloaded videos play directly without FFmpeg muxing
    const mp4Res = await getPlayerPlayurl({
      bvid: media.bvid,
      cid,
      fnval: VideoFnval.MP4,
      platform: "html5",
      high_quality: 1,
    }).catch(() => null);

    const durlUrl = mp4Res?.data?.durl?.[0]?.url;
    if (durlUrl) {
      videoUrl = durlUrl;
      videoResolution = mp4Res?.data?.support_formats?.find(f => f.quality === mp4Res.data.quality)?.new_description;
    } else {
      const dash = await getDashUrl(media.bvid, cid, audioQuality);
      videoUrl = dash.videoUrl;
      audioUrl = dash.audioUrl;
      audioCodecs = dash.audioCodecs;
      audioBandwidth = dash.audioBandwidth;
      videoResolution = dash.videoResolution;
    }
  } else if (media.bvid && cid) {
    const dash = await getDashUrl(media.bvid, cid, audioQuality);
    audioUrl = dash.audioUrl;
    audioCodecs = dash.audioCodecs;
    audioBandwidth = dash.audioBandwidth;
  } else if (media.sid) {
    const audioRes = await getAudioUrl(media.sid);
    audioUrl = audioRes.audioUrl;
    audioCodecs = audioRes.audioCodecs;
  }

  return {
    task: {
      ...media,
      cid,
      id,
      createdTime,
      status: "waiting" as MediaDownloadStatus,
      audioCodecs,
      audioBandwidth,
      videoResolution,
    },
    audioUrl,
    videoUrl,
  };
}

const IOS_SYSTEM_FONTS: IFontInfo[] = [
  {
    name: "苹方 (PingFang SC)",
    familyName: '"PingFang SC", -apple-system, system-ui, sans-serif',
    postScriptName: "PingFangSC-Regular",
    weight: "400",
    style: "normal",
    width: "normal",
    monospace: false,
  },
  {
    name: "冬青黑体 (Hiragino Sans)",
    familyName: '"Hiragino Sans", "Hiragino Kaku Gothic ProN", sans-serif',
    postScriptName: "HiraginoSans-W3",
    weight: "300",
    style: "normal",
    width: "normal",
    monospace: false,
  },
  {
    name: "Helvetica Neue",
    familyName: '"Helvetica Neue", Helvetica, sans-serif',
    postScriptName: "HelveticaNeue",
    weight: "400",
    style: "normal",
    width: "normal",
    monospace: false,
  },
  {
    name: "Avenir Next",
    familyName: '"Avenir Next", Avenir, sans-serif',
    postScriptName: "AvenirNext-Regular",
    weight: "400",
    style: "normal",
    width: "normal",
    monospace: false,
  },
  {
    name: "Georgia",
    familyName: "Georgia, serif",
    postScriptName: "Georgia",
    weight: "400",
    style: "normal",
    width: "normal",
    monospace: false,
  },
  {
    name: "等宽字体 (Menlo)",
    familyName: "Menlo, ui-monospace, monospace",
    postScriptName: "Menlo-Regular",
    weight: "400",
    style: "normal",
    width: "normal",
    monospace: true,
  },
];

export function createIOSElectronShim(): ElectronAPI {
  const runtime = getIOSRuntime();

  return {
    getStore: async name => {
      const value = await invokeNative<StoreDataMap[typeof name] | undefined>("store.get", { name });
      if (name === StoreNameMap.AppSettings) {
        return mergeIOSAppSettingsDefaults(value as StoreDataMap[StoreNameMap.AppSettings] | undefined) as any;
      }
      return value;
    },
    setStore: (name, value) => invokeNative<void>("store.set", { name, value }),
    clearStore: name => invokeNative<void>("store.clear", { name }),

    selectDirectory: async () => {
      return invokeNative<string | null>("dialog.importAudio");
    },
    showFileInFolder: async filePath => {
      return invokeNative<boolean>("dialog.shareFile", { path: filePath });
    },
    selectFile: async () => {
      return invokeNative<string | null>("dialog.selectFile");
    },
    openDirectory: async dirPath => {
      return invokeNative<boolean>("dialog.openDirectory", { path: dirPath || getIOSDefaultMusicDir() });
    },
    openExternal: async url => {
      return invokeNative<boolean>("app.openExternal", { url });
    },
    getFonts: async () => IOS_SYSTEM_FONTS,
    navigate: () => () => {},

    getCookie: key => invokeNative<string | undefined>("cookie.get", { key }),
    setCookie: (name, value, expirationDate) =>
      invokeNative<void>("cookie.set", { name, value, expirationDate: expirationDate ?? null }),

    searchNeteaseSongs: async params => {
      const search = new URLSearchParams({
        s: String(params.s),
        type: String(params.type),
        limit: String(params.limit),
        offset: String(params.offset),
      });
      return fetchProxiedJson<SearchSongByNeteaseResponse>(
        `https://interface.music.163.com/api/search/get?${search.toString()}`,
      );
    },
    getNeteaseLyrics: async params => {
      const search = new URLSearchParams({
        id: String(params.id),
        tv: "-1",
        lv: "-1",
        rv: "-1",
        kv: "-1",
        _nmclfl: "1",
      });
      return fetchProxiedJson<GetLyricsByNeteaseResponse>(
        `https://interface.music.163.com/api/song/lyric?${search.toString()}`,
      );
    },
    searchLrclibLyrics: async params => {
      const search = new URLSearchParams();
      if (params.q) search.set("q", params.q);
      if (params.track_name) search.set("track_name", params.track_name);
      if (params.artist_name) search.set("artist_name", params.artist_name);
      if (params.album_name) search.set("album_name", params.album_name);
      return fetchProxiedJson<SearchSongByLrclibResponse[]>(`https://lrclib.net/api/search?${search.toString()}`);
    },
    addFurigana: async text => {
      if (!text?.trim()) return text;
      return invokeNative<string>("furigana.convert", { text });
    },
    translateLyrics: async texts => {
      if (!Array.isArray(texts) || !texts.length) return [];
      const results: string[] = [];
      for (const chunk of splitTranslateChunks(texts)) {
        const search = new URLSearchParams({
          from: "",
          to: "zh-Hans",
          isEnterpriseClient: "false",
        });
        const responses = await fetchProxiedJson<TranslateTextResponseItem[]>(`${BING_TRANSLATE_URL}?${search}`, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(chunk),
        });
        if (!Array.isArray(responses) || responses.length !== chunk.length) {
          throw new Error(`翻译结果数量不匹配：期望 ${chunk.length}，实际 ${responses?.length ?? 0}`);
        }
        for (const item of responses) {
          results.push(item.translations?.[0]?.text ?? "");
        }
      }
      return results;
    },

    getPlatform: () => "ios",
    getSystemVersion: () => runtime?.systemVersion || "16.0",
    setProxySettings: async () => {},
    updatePlaybackState: isPlaying => {
      void invokeNative("audio.playbackState", { isPlaying }).catch(() => {});
    },
    onShortcutCommand: () => () => {},
    registerShortcut: async () => false,
    unregisterShortcut: async () => {},
    registerAllShortcuts: async () => {},
    unregisterAllShortcuts: async () => {},
    onPlayerCommand: cb => onNativeEvent<"prev" | "next" | "toggle">("player:command", cb),

    getAppVersion: async () => runtime?.version || "3.1.0",
    isDev: async () => false,
    isSupportAutoUpdate: () => false,
    checkAppUpdate: async () => ({ isUpdateAvailable: false }),
    onUpdateAvailable: () => () => {},
    downloadAppUpdate: async () => {},
    onDownloadAppProgress: () => () => {},
    quitAndInstall: async () => {},

    toggleMiniPlayer: async () => {},
    setDesktopLyricsVisible: async () => {},
    setDesktopLyricsLocked: async () => {},
    setDesktopLyricsWidth: async () => {},
    setDesktopLyricsHitRect: async () => {},
    onDesktopLyricsHit: () => () => {},

    minimizeWindow: () => {},
    toggleMaximizeWindow: () => {},
    closeWindow: () => {},
    isMaximized: async () => false,
    onWindowMaximizeChange: () => () => {},
    isFullScreen: async () => false,
    onWindowFullScreenChange: () => () => {},
    toggleDevTools: () => {},

    getMediaDownloadTaskList: () => invokeNative<MediaDownloadTask[]>("download.getList"),
    syncMediaDownloadTaskList: cb => onNativeEvent<MediaDownloadBroadcastPayload>("download:sync", cb),
    addMediaDownloadTask: async media => {
      const payload = await resolveDownloadPayload(media);
      await invokeNative("download.add", payload);
    },
    addMediaDownloadTaskList: async mediaList => {
      for (const media of mediaList) {
        const payload = await resolveDownloadPayload(media);
        await invokeNative("download.add", payload);
      }
    },
    pauseMediaDownloadTask: id => invokeNative<void>("download.pause", { id }),
    resumeMediaDownloadTask: id => invokeNative<void>("download.resume", { id }),
    cancelMediaDownloadTask: id => invokeNative<void>("download.cancel", { id }),
    retryMediaDownloadTask: id => invokeNative<void>("download.retry", { id }),
    clearMediaDownloadTaskList: () => invokeNative<void>("download.clear"),

    scanLocalMusic: dirs => invokeNative<LocalMusicItem[]>("localMusic.scan", { dirs }),
    deleteLocalMusicFile: filePath => invokeNative<boolean>("localMusic.delete", { filePath }),
  };
}

export function installIOSElectronShim(): void {
  if (typeof window === "undefined") return;
  if (!isIOS()) return;
  if (!window.electron) {
    window.electron = createIOSElectronShim();
  }
}
