# Biu iOS 版本使用与构建指南

Biu iOS 版基于原仓库通过 `WKWebView + 原生 Swift 外壳（AVPlayer / NWListener / CFStringTokenizer / URLSession）` 架构移植，支持 **iPhone 与 iPad**，保持原有的桌面 Electron 构建 100% 兼容。

## 核心架构

- **前端适配层（`src/platform/`）**：
  - `BUILD_TARGET=ios` 构建纯静态 Web Bundle 至 `dist/web`，随后拷贝进 Xcode 工程 `ios/Biu/WebDist`。
  - 在启动最早期安装 `window.electron` 垫片（`ios-electron-shim.ts`），所有 Axios API 请求通过 LIFO 拦截器透明转发至本地代理 `http://127.0.0.1:<port>/__proxy__?url=...`。
  - 播放引擎通过 `IOSAudioAdapter` 代理至原生 `AVPlayer`，自动支持后台播放、锁屏封面/进度条、AirPods 线控、无损格式不支持时自动回退至高品质 AAC。
- **原生 Swift 外壳（`ios/Biu/Sources/`）**：
  - `LocalHTTPServer.swift`：仅监听 `127.0.0.1` 回环地址的 HTTP/1.1 服务，分别承担 `WebDist` 静态托管、`/__proxy__` 域名隔离请求转发与 B 站 Cookie 持久化、`/__media__` 分块流式音频转发（完整 `Range` 206 支持）及 `/__local__` 沙盒音乐文件流读取。
  - `NativeAudioPlayer.swift`：`AVAudioSession(.playback)` + `AVPlayer` + `MPNowPlayingInfoCenter` + `MPRemoteCommandCenter` + 断点/耳机拔出处理 + 单曲循环无缝 Seek。
  - `NativeDownloader.swift` & `NativeLocalMusic.swift`：下载文件直存应用沙盒 `Documents/BiuMusic`，并在 iOS 「文件」App 可见（`UIFileSharingEnabled`），支持从「文件」App 导入音频与通过系统分享导出。
  - `NativeFurigana.swift`：基于苹果系统 `CFStringTokenizer` 实现零包体积离线日语假名注音。

## 云端 CI 构建 IPA

仓库已配置 `.github/workflows/ios-build.yml`（使用 `macos-15-intel` + Xcode + XcodeGen）：

1. 当代码推送至 `master` / `main` 或打 `v*` 标签，或在 GitHub Actions 页面点击 **Run workflow (`ios-build.yml`)** 时，会自动触发打包。
2. 默认生成 **未签名通用 IPA（`Biu-<version>-ios-unsigned.ipa`）**，从 Actions 页面的 **Artifacts -> `biu-ios-ipa`** 即可下载。
3. 如需自动导出签名 IPA，可在仓库 `Settings -> Secrets and variables -> Actions` 中配置以下 4 个 Secret：
   - `APPLE_CERT_P12_BASE64`（`.p12` 证书的 Base64）
   - `APPLE_CERT_PASSWORD`（证书密码）
   - `APPLE_PROVISION_PROFILE_BASE64`（`.mobileprovision` 描述文件 Base64）
   - `APPLE_TEAM_ID`（10 位 Apple Developer Team ID）

## iPhone / iPad 安装方式

- **AltStore / SideStore / Sideloadly（免费个人 Apple ID）**：在电脑或本机使用对应工具选择下载的 `.ipa` 进行重签名安装。
- **TrollStore（巨魔商店 / 支持的系统版本）**：直接用 TrollStore 打开 `.ipa` 即可永久免签安装。
- **自签证书（E-Sign / Feather / 爱思助手等）**：导入 `.ipa` 并使用个人/企业签名后安装。

## 常见问题提示

- **B 站登录**：iPhone 上若不便扫描本机屏幕二维码，可点击「复制登录链接」，或直接切换到右侧「短信验证码登录」。
- **桌面功能差异**：iOS 系统不支持桌面独立透明歌词悬浮窗及全球热键，因此「设置」中已自动隐藏“桌面歌词”、“快捷键设置”和“代理设置”。
- **本地音乐与下载**：可在「设置」或「本地音乐」点击添加，从 Apple「文件」中选择音频导入；下载列表与导出的 JSON 设置可通过系统分享表保存或隔空投送（AirDrop）。
