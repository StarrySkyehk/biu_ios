import Foundation
import WebKit

final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?

    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

protocol NativeBridgeUIDelegate: AnyObject {
    func bridgePresentAudioImporter(completion: @escaping (String?) -> Void)
    func bridgePresentFilePicker(completion: @escaping (String?) -> Void)
    func bridgeShareLocalFile(path: String, completion: @escaping (Bool) -> Void)
    func bridgeShareRemoteFile(urlString: String, filename: String, completion: @escaping (Bool) -> Void)
    func bridgeShareTextFile(filename: String, content: String, completion: @escaping (Bool) -> Void)
    func bridgeOpenMusicDirectory(path: String, completion: @escaping (Bool) -> Void)
    func bridgeOpenExternalURL(_ url: URL, completion: @escaping (Bool) -> Void)
    func bridgeApplyTheme(isDark: Bool, backgroundColor: String?, lightContentStatusBar: Bool?)
}

final class NativeBridge: NSObject, WKScriptMessageHandler {
    private weak var webView: WKWebView?
    weak var uiDelegate: NativeBridgeUIDelegate?

    init(webView: WKWebView) {
        self.webView = webView
        super.init()

        NativeAudioPlayer.shared.emitEvent = { [weak self] name, payload in
            self?.emitEvent(name: name, payload: payload)
        }
        NativeDownloader.shared.emitEvent = { [weak self] name, payload in
            self?.emitEvent(name: name, payload: payload)
        }
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let body = message.body as? [String: Any],
              let id = body["id"] as? Int,
              let method = body["method"] as? String else {
            return
        }
        let params = (body["params"] as? [String: Any]) ?? [:]
        handle(id: id, method: method, params: params)
    }

    private func handle(id: Int, method: String, params: [String: Any]) {
        switch method {
        case "store.get":
            let name = (params["name"] as? String) ?? ""
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let data = NativeStore.shared.getStore(name: name)
                self?.resolve(id: id, payload: data.isEmpty ? nil : data)
            }

        case "store.set":
            let name = (params["name"] as? String) ?? ""
            let value = params["value"] ?? [:]
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                NativeStore.shared.setStore(name: name, value: value)
                self?.resolve(id: id, payload: nil)
            }

