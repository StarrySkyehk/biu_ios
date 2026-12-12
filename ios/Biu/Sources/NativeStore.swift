import Foundation

final class NativeStore {
    static let shared = NativeStore()

    private let queue = DispatchQueue(label: "io.github.starryskyehk.biu.native-store")
    private let baseDir: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        baseDir = appSupport.appendingPathComponent("BiuStores", isDirectory: true)
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
    }

    func getStore(name: String) -> [String: Any] {
        queue.sync {
            let fileURL = storeFileURL(for: name)
            guard let data = try? Data(contentsOf: fileURL) else {
                return [:]
            }
            if let dict = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] {
                return dict
            }
            return [:]
        }
    }

    func setStore(name: String, value: Any) {
        queue.sync {
            let fileURL = storeFileURL(for: name)
            guard JSONSerialization.isValidJSONObject(value),
                  let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted]) else {
                return
            }
            try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: [.atomic])
        }
    }

    func clearStore(name: String) {
        queue.sync {
            let fileURL = storeFileURL(for: name)
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    private func storeFileURL(for name: String) -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let sanitized = name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let fileName = (String(sanitized).isEmpty ? "default" : String(sanitized)) + ".json"
        return baseDir.appendingPathComponent(fileName)
    }
}
