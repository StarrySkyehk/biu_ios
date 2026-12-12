import Foundation

final class NativeDownloader: NSObject, URLSessionDownloadDelegate {
    static let shared = NativeDownloader()

    var emitEvent: ((_ name: String, _ payload: Any?) -> Void)?

    private let storeName = "__biu_downloads__"
    private let queue = DispatchQueue(label: "io.github.starryskyehk.biu.downloader")

    private struct DownloadEntry {
        var task: [String: Any]
        var mediaURL: String
        var urlTask: URLSessionDownloadTask?
        var resumeData: Data?
    }

    private var order: [String] = []
    private var entriesMap: [String: DownloadEntry] = [:]
    private var urlTaskToId: [Int: String] = [:]
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 3600
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    private override init() {
        super.init()
        loadPersistedTasks()
    }

    func getList() -> [[String: Any]] {
        queue.sync {
            order.compactMap { entriesMap[$0]?.task }
        }
    }

    func addTask(taskDict: [String: Any], audioUrl: String?, videoUrl: String?) {
        queue.async {
            guard let id = taskDict["id"] as? String, !id.isEmpty else { return }
            let outputType = (taskDict["outputFileType"] as? String) ?? "audio"
            let chosenUrl = outputType == "video" ? (videoUrl ?? audioUrl ?? "") : (audioUrl ?? videoUrl ?? "")

            var task = taskDict
            if chosenUrl.isEmpty {
                task["status"] = "failed"
                task["error"] = "无法解析媒体下载地址"
            }

            let entry = DownloadEntry(task: task, mediaURL: chosenUrl, urlTask: nil, resumeData: nil)
            if self.entriesMap[id] == nil {
                self.order.append(id)
            }
            self.entriesMap[id] = entry
            self.persistLocked()
            self.broadcastLocked(type: "full")

            if !chosenUrl.isEmpty {
                self.startDownloadLocked(id: id)
            }
        }
    }

    func pause(id: String) {
        queue.async {
            guard var entry = self.entriesMap[id] else { return }
            if let task = entry.urlTask {
                self.urlTaskToId.removeValue(forKey: task.taskIdentifier)
                task.cancel { resumeData in
                    self.queue.async {
                        guard var latest = self.entriesMap[id] else { return }
                        latest.resumeData = resumeData
                        latest.urlTask = nil
                        latest.task["status"] = "downloadPaused"
                        self.entriesMap[id] = latest
                        self.persistLocked()
                        self.broadcastLocked(type: "update", subset: [latest.task])
                    }
                }
            } else {
                entry.task["status"] = "downloadPaused"
                self.entriesMap[id] = entry
                self.persistLocked()
                self.broadcastLocked(type: "update", subset: [entry.task])
            }
        }
    }

    func resume(id: String) {
        queue.async {
            guard let entry = self.entriesMap[id], !entry.mediaURL.isEmpty else { return }
            self.startDownloadLocked(id: id)
        }
    }

    func cancel(id: String) {
        queue.async {
            if let entry = self.entriesMap[id], let task = entry.urlTask {
                self.urlTaskToId.removeValue(forKey: task.taskIdentifier)
                task.cancel()
            }
            self.entriesMap.removeValue(forKey: id)
            self.order.removeAll { $0 == id }
            self.persistLocked()
            self.broadcastLocked(type: "full")
        }
    }

    func retry(id: String) {
        queue.async {
            guard var entry = self.entriesMap[id], !entry.mediaURL.isEmpty else { return }
            entry.resumeData = nil
            entry.task["error"] = nil
            entry.task["downloadProgress"] = 0
            self.entriesMap[id] = entry
            self.startDownloadLocked(id: id)
        }
    }

    func clear() {
        queue.async {
            for entry in self.entriesMap.values {
                entry.urlTask?.cancel()
            }
            self.urlTaskToId.removeAll()
            self.entriesMap.removeAll()
            self.order.removeAll()
            NativeStore.shared.clearStore(name: self.storeName)
            self.broadcastLocked(type: "full")
        }
    }

