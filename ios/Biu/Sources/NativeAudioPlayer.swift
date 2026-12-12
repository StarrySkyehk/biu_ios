import AVFoundation
import Foundation
import MediaPlayer
import UIKit

final class NativeAudioPlayer {
    static let shared = NativeAudioPlayer()

    var emitEvent: ((_ name: String, _ payload: Any?) -> Void)?

    private let stateQueue = DispatchQueue(label: "io.github.starryskyehk.biu.audio-player")
    private var player: AVPlayer?
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var timeObserver: Any?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?

    private var pendingLoadCompletion: ((Result<Void, Error>) -> Void)?
    private var loadGeneration: Int = 0

    private var currentURL: URL?
    private var targetRate: Float = 1.0
    private var targetVolume: Float = 0.5
    private var targetMuted: Bool = false
    private var isLoopEnabled: Bool = false
    private var shouldPlayAfterInterruption: Bool = false
    private(set) var isPlaying: Bool = false

    private var metadataTitle: String = "Biu"
    private var metadataArtist: String = ""
    private var metadataCover: String = ""
    private var metadataArtwork: MPMediaItemArtwork?
    private let artworkCache = NSCache<NSString, UIImage>()
    private var commandsConfigured = false

    private init() {
        setupSessionNotifications()
        setupRemoteCommands()
    }

