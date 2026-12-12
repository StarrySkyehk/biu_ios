import SafariServices
import UIKit
import UniformTypeIdentifiers
import WebKit

final class WebViewController: UIViewController,
    WKNavigationDelegate,
    WKUIDelegate,
    UIDocumentPickerDelegate,
    NativeBridgeUIDelegate
{
    private var webView: WKWebView!
    private var bridge: NativeBridge!
    private var currentIsDark = false
    private var lightContentStatusBarOverride: Bool?

    private var pickerCompletion: ((String?) -> Void)?
    private var pickerMode: PickerMode = .audioImport

    private enum PickerMode {
        case audioImport
        case singleFile
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        if let lightContentStatusBarOverride {
            return lightContentStatusBarOverride ? .lightContent : .darkContent
        }
        return currentIsDark ? .lightContent : .darkContent
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let port = LocalHTTPServer.shared.waitForPort()
        setupWebView(port: port)
        loadApp(port: port)
    }

    private func setupWebView(port: UInt16) {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let userContentController = WKUserContentController()
        let runtimeJSON = makeRuntimeJSON(port: port)
        let bootstrapScript = WKUserScript(
            source: "window.__BIU_IOS__ = \(runtimeJSON);",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        userContentController.addUserScript(bootstrapScript)
        config.userContentController = userContentController

        let wv = WKWebView(frame: view.bounds, configuration: config)
        wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        wv.scrollView.bounces = false
        wv.scrollView.alwaysBounceVertical = false
        wv.scrollView.alwaysBounceHorizontal = false
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        if #available(iOS 16.4, *) {
            #if DEBUG
            wv.isInspectable = true
            #endif
        }

        let nativeBridge = NativeBridge(webView: wv)
        nativeBridge.uiDelegate = self
        userContentController.add(WeakScriptMessageHandler(delegate: nativeBridge), name: "biu")

        view.addSubview(wv)
        self.webView = wv
        self.bridge = nativeBridge
    }

    private func makeRuntimeJSON(port: UInt16) -> String {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
        let deviceType = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let payload: [String: Any] = [
            "port": Int(port),
            "version": version,
            "systemVersion": UIDevice.current.systemVersion,
            "deviceType": deviceType,
            "documentsDir": NativeLocalMusic.shared.documentsDirectoryURL.path,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    private func loadApp(port: UInt16) {
        if port > 0, let url = URL(string: "http://127.0.0.1:\(port)/index.html") {
            webView.load(URLRequest(url: url))
            return
        }
        if let fileURL = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "WebDist") {
            webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        if url.host == "127.0.0.1" || url.host == "localhost" || url.isFileURL || url.scheme == "about" {
            decisionHandler(.allow)
            return
        }
        if url.scheme == "http" || url.scheme == "https" {
            openExternalURL(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        LocalHTTPServer.shared.ensureRunning()
        let port = LocalHTTPServer.shared.waitForPort()
        loadApp(port: port)
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            if url.scheme == "http" || url.scheme == "https" {
                openExternalURL(url)
            }
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    private func openExternalURL(_ url: URL) {
        if url.scheme == "http" || url.scheme == "https" {
            let safariVC = SFSafariViewController(url: url)
            safariVC.modalPresentationStyle = .pageSheet
            present(safariVC, animated: true)
        } else {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - NativeBridgeUIDelegate

    func bridgePresentAudioImporter(completion: @escaping (String?) -> Void) {
        pickerCompletion = completion
        pickerMode = .audioImport
        let types: [UTType] = [.audio, .mpeg4Audio, .mp3, .wav, .aiff, .mpeg4Movie]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        present(picker, animated: true)
    }

    func bridgePresentFilePicker(completion: @escaping (String?) -> Void) {
        pickerCompletion = completion
        pickerMode = .singleFile
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        present(picker, animated: true)
    }

    func bridgeShareLocalFile(path: String, completion: @escaping (Bool) -> Void) {
        let fileURL = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            completion(false)
            return
        }
        presentShareSheet(items: [fileURL], completion: completion)
    }

    func bridgeShareRemoteFile(urlString: String, filename: String, completion: @escaping (Bool) -> Void) {
        guard let url = URL(string: urlString) else {
            completion(false)
            return
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(LocalHTTPServer.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        if BiuCookieStore.shared.isBilibiliHost(url.host) {
            request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        }

        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        session.dataTask(with: request) { [weak self] data, _, _ in
            defer { session.finishTasksAndInvalidate() }
            guard let self, let data, !data.isEmpty else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            let safeName = filename.isEmpty ? "biu-cover.jpg" : filename
            let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(safeName)
            do {
                try data.write(to: tempURL, options: [.atomic])
                DispatchQueue.main.async {
                    let shareItem: Any = UIImage(data: data) ?? tempURL
                    self.presentShareSheet(items: [shareItem, tempURL]) { ok in
                        completion(ok)
                    }
                }
            } catch {
                DispatchQueue.main.async { completion(false) }
            }
        }.resume()
    }

    func bridgeShareTextFile(filename: String, content: String, completion: @escaping (Bool) -> Void) {
        let safeName = filename.isEmpty ? "biu-settings.json" : filename
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(safeName)
        do {
            try Data(content.utf8).write(to: tempURL, options: [.atomic])
            presentShareSheet(items: [tempURL], completion: completion)
        } catch {
            completion(false)
        }
    }

    func bridgeOpenMusicDirectory(path: String, completion: @escaping (Bool) -> Void) {
        NativeLocalMusic.shared.ensureMusicDirectoryExists()
        let docs = NativeLocalMusic.shared.musicDirectoryURL
        if let encodedPath = docs.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let filesURL = URL(string: "shareddocuments://" + encodedPath),
           UIApplication.shared.canOpenURL(filesURL) {
            UIApplication.shared.open(filesURL) { ok in
                completion(ok)
            }
            return
        }
        presentShareSheet(items: [docs], completion: completion)
    }

    func bridgeOpenExternalURL(_ url: URL, completion: @escaping (Bool) -> Void) {
        if url.scheme == "http" || url.scheme == "https" {
            openExternalURL(url)
            completion(true)
        } else {
            UIApplication.shared.open(url, options: [:]) { ok in
                completion(ok)
            }
        }
    }

    func bridgeApplyTheme(isDark: Bool, backgroundColor: String?, lightContentStatusBar: Bool?) {
        currentIsDark = isDark
        lightContentStatusBarOverride = lightContentStatusBar
        overrideUserInterfaceStyle = isDark ? .dark : .light
        if let bgColor = backgroundColor, let parsed = UIColor(cssHex: bgColor) {
            view.backgroundColor = parsed
        } else {
            view.backgroundColor = isDark ? UIColor(red: 0.07, green: 0.07, blue: 0.09, alpha: 1.0) : .systemBackground
        }
        setNeedsStatusBarAppearanceUpdate()
    }

    private func presentShareSheet(items: [Any], completion: @escaping (Bool) -> Void) {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = vc.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        vc.completionWithItemsHandler = { _, completed, _, _ in
            completion(completed || true)
        }
        present(vc, animated: true)
    }

    // MARK: - UIDocumentPickerDelegate

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        let cb = pickerCompletion
        pickerCompletion = nil
        cb?(nil)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let cb = pickerCompletion
        let mode = pickerMode
        pickerCompletion = nil

        guard !urls.isEmpty else {
            cb?(nil)
            return
        }

        switch mode {
        case .audioImport:
            var importedAny = false
            for url in urls {
                if NativeLocalMusic.shared.importExternalFile(at: url) != nil {
                    importedAny = true
                }
            }
            cb?(importedAny ? NativeLocalMusic.shared.musicDirectoryURL.path : nil)
        case .singleFile:
            cb?(urls.first?.path)
        }
    }
}

private extension UIColor {
    convenience init?(cssHex: String) {
        var cleaned = cssHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        if cleaned.count == 3 {
            cleaned = cleaned.map { "\($0)\($0)" }.joined()
        }
        guard cleaned.count == 6, let rgb = UInt64(cleaned, radix: 16) else {
            return nil
        }
        self.init(
            red: CGFloat((rgb & 0xFF0000) >> 16) / 255.0,
            green: CGFloat((rgb & 0x00FF00) >> 8) / 255.0,
            blue: CGFloat(rgb & 0x0000FF) / 255.0,
            alpha: 1.0
        )
    }
}