        case "store.clear":
            let name = (params["name"] as? String) ?? ""
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                NativeStore.shared.clearStore(name: name)
                self?.resolve(id: id, payload: nil)
            }

        case "cookie.get":
            let key = (params["key"] as? String) ?? ""
            resolve(id: id, payload: BiuCookieStore.shared.getCookieValue(name: key))

        case "cookie.set":
            let name = (params["name"] as? String) ?? ""
            let value = (params["value"] as? String) ?? ""
            let exp = params["expirationDate"] as? Double
            BiuCookieStore.shared.setCookie(name: name, value: value, expirationDate: exp)
            resolve(id: id, payload: nil)

        case "furigana.convert":
            let text = (params["text"] as? String) ?? ""
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let rubyHTML = NativeFurigana.convert(text)
                self?.resolve(id: id, payload: rubyHTML)
            }

        case "audio.load":
            let url = (params["url"] as? String) ?? ""
            let seekTime = (params["seekTime"] as? Double) ?? 0
            let rate = Float((params["rate"] as? Double) ?? 1.0)
            let volume = Float((params["volume"] as? Double) ?? 0.5)
            let muted = (params["muted"] as? Bool) ?? false
            let loop = (params["loop"] as? Bool) ?? false
            NativeAudioPlayer.shared.load(
                urlString: url,
                seekTime: seekTime,
                rate: rate,
                volume: volume,
                muted: muted,
                loop: loop
            ) { [weak self] result in
                switch result {
                case .success:
                    self?.resolve(id: id, payload: nil)
                case .failure(let error):
                    self?.reject(id: id, message: error.localizedDescription)
                }
            }

        case "audio.play":
            NativeAudioPlayer.shared.play()
            resolve(id: id, payload: nil)

        case "audio.pause":
            NativeAudioPlayer.shared.pause()
            resolve(id: id, payload: nil)

        case "audio.clear":
            NativeAudioPlayer.shared.clear()
            resolve(id: id, payload: nil)

        case "audio.seek":
            let time = (params["time"] as? Double) ?? 0
            NativeAudioPlayer.shared.seek(to: time, emitPlayerSeek: false)
            resolve(id: id, payload: nil)

        case "audio.setRate":
            let rate = Float((params["rate"] as? Double) ?? 1.0)
            NativeAudioPlayer.shared.setRate(rate)
            resolve(id: id, payload: nil)

        case "audio.setVolume":
            let volume = Float((params["volume"] as? Double) ?? 0.5)
            NativeAudioPlayer.shared.setVolume(volume)
            resolve(id: id, payload: nil)

        case "audio.setMuted":
            let muted = (params["muted"] as? Bool) ?? false
            NativeAudioPlayer.shared.setMuted(muted)
            resolve(id: id, payload: nil)

        case "audio.setLoop":
            let loop = (params["loop"] as? Bool) ?? false
            NativeAudioPlayer.shared.setLoop(loop)
            resolve(id: id, payload: nil)

        case "audio.playbackState":
            resolve(id: id, payload: nil)

        case "audio.setMetadata":
            let title = (params["title"] as? String) ?? "Biu"
            let artist = (params["artist"] as? String) ?? ""
            let cover = (params["cover"] as? String) ?? ""
            NativeAudioPlayer.shared.setMetadata(title: title, artist: artist, cover: cover)
            resolve(id: id, payload: nil)

        case "download.getList":
            resolve(id: id, payload: NativeDownloader.shared.getList())

        case "download.add":
            let task = (params["task"] as? [String: Any]) ?? [:]
            let audioUrl = params["audioUrl"] as? String
            let videoUrl = params["videoUrl"] as? String
            NativeDownloader.shared.addTask(taskDict: task, audioUrl: audioUrl, videoUrl: videoUrl)
            resolve(id: id, payload: nil)

        case "download.pause":
            if let taskId = params["id"] as? String {
                NativeDownloader.shared.pause(id: taskId)
            }
            resolve(id: id, payload: nil)

        case "download.resume":
            if let taskId = params["id"] as? String {
                NativeDownloader.shared.resume(id: taskId)
            }
            resolve(id: id, payload: nil)

        case "download.cancel":
            if let taskId = params["id"] as? String {
                NativeDownloader.shared.cancel(id: taskId)
            }
            resolve(id: id, payload: nil)

        case "download.retry":
            if let taskId = params["id"] as? String {
                NativeDownloader.shared.retry(id: taskId)
            }
            resolve(id: id, payload: nil)

        case "download.clear":
            NativeDownloader.shared.clear()
            resolve(id: id, payload: nil)

        case "localMusic.scan":
            let dirs = (params["dirs"] as? [String]) ?? []
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let items = NativeLocalMusic.shared.scan(dirs: dirs)
                self?.resolve(id: id, payload: items)
            }

        case "localMusic.delete":
            let filePath = (params["filePath"] as? String) ?? ""
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let ok = NativeLocalMusic.shared.deleteFile(at: filePath)
                self?.resolve(id: id, payload: ok)
            }

        case "dialog.importAudio":
            DispatchQueue.main.async { [weak self] in
                self?.uiDelegate?.bridgePresentAudioImporter { selectedDir in
                    self?.resolve(id: id, payload: selectedDir)
                }
            }

        case "dialog.selectFile":
            DispatchQueue.main.async { [weak self] in
                self?.uiDelegate?.bridgePresentFilePicker { selectedPath in
                    self?.resolve(id: id, payload: selectedPath)
                }
            }

        case "dialog.shareFile":
            let path = (params["path"] as? String) ?? ""
            DispatchQueue.main.async { [weak self] in
                self?.uiDelegate?.bridgeShareLocalFile(path: path) { ok in
                    self?.resolve(id: id, payload: ok)
                }
            }

        case "dialog.shareRemoteFile":
            let urlString = (params["url"] as? String) ?? ""
            let filename = (params["filename"] as? String) ?? "cover.jpg"
            DispatchQueue.main.async { [weak self] in
                self?.uiDelegate?.bridgeShareRemoteFile(urlString: urlString, filename: filename) { ok in
                    self?.resolve(id: id, payload: ok)
                }
            }

        case "dialog.shareTextFile":
            let filename = (params["filename"] as? String) ?? "biu-settings.json"
            let content = (params["content"] as? String) ?? "{}"
            DispatchQueue.main.async { [weak self] in
                self?.uiDelegate?.bridgeShareTextFile(filename: filename, content: content) { ok in
                    self?.resolve(id: id, payload: ok)
                }
            }

        case "dialog.openDirectory":
            let path = (params["path"] as? String) ?? NativeLocalMusic.shared.musicDirectoryURL.path
            DispatchQueue.main.async { [weak self] in
                self?.uiDelegate?.bridgeOpenMusicDirectory(path: path) { ok in
                    self?.resolve(id: id, payload: ok)
                }
            }

        case "app.openExternal":
            let raw = (params["url"] as? String) ?? ""
            guard let url = URL(string: raw) else {
                resolve(id: id, payload: false)
                return
            }
            DispatchQueue.main.async { [weak self] in
                self?.uiDelegate?.bridgeOpenExternalURL(url) { ok in
                    self?.resolve(id: id, payload: ok)
                }
            }

        case "app.setTheme":
            let isDark = (params["isDark"] as? Bool) ?? false
            let bgColor = params["backgroundColor"] as? String
            let lightContent = params["lightContentStatusBar"] as? Bool
            DispatchQueue.main.async { [weak self] in
                self?.uiDelegate?.bridgeApplyTheme(
                    isDark: isDark,
                    backgroundColor: bgColor,
                    lightContentStatusBar: lightContent
                )
                self?.resolve(id: id, payload: nil)
            }

        default:
            reject(id: id, message: "Unsupported native method: \(method)")
        }
    }

    private func resolve(id: Int, payload: Any?) {
        let jsonLiteral = encodeJSONLiteral(payload)
        evaluateJS("window.__biuNativeResolve && window.__biuNativeResolve(\(id), \(jsonLiteral));")
    }

    private func reject(id: Int, message: String) {
        let jsonMsg = encodeJSONLiteral(message)
        evaluateJS("window.__biuNativeReject && window.__biuNativeReject(\(id), \(jsonMsg));")
    }

    func emitEvent(name: String, payload: Any?) {
        let nameLit = encodeJSONLiteral(name)
        let payloadLit = encodeJSONLiteral(payload)
        evaluateJS("window.__biuNativeEvent && window.__biuNativeEvent(\(nameLit), \(payloadLit));")
    }

    private func evaluateJS(_ script: String) {
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript(script, completionHandler: nil)
        }
    }

    private func encodeJSONLiteral(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else {
            return "undefined"
        }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: []),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        // Encode primitive scalars via array wrapper
        if let str = value as? String,
           let data = try? JSONSerialization.data(withJSONObject: [str], options: []),
           let arr = String(data: data, encoding: .utf8),
           arr.count >= 2 {
            return String(arr.dropFirst().dropLast())
        }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return n.boolValue ? "true" : "false"
            }
            return n.stringValue
        }
        if let b = value as? Bool {
            return b ? "true" : "false"
        }
        return "null"
    }
}
