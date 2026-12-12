import Foundation
import Network

final class LocalHTTPServer {
    static let shared = LocalHTTPServer()
    static let desktopUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"

    private let listenerQueue = DispatchQueue(label: "io.github.starryskyehk.biu.http-server")
    private let lock = NSLock()

    private var listener: NWListener?
    private(set) var port: UInt16 = 0
    private var desiredPort: UInt16?
    private var isStarting = false
    private var webDistURL: URL? {
        if let dir = Bundle.main.url(forResource: "WebDist", withExtension: nil) {
            return dir
        }
        return Bundle.main.resourceURL?.appendingPathComponent("WebDist", isDirectory: true)
    }

    var baseURLString: String {
        let currentPort = waitForPort()
        return currentPort > 0 ? "http://127.0.0.1:\(currentPort)" : ""
    }

    private init() {}

    func start() {
        lock.lock()
        if listener != nil && port > 0 {
            lock.unlock()
            return
        }
        if isStarting {
            lock.unlock()
            return
        }
        isStarting = true
        let targetPort = desiredPort
        lock.unlock()

        startListener(preferredPort: targetPort)
    }

    func ensureRunning() {
        lock.lock()
        let active = listener != nil && port > 0
        let starting = isStarting
        let targetPort = desiredPort ?? (port > 0 ? port : nil)
        lock.unlock()

        if !active && !starting {
            startListener(preferredPort: targetPort)
        }
    }