    private func startDownloadLocked(id: String) {
        guard var entry = entriesMap[id], let url = URL(string: entry.mediaURL) else {
            if var entry = entriesMap[id] {
                entry.task["status"] = "failed"
                entry.task["error"] = "无效的下载地址"
                entriesMap[id] = entry
                persistLocked()
                broadcastLocked(type: "update", subset: [entry.task])
            }
            return
        }

        let downloadTask: URLSessionDownloadTask
        if let resumeData = entry.resumeData {
            downloadTask = session.downloadTask(withResumeData: resumeData)
            entry.resumeData = nil
        } else {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
            request.setValue(LocalHTTPServer.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            if BiuCookieStore.shared.isBilibiliHost(url.host) {
                request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
                request.setValue("https://www.bilibili.com", forHTTPHeaderField: "Origin")
                if let cookie = BiuCookieStore.shared.cookieHeader(for: url) {
                    request.setValue(cookie, forHTTPHeaderField: "Cookie")
                }
            }
            downloadTask = session.downloadTask(with: request)
        }

        entry.urlTask = downloadTask
        entry.task["status"] = "downloading"
        entry.task["error"] = nil
        entriesMap[id] = entry
        urlTaskToId[downloadTask.taskIdentifier] = id
        persistLocked()
        broadcastLocked(type: "update", subset: [entry.task])
        downloadTask.resume()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        queue.async {
            guard let id = self.urlTaskToId[downloadTask.taskIdentifier],
                  var entry = self.entriesMap[id] else {
                return
            }
            let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : 0
            let progress = total > 0 ? min(100, Int((Double(totalBytesWritten) / Double(total)) * 100.0)) : 0
            let prevProgress = (entry.task["downloadProgress"] as? Int) ?? -1
            if total > 0 {
                entry.task["totalBytes"] = total
            }
            entry.task["downloadProgress"] = progress
            entry.task["status"] = "downloading"
            self.entriesMap[id] = entry

            if progress != prevProgress {
                self.broadcastLocked(type: "update", subset: [entry.task])
            }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let tempCopy = FileManager.default.temporaryDirectory
            .appendingPathComponent("biu-dl-\(UUID().uuidString).tmp")
        do {
            try FileManager.default.moveItem(at: location, to: tempCopy)
        } catch {
            try? FileManager.default.copyItem(at: location, to: tempCopy)
        }

        let response = downloadTask.response as? HTTPURLResponse
        let mimeType = response?.value(forHTTPHeaderField: "Content-Type")

        queue.async {
            guard let id = self.urlTaskToId[downloadTask.taskIdentifier],
                  var entry = self.entriesMap[id] else {
                try? FileManager.default.removeItem(at: tempCopy)
                return
            }
            self.urlTaskToId.removeValue(forKey: downloadTask.taskIdentifier)

            if let status = response?.statusCode, status >= 400 {
                try? FileManager.default.removeItem(at: tempCopy)
                entry.urlTask = nil
                entry.task["status"] = "failed"
                entry.task["error"] = "HTTP \(status)"
                self.entriesMap[id] = entry
                self.persistLocked()
                self.broadcastLocked(type: "update", subset: [entry.task])
                return
            }

            let ext = self.resolveExtension(task: entry.task, mediaURL: entry.mediaURL, mimeType: mimeType)
            let rawTitle = (entry.task["title"] as? String) ?? "BiuAudio"
            let destURL = self.makeUniqueMusicFileURL(title: rawTitle, ext: ext)

            do {
                NativeLocalMusic.shared.ensureMusicDirectoryExists()
                try FileManager.default.moveItem(at: tempCopy, to: destURL)
                let attrs = try? FileManager.default.attributesOfItem(atPath: destURL.path)
                if let size = (attrs?[.size] as? NSNumber)?.int64Value {
                    entry.task["totalBytes"] = size
                }
                entry.urlTask = nil
                entry.task["status"] = "completed"
                entry.task["downloadProgress"] = 100
                entry.task["savePath"] = destURL.path
                entry.task["error"] = nil
            } catch {
                try? FileManager.default.removeItem(at: tempCopy)
                entry.urlTask = nil
                entry.task["status"] = "failed"
                entry.task["error"] = error.localizedDescription
            }

            self.entriesMap[id] = entry
            self.persistLocked()
            self.broadcastLocked(type: "update", subset: [entry.task])
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }

        queue.async {
            guard let id = self.urlTaskToId[task.taskIdentifier],
                  var entry = self.entriesMap[id] else {
                return
            }
            self.urlTaskToId.removeValue(forKey: task.taskIdentifier)
            entry.urlTask = nil
            if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                entry.resumeData = resumeData
            }
            entry.task["status"] = "failed"
            entry.task["error"] = error.localizedDescription
            self.entriesMap[id] = entry
            self.persistLocked()
            self.broadcastLocked(type: "update", subset: [entry.task])
        }
    }

    private func resolveExtension(task: [String: Any], mediaURL: String, mimeType: String?) -> String {
        if (task["outputFileType"] as? String) == "video" {
            return "mp4"
        }
        let codec = ((task["audioCodecs"] as? String) ?? "").lowercased()
        if codec.contains("flac") { return "flac" }
        if codec.contains("mp3") { return "mp3" }
        if codec.contains("mp4a") || codec.contains("aac") { return "m4a" }

        let urlLower = mediaURL.lowercased()
        if urlLower.contains(".mp3") { return "mp3" }
        if urlLower.contains(".flac") { return "flac" }
        if urlLower.contains(".aac") { return "aac" }

        if let mime = mimeType?.lowercased() {
            if mime.contains("mpeg") { return "mp3" }
            if mime.contains("flac") { return "flac" }
            if mime.contains("mp4") { return "m4a" }
        }
        return "m4a"
    }

    private func makeUniqueMusicFileURL(title: String, ext: String) -> URL {
        let dir = NativeLocalMusic.shared.musicDirectoryURL
        let illegal = CharacterSet(charactersIn: "/:\\*?\"<>|\n\r\t")
        let safeBase = title.components(separatedBy: illegal).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = safeBase.isEmpty ? "BiuTrack" : String(safeBase.prefix(120))
        var candidate = dir.appendingPathComponent("\(baseName).\(ext)")
        var counter = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(baseName) (\(counter)).\(ext)")
            counter += 1
        }
        return candidate
    }

    private func broadcastLocked(type: String, subset: [[String: Any]]? = nil) {
        let data = subset ?? order.compactMap { entriesMap[$0]?.task }
        emitEvent?("download:sync", [
            "type": type,
            "data": data,
        ])
    }

    private func loadPersistedTasks() {
        let raw = NativeStore.shared.getStore(name: storeName)
        guard let list = raw["tasks"] as? [[String: Any]] else { return }
        for var task in list {
            guard let id = task["id"] as? String else { continue }
            if (task["status"] as? String) == "downloading" || (task["status"] as? String) == "waiting" {
                task["status"] = "downloadPaused"
            }
            order.append(id)
            entriesMap[id] = DownloadEntry(task: task, mediaURL: (task["_mediaURL"] as? String) ?? "", urlTask: nil, resumeData: nil)
        }
    }

    private func persistLocked() {
        let list: [[String: Any]] = order.compactMap { id in
            guard let entry = entriesMap[id] else { return nil }
            var saved = entry.task
            if !entry.mediaURL.isEmpty {
                saved["_mediaURL"] = entry.mediaURL
            }
            return saved
        }
        NativeStore.shared.setStore(name: storeName, value: ["tasks": list])
    }
}
