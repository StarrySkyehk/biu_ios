import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let window = UIWindow(windowScene: windowScene)
        let rootVC = WebViewController()
        window.rootViewController = rootVC
        window.makeKeyAndVisible()
        self.window = window

        if !connectionOptions.urlContexts.isEmpty {
            handleIncomingURLs(connectionOptions.urlContexts.map(\.url))
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        handleIncomingURLs(URLContexts.map(\.url))
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        endBackgroundTask()
        LocalHTTPServer.shared.ensureRunning()
        NativeAudioPlayer.shared.configureAudioSession()
        NativeAudioPlayer.shared.refreshNowPlayingInfo()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        BiuCookieStore.shared.persist()
        if NativeAudioPlayer.shared.isPlaying {
            beginBriefBackgroundTask()
        }
    }

    private func beginBriefBackgroundTask() {
        endBackgroundTask()
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "BiuAudioTransition") { [weak self] in
            self?.endBackgroundTask()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            self?.endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        if backgroundTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskID)
            backgroundTaskID = .invalid
        }
    }

    private func handleIncomingURLs(_ urls: [URL]) {
        for url in urls where url.isFileURL {
            _ = NativeLocalMusic.shared.importExternalFile(at: url)
        }
    }
}