    @discardableResult
    func waitForPort(timeout: TimeInterval = 5.0) -> UInt16 {
        ensureRunning()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            lock.lock()
            let current = port
            lock.unlock()
            if current > 0 {
                return current
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        lock.lock()
        let current = port
        lock.unlock()
        return current
    }

    private func startListener(preferredPort: UInt16?) {
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        params.allowLocalEndpointReuse = true

        let nwPort: NWEndpoint.Port = preferredPort.flatMap { NWEndpoint.Port(rawValue: $0) } ?? .any
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)

        do {
            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.lock.lock()
                    if let assigned = newListener.port?.rawValue, assigned > 0 {
                        self.port = assigned
                        if self.desiredPort == nil {
                            self.desiredPort = assigned
                        }
                    }
                    self.isStarting = false
                    self.lock.unlock()
                case .failed:
                    newListener.cancel()
                    self.lock.lock()
                    if self.listener === newListener {
                        self.listener = nil
                    }
                    self.isStarting = false
                    self.lock.unlock()
                    if preferredPort != nil {
                        self.startListener(preferredPort: nil)
                    }
                case .cancelled:
                    self.lock.lock()
                    if self.listener === newListener {
                        self.listener = nil
                    }
                    self.isStarting = false
                    self.lock.unlock()
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleNewConnection(connection)
            }

            lock.lock()
            listener = newListener
            lock.unlock()

            newListener.start(queue: listenerQueue)
        } catch {
            lock.lock()
            isStarting = false
            lock.unlock()
            if preferredPort != nil {
                startListener(preferredPort: nil)
            }
        }
    }

    private func handleNewConnection(_ connection: NWConnection) {
        connection.start(queue: listenerQueue)
        readHTTPRequest(from: connection, buffer: Data()) { [weak self] request in
            guard let self else {
                connection.cancel()
                return
            }
            guard let request else {
                self.sendSimpleResponse(on: connection, status: 400, reason: "Bad Request", body: Data())
                return
            }
            self.route(request: request, on: connection)
        }
    }

    private struct HTTPRequestData {
        var method: String
        var target: String
        var headers: [String: String]
        var body: Data
    }

    private func readHTTPRequest(
        from connection: NWConnection,
        buffer: Data,
        completion: @escaping (HTTPRequestData?) -> Void
    ) {
        let separator = Data([0x0D, 0x0A, 0x0D, 0x0A])
        if let headerRange = buffer.range(of: separator) {
            let headerData = buffer.subdata(in: 0..<headerRange.lowerBound)
            guard let headerString = String(data: headerData, encoding: .utf8) else {
                completion(nil)
                return
            }
            let lines = headerString.components(separatedBy: "\r\n")
            guard let requestLine = lines.first else {
                completion(nil)
                return
            }
            let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count >= 2 else {
                completion(nil)
                return
            }
            let method = String(parts[0]).uppercased()
            let target = String(parts[1])

            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                if let colon = line.firstIndex(of: ":") {
                    let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if !key.isEmpty {
                        headers[key] = val
                    }
                }
            }

            let bodyStart = headerRange.upperBound
            let currentBody = buffer.subdata(in: bodyStart..<buffer.count)
            let expectedLength = Int(headers["content-length"] ?? "0") ?? 0

            if expectedLength > 0 && currentBody.count < expectedLength {
                readRemainingBody(
                    from: connection,
                    currentBody: currentBody,
                    expectedLength: expectedLength
                ) { fullBody in
                    completion(HTTPRequestData(method: method, target: target, headers: headers, body: fullBody))
                }
            } else {
                let finalBody = expectedLength > 0 ? Data(currentBody.prefix(expectedLength)) : currentBody
                completion(HTTPRequestData(method: method, target: target, headers: headers, body: finalBody))
            }
            return
        }

        if buffer.count > 262_144 {
            completion(nil)
            return
        }

        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                completion(nil)
                return
            }
            if let error {
                _ = error
                completion(nil)
                return
            }
            var nextBuffer = buffer
            if let data {
                nextBuffer.append(data)
            }
            if nextBuffer.isEmpty && isComplete {
                completion(nil)
                return
            }
            if isComplete && nextBuffer.range(of: separator) == nil {
                completion(nil)
                return
            }
            self.readHTTPRequest(from: connection, buffer: nextBuffer, completion: completion)
        }
    }

    private func readRemainingBody(
        from connection: NWConnection,
        currentBody: Data,
        expectedLength: Int,
        completion: @escaping (Data) -> Void
    ) {
        if currentBody.count >= expectedLength {
            completion(Data(currentBody.prefix(expectedLength)))
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, _ in
            guard let self else {
                completion(currentBody)
                return
            }
            var next = currentBody
            if let data {
                next.append(data)
            }
            if next.count >= expectedLength || isComplete {
                completion(Data(next.prefix(expectedLength)))
            } else {
                self.readRemainingBody(from: connection, currentBody: next, expectedLength: expectedLength, completion: completion)
            }
        }
    }

    private func route(request: HTTPRequestData, on connection: NWConnection) {
        if request.method == "OPTIONS" {
            sendSimpleResponse(
                on: connection,
                status: 204,
                reason: "No Content",
                headers: [
                    "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, PATCH, OPTIONS, HEAD",
                    "Access-Control-Allow-Headers": "*",
                    "Access-Control-Max-Age": "86400",
                ],
                body: Data()
            )
            return
        }

        let currentPort = port > 0 ? port : 80
        guard let components = URLComponents(string: "http://127.0.0.1:\(currentPort)" + request.target) else {
            sendSimpleResponse(on: connection, status: 400, reason: "Bad Request", body: Data())
            return
        }

        let path = components.path
        let queryItems = components.queryItems ?? []

        if path == "/__proxy__" {
            handleProxy(request: request, queryItems: queryItems, on: connection)
            return
        }

        if path == "/__media__" || path.hasPrefix("/__media__/") {
            handleMediaStream(request: request, path: path, queryItems: queryItems, on: connection)
            return
        }

        if path == "/__local__" {
            handleLocalFile(request: request, queryItems: queryItems, on: connection)
            return
        }

        handleStaticAsset(request: request, path: path, on: connection)
    }

    private func extractRemoteURL(from queryItems: [URLQueryItem]) -> URL? {
        guard var raw = queryItems.first(where: { $0.name == "url" })?.value else { return nil }
        for _ in 0..<2 {
            if let comps = URLComponents(string: raw),
               let host = comps.host,
               host == "127.0.0.1" || host == "localhost",
               comps.path == "/__proxy__" || comps.path.hasPrefix("/__media__"),
               let nested = comps.queryItems?.first(where: { $0.name == "url" })?.value {
                raw = nested
            } else {
                break
            }
        }
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    private func applyUpstreamHeaders(to urlRequest: inout URLRequest, for url: URL, callerContentType: String? = nil) {
        urlRequest.setValue(LocalHTTPServer.desktopUserAgent, forHTTPHeaderField: "User-Agent")

        let host = url.host?.lowercased() ?? ""
        if BiuCookieStore.shared.isBilibiliHost(host) {
            urlRequest.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            urlRequest.setValue("https://www.bilibili.com", forHTTPHeaderField: "Origin")
            if let cookieHeader = BiuCookieStore.shared.cookieHeader(for: url) {
                urlRequest.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            }
        } else if host.hasSuffix("music.163.com") {
            urlRequest.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
            urlRequest.setValue("https://music.163.com", forHTTPHeaderField: "Origin")
        } else if host.hasSuffix("edge.microsoft.com") {
            urlRequest.setValue("https://edge.microsoft.com", forHTTPHeaderField: "Origin")
        }

        if let callerContentType, !callerContentType.isEmpty {
            urlRequest.setValue(callerContentType, forHTTPHeaderField: "Content-Type")
        }
    }

    private func handleProxy(request: HTTPRequestData, queryItems: [URLQueryItem], on connection: NWConnection) {
        guard let targetURL = extractRemoteURL(from: queryItems) else {
            sendSimpleResponse(on: connection, status: 400, reason: "Invalid Proxy URL", body: Data())
            return
        }

        var urlRequest = URLRequest(url: targetURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        urlRequest.httpMethod = request.method
        if !request.body.isEmpty && request.method != "GET" && request.method != "HEAD" {
            urlRequest.httpBody = request.body
        }

        let skipRequestHeaders: Set<String> = [
            "host",
            "connection",
            "content-length",
            "transfer-encoding",
            "accept-encoding",
            "origin",
            "referer",
            "cookie",
            "user-agent",
        ]
        for (key, value) in request.headers where !skipRequestHeaders.contains(key.lowercased()) {
            urlRequest.setValue(value, forHTTPHeaderField: key)
        }
        applyUpstreamHeaders(to: &urlRequest, for: targetURL, callerContentType: request.headers["content-type"])

        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: config)

        let task = session.dataTask(with: urlRequest) { [weak self] data, response, error in
            defer { session.finishTasksAndInvalidate() }
            guard let self else {
                connection.cancel()
                return
            }
            if let error {
                let errData = Data("Proxy Error: \(error.localizedDescription)".utf8)
                self.sendSimpleResponse(
                    on: connection,
                    status: 502,
                    reason: "Bad Gateway",
                    headers: ["Content-Type": "text/plain; charset=utf-8"],
                    body: errData
                )
                return
            }
            guard let httpResp = response as? HTTPURLResponse else {
                self.sendSimpleResponse(on: connection, status: 502, reason: "Bad Gateway", body: Data())
                return
            }

            BiuCookieStore.shared.captureCookies(from: httpResp, url: httpResp.url ?? targetURL)

            var outHeaders: [String: String] = [:]
            let stripHeaders: Set<String> = [
                "content-encoding",
                "transfer-encoding",
                "content-length",
                "set-cookie",
                "connection",
                "keep-alive",
                "access-control-allow-origin",
                "access-control-allow-methods",
                "access-control-allow-headers",
            ]
            for (k, v) in httpResp.allHeaderFields {
                if let ks = k as? String, let vs = v as? String, !stripHeaders.contains(ks.lowercased()) {
                    outHeaders[ks] = vs
                }
            }
            let payload = request.method == "HEAD" ? Data() : (data ?? Data())
            self.sendSimpleResponse(
                on: connection,
                status: httpResp.statusCode,
                reason: HTTPURLResponse.localizedString(forStatusCode: httpResp.statusCode).capitalized,
                headers: outHeaders,
                body: payload
            )
        }
        task.resume()
    }

    private func handleMediaStream(
        request: HTTPRequestData,
        path: String,
        queryItems: [URLQueryItem],
        on connection: NWConnection
    ) {
        guard let targetURL = extractRemoteURL(from: queryItems) else {
            sendSimpleResponse(on: connection, status: 400, reason: "Invalid Media URL", body: Data())
            return
        }

        var urlRequest = URLRequest(url: targetURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        urlRequest.httpMethod = request.method == "HEAD" ? "HEAD" : "GET"
        applyUpstreamHeaders(to: &urlRequest, for: targetURL)
        urlRequest.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let range = request.headers["range"] {
            urlRequest.setValue(range, forHTTPHeaderField: "Range")
        }

        let fallbackMime = mimeTypeForMediaPath(path, fallbackURL: targetURL)
        let streamer = StreamingMediaRelay(
            connection: connection,
            isHead: request.method == "HEAD",
            fallbackMimeType: fallbackMime,
            targetURL: targetURL
        )
        streamer.start(request: urlRequest)
    }

    private func handleLocalFile(request: HTTPRequestData, queryItems: [URLQueryItem], on connection: NWConnection) {
        guard let rawPath = queryItems.first(where: { $0.name == "path" })?.value, !rawPath.isEmpty else {
            sendSimpleResponse(on: connection, status: 400, reason: "Missing path", body: Data())
            return
        }

        let fileURL = URL(fileURLWithPath: rawPath).standardizedFileURL.resolvingSymlinksInPath()
        guard isAllowedLocalSandboxURL(fileURL) else {
            sendSimpleResponse(on: connection, status: 403, reason: "Forbidden", body: Data())
            return
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue,
              let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.uint64Value else {
            sendSimpleResponse(on: connection, status: 404, reason: "Not Found", body: Data())
            return
        }

        let mime = mimeType(forExtension: fileURL.pathExtension)
        var startByte: UInt64 = 0
        var endByte: UInt64 = fileSize > 0 ? fileSize - 1 : 0
        var isRange = false

        if let rangeHeader = request.headers["range"], rangeHeader.hasPrefix("bytes="), fileSize > 0 {
            let spec = String(rangeHeader.dropFirst("bytes=".count)).split(separator: ",", maxSplits: 1).first ?? ""
            let bounds = spec.split(separator: "-", omittingEmptySubsequences: false)
            if bounds.count == 2 {
                if bounds[0].isEmpty, let suffixLen = UInt64(bounds[1]), suffixLen > 0 {
                    startByte = fileSize > suffixLen ? fileSize - suffixLen : 0
                    endByte = fileSize - 1
                    isRange = true
                } else if let s = UInt64(bounds[0]), s < fileSize {
                    startByte = s
                    if !bounds[1].isEmpty, let e = UInt64(bounds[1]) {
                        endByte = min(e, fileSize - 1)
                    } else {
                        endByte = fileSize - 1
                    }
                    isRange = endByte >= startByte
                } else {
                    sendSimpleResponse(
                        on: connection,
                        status: 416,
                        reason: "Range Not Satisfiable",
                        headers: ["Content-Range": "bytes */\(fileSize)"],
                        body: Data()
                    )
                    return
                }
            }
        }

        let contentLength = fileSize == 0 ? 0 : (endByte - startByte + 1)
        var headers: [String: String] = [
            "Content-Type": mime,
            "Accept-Ranges": "bytes",
            "Content-Length": String(contentLength),
            "Access-Control-Allow-Origin": "*",
            "Connection": "close",
        ]
        let status = isRange ? 206 : 200
        let reason = isRange ? "Partial Content" : "OK"
        if isRange {
            headers["Content-Range"] = "bytes \(startByte)-\(endByte)/\(fileSize)"
        }

        let headerBytes = buildHTTPHeader(status: status, reason: reason, headers: headers)
        connection.send(content: headerBytes, completion: .contentProcessed({ [weak self] err in
            guard err == nil, request.method != "HEAD", contentLength > 0, let self else {
                connection.send(content: nil, isComplete: true, completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }
            self.streamLocalFileChunks(
                fileURL: fileURL,
                offset: startByte,
                remaining: contentLength,
                on: connection
            )
        }))
    }

    private func streamLocalFileChunks(
        fileURL: URL,
        offset: UInt64,
        remaining: UInt64,
        on connection: NWConnection
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
                connection.cancel()
                return
            }
            defer { try? handle.close() }
            do {
                try handle.seek(toOffset: offset)
                var left = remaining
                let chunkSize = 65536
                let sem = DispatchSemaphore(value: 0)
                while left > 0 {
                    let toRead = Int(min(UInt64(chunkSize), left))
                    let data = try handle.read(upToCount: toRead) ?? Data()
                    if data.isEmpty { break }
                    left -= UInt64(data.count)
                    var sendFailed = false
                    connection.send(content: data, completion: .contentProcessed { err in
                        if err != nil {
                            sendFailed = true
                        }
                        sem.signal()
                    })
                    sem.wait()
                    if sendFailed {
                        connection.cancel()
                        return
                    }
                }
                connection.send(content: nil, isComplete: true, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            } catch {
                connection.cancel()
            }
        }
    }

    private func handleStaticAsset(request: HTTPRequestData, path: String, on connection: NWConnection) {
        guard let root = webDistURL?.standardizedFileURL else {
            let fallback = Data("WebDist bundle missing".utf8)
            sendSimpleResponse(on: connection, status: 404, reason: "Not Found", body: fallback)
            return
        }

        var cleanPath = path
        if cleanPath.hasPrefix("/") {
            cleanPath.removeFirst()
        }
        if cleanPath.isEmpty {
            cleanPath = "index.html"
        }

        var candidate = root.appendingPathComponent(cleanPath).standardizedFileURL
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        if !candidate.path.hasPrefix(rootPath) {
            sendSimpleResponse(on: connection, status: 403, reason: "Forbidden", body: Data())
            return
        }

        var isDir: ObjCBool = false
        if !FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir) || isDir.boolValue {
            if candidate.pathExtension.isEmpty {
                candidate = root.appendingPathComponent("index.html")
            }
        }

        guard let data = try? Data(contentsOf: candidate) else {
            sendSimpleResponse(on: connection, status: 404, reason: "Not Found", body: Data())
            return
        }

        let ext = candidate.pathExtension
        let mime = mimeType(forExtension: ext)
        let cacheControl = candidate.lastPathComponent == "index.html"
            ? "no-cache, no-store, must-revalidate"
            : "public, max-age=31536000"

        sendSimpleResponse(
            on: connection,
            status: 200,
            reason: "OK",
            headers: [
                "Content-Type": mime,
                "Cache-Control": cacheControl,
            ],
            body: request.method == "HEAD" ? Data() : data
        )
    }

    private func sendSimpleResponse(
        on connection: NWConnection,
        status: Int,
        reason: String,
        headers: [String: String] = [:],
        body: Data
    ) {
        var finalHeaders = headers
        finalHeaders["Access-Control-Allow-Origin"] = "*"
        finalHeaders["Content-Length"] = String(body.count)
        finalHeaders["Connection"] = "close"

        let headerData = buildHTTPHeader(status: status, reason: reason, headers: finalHeaders)
        var fullData = Data(capacity: headerData.count + body.count)
        fullData.append(headerData)
        fullData.append(body)

        connection.send(content: fullData, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func isAllowedLocalSandboxURL(_ url: URL) -> Bool {
        let fm = FileManager.default
        let candidate = url.path
        let allowedRoots = [
            fm.urls(for: .documentDirectory, in: .userDomainMask).first,
            fm.urls(for: .cachesDirectory, in: .userDomainMask).first,
            fm.temporaryDirectory,
        ].compactMap { $0?.standardizedFileURL.resolvingSymlinksInPath().path }

        return allowedRoots.contains { root in
            let prefix = root.hasSuffix("/") ? root : root + "/"
            return candidate == root || candidate.hasPrefix(prefix)
        }
    }

    private func mimeTypeForMediaPath(_ path: String, fallbackURL: URL) -> String {
        let ext = URL(fileURLWithPath: path).pathExtension
        if !ext.isEmpty && ext.lowercased() != "m4s" {
            return mimeType(forExtension: ext)
        }
        let remoteExt = fallbackURL.pathExtension
        if !remoteExt.isEmpty && remoteExt.lowercased() != "m4s" {
            return mimeType(forExtension: remoteExt)
        }
        return "audio/mp4"
    }

    private func mimeType(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs", "cjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "avif": return "image/avif"
        case "gif": return "image/gif"
        case "ico": return "image/x-icon"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        case "wasm": return "application/wasm"
        case "m4a": return "audio/mp4"
        case "mp3": return "audio/mpeg"
        case "flac": return "audio/flac"
        case "aac": return "audio/aac"
        case "wav": return "audio/wav"
        case "ogg": return "audio/ogg"
        case "opus": return "audio/opus"
        case "alac": return "audio/mp4"
        case "mp4": return "video/mp4"
        case "txt": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }
}

private func buildHTTPHeader(status: Int, reason: String, headers: [String: String]) -> Data {
    var text = "HTTP/1.1 \(status) \(reason)\r\n"
    for (k, v) in headers {
        text += "\(k): \(v)\r\n"
    }
    text += "\r\n"
    return Data(text.utf8)
}

private final class StreamingMediaRelay: NSObject, URLSessionDataDelegate {
    private let connection: NWConnection
    private let isHead: Bool
    private let fallbackMimeType: String
    private let targetURL: URL

    private let stateQueue = DispatchQueue(label: "io.github.starryskyehk.biu.media-relay")
    private var session: URLSession?
    private var dataTask: URLSessionDataTask?
    private var finished = false
    private var selfRetain: StreamingMediaRelay?

    init(connection: NWConnection, isHead: Bool, fallbackMimeType: String, targetURL: URL) {
        self.connection = connection
        self.isHead = isHead
        self.fallbackMimeType = fallbackMimeType
        self.targetURL = targetURL
        super.init()
    }

    func start(request: URLRequest) {
        selfRetain = self
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300

        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let newSession = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        self.session = newSession

        connection.stateUpdateHandler = { [weak self] state in
            if case .cancelled = state {
                self?.abort()
            } else if case .failed = state {
                self?.abort()
            }
        }

        let task = newSession.dataTask(with: request)
        self.dataTask = task
        task.resume()
    }

    private func abort() {
        stateQueue.async {
            guard !self.finished else { return }
            self.finished = true
            self.dataTask?.cancel()
            self.session?.invalidateAndCancel()
            self.connection.cancel()
            self.selfRetain = nil
        }
    }

    private func complete() {
        stateQueue.async {
            guard !self.finished else { return }
            self.finished = true
            self.session?.finishTasksAndInvalidate()
            self.connection.send(content: nil, isComplete: true, completion: .contentProcessed { _ in
                self.connection.cancel()
                self.selfRetain = nil
            })
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var redirected = request
        redirected.setValue(LocalHTTPServer.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        redirected.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let originalRange = task.originalRequest?.value(forHTTPHeaderField: "Range") {
            redirected.setValue(originalRange, forHTTPHeaderField: "Range")
        }
        if let redirectURL = redirected.url {
            let host = redirectURL.host?.lowercased() ?? ""
            if BiuCookieStore.shared.isBilibiliHost(host) {
                redirected.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
                redirected.setValue("https://www.bilibili.com", forHTTPHeaderField: "Origin")
                if let cookieHeader = BiuCookieStore.shared.cookieHeader(for: redirectURL) {
                    redirected.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
                }
            }
        }
        completionHandler(redirected)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let httpResp = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            abort()
            return
        }

        BiuCookieStore.shared.captureCookies(from: httpResp, url: targetURL)

        var outHeaders: [String: String] = [
            "Access-Control-Allow-Origin": "*",
            "Connection": "close",
            "Accept-Ranges": "bytes",
        ]

        let passThrough = ["content-length", "content-range", "accept-ranges", "etag", "last-modified"]
        var contentType: String?
        for (k, v) in httpResp.allHeaderFields {
            guard let ks = k as? String, let vs = v as? String else { continue }
            let lower = ks.lowercased()
            if lower == "content-type" {
                contentType = vs
            } else if passThrough.contains(lower) {
                outHeaders[ks] = vs
            }
        }

        let resolvedMime: String
        if let contentType = contentType?.trimmingCharacters(in: .whitespaces),
           !contentType.isEmpty,
           !contentType.lowercased().contains("application/octet-stream") {
            resolvedMime = contentType
        } else {
            resolvedMime = fallbackMimeType
        }
        outHeaders["Content-Type"] = resolvedMime

        let headerData = buildHTTPHeader(
            status: httpResp.statusCode,
            reason: HTTPURLResponse.localizedString(forStatusCode: httpResp.statusCode).capitalized,
            headers: outHeaders
        )

        let sem = DispatchSemaphore(value: 0)
        var headerSendFailed = false
        connection.send(content: headerData, completion: .contentProcessed { err in
            if err != nil {
                headerSendFailed = true
            }
            sem.signal()
        })
        sem.wait()

        if headerSendFailed {
            completionHandler(.cancel)
            abort()
            return
        }

        if isHead {
            completionHandler(.cancel)
            complete()
            return
        }

        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if data.isEmpty { return }
        let sem = DispatchSemaphore(value: 0)
        var sendFailed = false
        connection.send(content: data, completion: .contentProcessed { err in
            if err != nil {
                sendFailed = true
            }
            sem.signal()
        })
        sem.wait()

        if sendFailed {
            dataTask.cancel()
            abort()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let nsErr = error as NSError?, nsErr.code == NSURLErrorCancelled, isHead {
            complete()
            return
        }
        if error != nil {
            stateQueue.async {
                guard !self.finished else { return }
                self.finished = true
                self.session?.invalidateAndCancel()
                self.connection.cancel()
                self.selfRetain = nil
            }
            return
        }
        complete()
    }
}
