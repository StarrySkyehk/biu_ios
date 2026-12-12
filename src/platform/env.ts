export function isIOS(): boolean {
  return typeof window !== "undefined" && Boolean(window.__BIU_IOS__);
}

export function getIOSRuntime(): BiuIOSRuntime | undefined {
  if (typeof window === "undefined") return undefined;
  return window.__BIU_IOS__;
}

export function getIOSBaseUrl(): string {
  const runtime = getIOSRuntime();
  if (!runtime?.port) return "";
  return `http://127.0.0.1:${runtime.port}`;
}

export function isIOSLoopbackUrl(url: string): boolean {
  const baseUrl = getIOSBaseUrl();
  if (!baseUrl) return false;
  return url.startsWith(baseUrl) || /^https?:\/\/(127\.0\.0\.1|localhost)(:\d+)?\//i.test(url);
}

export function getIOSProxyUrl(targetUrl: string): string {
  if (!targetUrl) return targetUrl;
  const baseUrl = getIOSBaseUrl();
  if (!baseUrl) return targetUrl;

  const normalized = targetUrl.startsWith("//") ? `https:${targetUrl}` : targetUrl;
  if (!normalized.startsWith("http://") && !normalized.startsWith("https://")) {
    return targetUrl;
  }

  if (isIOSLoopbackUrl(normalized)) {
    return normalized;
  }

  return `${baseUrl}/__proxy__?url=${encodeURIComponent(normalized)}`;
}

export function unwrapIOSProxyUrl(url: string): string {
  if (!url) return url;
  try {
    const base = getIOSBaseUrl() || "http://127.0.0.1";
    const parsed = new URL(url, base);
    if (parsed.pathname === "/__proxy__") {
      const inner = parsed.searchParams.get("url");
      if (inner) return inner;
    }
  } catch {
    // ignore malformed URL
  }
  return url;
}

function inferAudioExtension(targetUrl: string, codec?: string): string {
  const lowerCodec = (codec || "").toLowerCase();
  if (lowerCodec.includes("flac")) return "flac";
  if (lowerCodec.includes("mp3")) return "mp3";
  if (lowerCodec.includes("ec-3") || lowerCodec.includes("ac-3")) return "mp4";
  if (lowerCodec.includes("mp4a") || lowerCodec.includes("aac")) return "m4a";

  try {
    const parsed = new URL(targetUrl);
    const pathname = parsed.pathname.toLowerCase();
    if (pathname.endsWith(".flac")) return "flac";
    if (pathname.endsWith(".mp3")) return "mp3";
    if (pathname.endsWith(".wav")) return "wav";
    if (pathname.endsWith(".aac")) return "aac";
    if (pathname.endsWith(".mp4")) return "mp4";
  } catch {
    // ignore
  }
  return "m4a";
}

export function getIOSMediaUrl(targetUrl: string, codec?: string): string {
  if (!targetUrl) return targetUrl;
  if (targetUrl.startsWith("file://")) return targetUrl;

  const baseUrl = getIOSBaseUrl();
  if (!baseUrl) return targetUrl;
  if (isIOSLoopbackUrl(targetUrl)) return targetUrl;

  if (targetUrl.startsWith("/") && !targetUrl.startsWith("//")) {
    return `${baseUrl}/__local__?path=${encodeURIComponent(targetUrl)}`;
  }

  const normalized = targetUrl.startsWith("//") ? `https:${targetUrl}` : targetUrl;
  const ext = inferAudioExtension(normalized, codec);
  const codecQuery = codec ? `&codec=${encodeURIComponent(codec)}` : "";
  return `${baseUrl}/__media__/stream.${ext}?url=${encodeURIComponent(normalized)}${codecQuery}`;
}
