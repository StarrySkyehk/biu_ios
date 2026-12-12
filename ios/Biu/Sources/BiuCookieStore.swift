import Foundation
import CryptoKit

final class BiuCookieStore {
    static let shared = BiuCookieStore()

    private struct StoredCookie: Codable {
        var name: String
        var value: String
        var domain: String
        var path: String
        var expiresAt: TimeInterval?
    }

    private let storeName = "__biu_cookies__"
    private let lock = NSLock()
    private var cookies: [String: StoredCookie] = [:]
    private var isBootstrapping = false

    private let bilibiliHostSuffixes = [
        "bilibili.com",
        "bilivideo.com",
        "bilivideo.cn",
        "hdslb.com",
        "biliapi.net",
        "biliapi.com",
    ]

    private init() {
        load()
    }

    func isBilibiliHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return bilibiliHostSuffixes.contains { suffix in
            host == suffix || host.hasSuffix("." + suffix)
        }
    }

    func getCookieValue(name: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        pruneExpiredLocked()
        return cookies[name]?.value
    }

    func setCookie(name: String, value: String, expirationDate: TimeInterval? = nil, domain: String = ".bilibili.com") {
        lock.lock()
        if let exp = expirationDate, exp <= Date().timeIntervalSince1970, value.isEmpty {
            cookies.removeValue(forKey: name)
        } else if value.isEmpty && expirationDate != nil && (expirationDate ?? 0) <= Date().timeIntervalSince1970 {
            cookies.removeValue(forKey: name)
        } else {
            let effectiveExp = expirationDate ?? (Date().timeIntervalSince1970 + 86400 * 365)
            cookies[name] = StoredCookie(
                name: name,
                value: value,
                domain: domain,
                path: "/",
                expiresAt: effectiveExp
            )
        }
        let snapshot = cookies
        lock.unlock()
        saveSnapshot(snapshot)
    }

    func captureCookies(from response: HTTPURLResponse, url: URL) {
        guard isBilibiliHost(url.host) else { return }
        var headerFields: [String: String] = [:]
        for (k, v) in response.allHeaderFields {
            if let ks = k as? String, let vs = v as? String {
                headerFields[ks] = vs
            }
        }
        let parsed = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: url)
        guard !parsed.isEmpty else { return }

        lock.lock()
        let now = Date().timeIntervalSince1970
        for cookie in parsed {
            if let exp = cookie.expiresDate, exp.timeIntervalSince1970 <= now {
                cookies.removeValue(forKey: cookie.name)
            } else if cookie.value == "deleted" || cookie.value.isEmpty {
                cookies.removeValue(forKey: cookie.name)
            } else {
                cookies[cookie.name] = StoredCookie(
                    name: cookie.name,
                    value: cookie.value,
                    domain: cookie.domain.isEmpty ? ".bilibili.com" : cookie.domain,
                    path: cookie.path.isEmpty ? "/" : cookie.path,
                    expiresAt: cookie.expiresDate?.timeIntervalSince1970
                )
            }
        }
        let snapshot = cookies
        lock.unlock()
        saveSnapshot(snapshot)
    }

    func cookieHeader(for url: URL) -> String? {
        guard isBilibiliHost(url.host) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        pruneExpiredLocked()
        guard !cookies.isEmpty else { return nil }
        return cookies.values
            .sorted { $0.name < $1.name }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
    }

    func persist() {
        lock.lock()
        pruneExpiredLocked()
        let snapshot = cookies
        lock.unlock()
        saveSnapshot(snapshot)
    }

    func bootstrapBilibiliCookiesIfNeeded() {
        lock.lock()
        if isBootstrapping {
            lock.unlock()
            return
        }
        let needBuvid = cookies["buvid3"] == nil || cookies["buvid4"] == nil
        let needTicket = cookies["bili_ticket"] == nil || isExpiredLocked("bili_ticket")
        if !needBuvid && !needTicket {
            lock.unlock()
            return
        }
        isBootstrapping = true
        lock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let group = DispatchGroup()
            if needBuvid {
                group.enter()
                self.fetchBuvid {
                    group.leave()
                }
            }
            if needTicket {
                group.enter()
                self.fetchWebBiliTicket {
                    group.leave()
                }
            }
            group.notify(queue: .global(qos: .utility)) {
                self.lock.lock()
                self.isBootstrapping = false
                self.lock.unlock()
            }
        }
    }

    private func isExpiredLocked(_ name: String) -> Bool {
        guard let item = cookies[name] else { return true }
        guard let exp = item.expiresAt else { return false }
        return exp <= Date().timeIntervalSince1970
    }

    private func pruneExpiredLocked() {
        let now = Date().timeIntervalSince1970
        cookies = cookies.filter { _, cookie in
            guard let exp = cookie.expiresAt else { return true }
            return exp > now
        }
    }

    private func load() {
        let raw = NativeStore.shared.getStore(name: storeName)
        guard let listData = raw["items"] else { return }
        guard let jsonData = try? JSONSerialization.data(withJSONObject: listData),
              let decoded = try? JSONDecoder().decode([StoredCookie].self, from: jsonData) else {
            return
        }
        let now = Date().timeIntervalSince1970
        lock.lock()
        for item in decoded {
            if let exp = item.expiresAt, exp <= now { continue }
            cookies[item.name] = item
        }
        lock.unlock()
    }

    private func saveSnapshot(_ snapshot: [String: StoredCookie]) {
        let sorted = snapshot.values.sorted { $0.name < $1.name }
        guard let encoded = try? JSONEncoder().encode(sorted),
              let jsonObj = try? JSONSerialization.jsonObject(with: encoded) else {
            return
        }
        NativeStore.shared.setStore(name: storeName, value: ["items": jsonObj])
    }

    private func makeEphemeralSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }

    private func fetchBuvid(completion: @escaping () -> Void) {
        guard let url = URL(string: "https://api.bilibili.com/x/frontend/finger/spi_v2") else {
            completion()
            return
        }
        var request = URLRequest(url: url)
        request.setValue(LocalHTTPServer.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")

        makeEphemeralSession().dataTask(with: request) { [weak self] data, _, _ in
            defer { completion() }
            guard let self,
                  let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let dataObj = json["data"] as? [String: Any] else {
                return
            }
            let exp = Date().timeIntervalSince1970 + 86400 * 30
            if let b3 = dataObj["b_3"] as? String, !b3.isEmpty {
                self.setCookie(name: "buvid3", value: b3, expirationDate: exp)
            }
            if let b4 = dataObj["b_4"] as? String, !b4.isEmpty {
                self.setCookie(name: "buvid4", value: b4, expirationDate: exp)
            }
        }.resume()
    }

    private func fetchWebBiliTicket(completion: @escaping () -> Void) {
        let ts = Int(Date().timeIntervalSince1970)
        let keyData = Data("XgwSnGZ1p".utf8)
        let msgData = Data("ts\(ts)".utf8)
        let key = SymmetricKey(data: keyData)
        let mac = HMAC<SHA256>.authenticationCode(for: msgData, using: key)
        let hexSign = mac.map { String(format: "%02x", $0) }.joined()
        let csrf = getCookieValue(name: "bili_jct") ?? ""

        var comps = URLComponents(string: "https://api.bilibili.com/bapis/bilibili.api.ticket.v1.Ticket/GenWebTicket")
        comps?.queryItems = [
            URLQueryItem(name: "key_id", value: "ec02"),
            URLQueryItem(name: "hexsign", value: hexSign),
            URLQueryItem(name: "context[ts]", value: String(ts)),
            URLQueryItem(name: "csrf", value: csrf),
        ]
        guard let url = comps?.url else {
            completion()
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(LocalHTTPServer.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        request.setValue("https://www.bilibili.com", forHTTPHeaderField: "Origin")
        if let cookieHeader = cookieHeader(for: url) {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        makeEphemeralSession().dataTask(with: request) { [weak self] data, _, _ in
            defer { completion() }
            guard let self,
                  let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let dataObj = json["data"] as? [String: Any],
                  let ticket = dataObj["ticket"] as? String,
                  !ticket.isEmpty else {
                return
            }
            let ttl = (dataObj["ttl"] as? TimeInterval) ?? 259200
            let createdAt = (dataObj["created_at"] as? TimeInterval) ?? TimeInterval(ts)
            let exp = createdAt + ttl
            self.setCookie(name: "bili_ticket", value: ticket, expirationDate: exp)
            self.setCookie(name: "bili_ticket_expires", value: String(Int(exp)), expirationDate: exp)
        }.resume()
    }
}