    func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
            try session.setActive(true)
        } catch {
            // Best effort fallback without policy
            try? session.setCategory(.playback, mode: .default, options: [])
            try? session.setActive(true)
        }
    }

    private func setupSessionNotifications() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let info = notification.userInfo,
                  let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
                return
            }

            switch type {
            case .began:
                self.shouldPlayAfterInterruption = self.isPlaying
                self.player?.pause()
                self.isPlaying = false
                self.emitEvent?("audio:pause", nil)
                self.refreshNowPlayingInfo()
            case .ended:
                let optionsRaw = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                if options.contains(.shouldResume) && self.shouldPlayAfterInterruption {
                    self.configureAudioSession()
                    self.play()
                }
                self.shouldPlayAfterInterruption = false
            @unknown default:
                break
            }
        }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let info = notification.userInfo,
                  let rawReason = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else {
                return
            }
            if reason == .oldDeviceUnavailable {
                self.pause()
            }
        }
    }

    private func setupRemoteCommands() {
        guard !commandsConfigured else { return }
        commandsConfigured = true

        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            self.play()
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            self.pause()
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            if self.isPlaying {
                self.pause()
            } else {
                self.play()
            }
            return .success
        }

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            self?.emitEvent?("player:command", "next")
            return .success
        }

        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            self?.emitEvent?("player:command", "prev")
            return .success
        }

        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self, let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            self.seek(to: posEvent.positionTime, emitPlayerSeek: true)
            return .success
        }
    }

    func load(
        urlString: String,
        seekTime: Double,
        rate: Float,
        volume: Float,
        muted: Bool,
        loop: Bool,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        DispatchQueue.main.async {
            self.loadOnMain(
                urlString: urlString,
                seekTime: seekTime,
                rate: rate,
                volume: volume,
                muted: muted,
                loop: loop,
                completion: completion
            )
        }
    }

    private func loadOnMain(
        urlString: String,
        seekTime: Double,
        rate: Float,
        volume: Float,
        muted: Bool,
        loop: Bool,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        configureAudioSession()

        guard let url = URL(string: urlString) else {
            completion(.failure(NSError(
                domain: "BiuAudio",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "NotSupportedError: Invalid media URL"]
            )))
            return
        }

        // Complete any previous pending load cleanly
        if let prev = pendingLoadCompletion {
            pendingLoadCompletion = nil
            prev(.failure(NSError(
                domain: "BiuAudio",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "AbortError: Interrupted by new load"]
            )))
        }

        cleanupObservers()
        loadGeneration += 1
        let activeGen = loadGeneration

        currentURL = url
        targetRate = max(0.1, rate)
        targetVolume = max(0, min(1, volume))
        targetMuted = muted
        isLoopEnabled = loop
        pendingLoadCompletion = completion

        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 12

        if player == nil {
            player = AVPlayer(playerItem: item)
            player?.automaticallyWaitsToMinimizeStalling = true
        } else {
            player?.pause()
            player?.replaceCurrentItem(with: item)
        }

        player?.volume = targetVolume
        player?.isMuted = targetMuted
        isPlaying = false

        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
            DispatchQueue.main.async {
                guard let self, self.loadGeneration == activeGen else { return }
                switch observedItem.status {
                case .readyToPlay:
                    let duration = observedItem.duration.seconds
                    if duration.isFinite && duration > 0 {
                        self.emitEvent?("audio:loadedmetadata", ["duration": duration])
                        self.emitEvent?("audio:durationchange", ["duration": duration])
                    } else {
                        self.emitEvent?("audio:loadedmetadata", [:])
                    }
                    if seekTime > 0 {
                        let target = CMTime(seconds: seekTime, preferredTimescale: 1000)
                        self.player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                    }
                    self.refreshNowPlayingInfo()
                    if let done = self.pendingLoadCompletion {
                        self.pendingLoadCompletion = nil
                        done(.success(()))
                    }
                case .failed:
                    let message = observedItem.error?.localizedDescription ?? "Failed to decode media stream"
                    self.emitEvent?("audio:error", ["message": message])
                    if let done = self.pendingLoadCompletion {
                        self.pendingLoadCompletion = nil
                        done(.failure(NSError(
                            domain: "BiuAudio",
                            code: -3,
                            userInfo: [NSLocalizedDescriptionKey: "NotSupportedError: \(message)"]
                        )))
                    }
                default:
                    break
                }
            }
        }

        if let player {
            timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
                DispatchQueue.main.async {
                    guard let self, self.loadGeneration == activeGen else { return }
                    switch p.timeControlStatus {
                    case .waitingToPlayAtSpecifiedRate:
                        if self.isPlaying {
                            self.emitEvent?("audio:waiting", nil)
                        }
                    case .playing:
                        self.isPlaying = true
                        self.emitEvent?("audio:playing", nil)
                        self.refreshNowPlayingInfo()
                    case .paused:
                        break
                    @unknown default:
                        break
                    }
                }
            }

            let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
            timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
                guard let self, self.loadGeneration == activeGen else { return }
                let sec = time.seconds
                if sec.isFinite && sec >= 0 {
                    self.emitEvent?("audio:timeupdate", ["currentTime": sec])
                    if let dur = self.player?.currentItem?.duration.seconds, dur.isFinite && dur > 0 {
                        self.emitEvent?("audio:durationchange", ["duration": dur])
                    }
                    self.refreshNowPlayingInfo(elapsed: sec)
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.loadGeneration == activeGen else { return }
            if self.isLoopEnabled {
                self.player?.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                    guard let self else { return }
                    self.player?.playImmediately(atRate: self.targetRate)
                    self.isPlaying = true
                    self.emitEvent?("audio:timeupdate", ["currentTime": 0])
                    self.refreshNowPlayingInfo(elapsed: 0)
                }
            } else {
                self.isPlaying = false
                self.emitEvent?("audio:ended", nil)
                self.refreshNowPlayingInfo()
            }
        }
    }

    func play() {
        DispatchQueue.main.async {
            guard let player = self.player, player.currentItem != nil else { return }
            self.configureAudioSession()
            if player.currentItem?.status == .readyToPlay {
                player.playImmediately(atRate: self.targetRate)
            } else {
                player.play()
                if self.targetRate != 1.0 {
                    player.rate = self.targetRate
                }
            }
            self.isPlaying = true
            self.emitEvent?("audio:play", nil)
            self.refreshNowPlayingInfo()
        }
    }

    func pause() {
        DispatchQueue.main.async {
            self.player?.pause()
            self.isPlaying = false
            self.emitEvent?("audio:pause", nil)
            self.refreshNowPlayingInfo()
        }
    }

    func clear() {
        DispatchQueue.main.async {
            if let pending = self.pendingLoadCompletion {
                self.pendingLoadCompletion = nil
                pending(.failure(NSError(
                    domain: "BiuAudio",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "AbortError: Cleared"]
                )))
            }
            self.loadGeneration += 1
            self.cleanupObservers()
            self.player?.pause()
            self.player?.replaceCurrentItem(with: nil)
            self.isPlaying = false
            self.currentURL = nil
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
    }

    func seek(to time: Double, emitPlayerSeek: Bool = false) {
        DispatchQueue.main.async {
            let safeTime = max(0, time.isFinite ? time : 0)
            let cm = CMTime(seconds: safeTime, preferredTimescale: 1000)
            self.player?.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                guard let self, finished else { return }
                self.emitEvent?("audio:seeked", ["currentTime": safeTime])
                self.emitEvent?("audio:timeupdate", ["currentTime": safeTime])
                if emitPlayerSeek {
                    self.emitEvent?("player:seek", ["time": safeTime])
                }
                self.refreshNowPlayingInfo(elapsed: safeTime)
            }
        }
    }

    func setRate(_ rate: Float) {
        DispatchQueue.main.async {
            let safeRate = max(0.1, rate.isFinite ? rate : 1.0)
            self.targetRate = safeRate
            if self.isPlaying {
                self.player?.rate = safeRate
            }
            self.emitEvent?("audio:ratechange", ["rate": Double(safeRate)])
            self.refreshNowPlayingInfo()
        }
    }

    func setVolume(_ volume: Float) {
        DispatchQueue.main.async {
            let safeVol = max(0, min(1, volume.isFinite ? volume : 1.0))
            self.targetVolume = safeVol
            self.player?.volume = safeVol
        }
    }

    func setMuted(_ muted: Bool) {
        DispatchQueue.main.async {
            self.targetMuted = muted
            self.player?.isMuted = muted
        }
    }

    func setLoop(_ loop: Bool) {
        DispatchQueue.main.async {
            self.isLoopEnabled = loop
        }
    }

    func setMetadata(title: String, artist: String, cover: String) {
        DispatchQueue.main.async {
            self.metadataTitle = title.isEmpty ? "Biu" : title
            self.metadataArtist = artist
            let previousCover = self.metadataCover
            self.metadataCover = cover
            if cover.isEmpty {
                self.metadataArtwork = nil
            } else if cover != previousCover {
                self.loadArtwork(from: cover)
            }
            self.refreshNowPlayingInfo()
        }
    }

    func refreshNowPlayingInfo(elapsed: Double? = nil) {
        DispatchQueue.main.async {
            guard self.player?.currentItem != nil else { return }
            var info: [String: Any] = [
                MPMediaItemPropertyTitle: self.metadataTitle,
                MPMediaItemPropertyArtist: self.metadataArtist,
                MPNowPlayingInfoPropertyPlaybackRate: self.isPlaying ? Double(self.targetRate) : 0.0,
                MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(self.targetRate),
            ]
            if let duration = self.player?.currentItem?.duration.seconds, duration.isFinite && duration > 0 {
                info[MPMediaItemPropertyPlaybackDuration] = duration
            }
            if let elapsed {
                info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
            } else if let current = self.player?.currentTime().seconds, current.isFinite && current >= 0 {
                info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = current
            }
            if let artwork = self.metadataArtwork {
                info[MPMediaItemPropertyArtwork] = artwork
            }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    private func loadArtwork(from coverString: String) {
        if let cached = artworkCache.object(forKey: coverString as NSString) {
            metadataArtwork = MPMediaItemArtwork(boundsSize: cached.size) { _ in cached }
            refreshNowPlayingInfo()
            return
        }

        let targetURL: URL?
        if coverString.hasPrefix("http://") || coverString.hasPrefix("https://") {
            targetURL = URL(string: coverString)
        } else if coverString.hasPrefix("/") {
            targetURL = URL(fileURLWithPath: coverString)
        } else {
            targetURL = nil
        }
        guard let url = targetURL else { return }

        if url.isFileURL {
            if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
                artworkCache.setObject(img, forKey: coverString as NSString)
                metadataArtwork = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
                refreshNowPlayingInfo()
            }
            return
        }

        var request = URLRequest(url: url, timeoutInterval: 15)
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
            guard let self, let data, let image = UIImage(data: data) else { return }
            self.artworkCache.setObject(image, forKey: coverString as NSString)
            DispatchQueue.main.async {
                guard self.metadataCover == coverString else { return }
                self.metadataArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.refreshNowPlayingInfo()
            }
        }.resume()
    }

    private func cleanupObservers() {
        statusObservation?.invalidate()
        statusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
    }
}
