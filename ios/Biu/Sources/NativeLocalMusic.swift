import AVFoundation
import Foundation

final class NativeLocalMusic {
    static let shared = NativeLocalMusic()

    private let supportedExtensions: Set<String> = [
        "mp3", "m4a", "aac", "flac", "wav", "ogg", "opus", "alac", "mp4", "aiff",
    ]

    var documentsDirectoryURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    var musicDirectoryURL: URL {
        documentsDirectoryURL.appendingPathComponent("BiuMusic", isDirectory: true)
    }

    private init() {}

    func ensureMusicDirectoryExists() {
        try? FileManager.default.createDirectory(at: musicDirectoryURL, withIntermediateDirectories: true)
    }

    func scan(dirs: [String]) -> [[String: Any]] {
        ensureMusicDirectoryExists()

        var searchRoots: [URL] = []
        var seenPaths = Set<String>()

        let candidates = [musicDirectoryURL.path] + dirs
        for rawDir in candidates where !rawDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let dirURL = URL(fileURLWithPath: rawDir).standardizedFileURL.resolvingSymlinksInPath()
            guard isInsideDocuments(dirURL), !seenPaths.contains(dirURL.path) else { continue }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue {
                seenPaths.insert(dirURL.path)
                searchRoots.append(dirURL)
            }
        }

        var foundFilePaths = Set<String>()
        var items: [[String: Any]] = []

        for root in searchRoots {
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .creationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for case let fileURL as URL in enumerator {
                let standardized = fileURL.standardizedFileURL.resolvingSymlinksInPath()
                guard !foundFilePaths.contains(standardized.path) else { continue }
                let ext = standardized.pathExtension.lowercased()
                guard supportedExtensions.contains(ext) else { continue }

                let resourceValues = try? standardized.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .creationDateKey])
                guard resourceValues?.isRegularFile == true else { continue }

                foundFilePaths.insert(standardized.path)
                let size = resourceValues?.fileSize ?? 0
                let createdTimeMs = Int((resourceValues?.creationDate?.timeIntervalSince1970 ?? 0) * 1000)
                let title = standardized.deletingPathExtension().lastPathComponent

                let asset = AVURLAsset(url: standardized)
                let durationSeconds = CMTimeGetSeconds(asset.duration)
                var item: [String: Any] = [
                    "id": standardized.path,
                    "path": standardized.path,
                    "dir": standardized.deletingLastPathComponent().path,
                    "title": title,
                    "size": size,
                    "format": ext.uppercased(),
                    "createdTime": createdTimeMs,
                ]
                if durationSeconds.isFinite && durationSeconds > 0 {
                    item["duration"] = durationSeconds
                }
                items.append(item)
            }
        }

        return items.sorted {
            let t0 = ($0["createdTime"] as? Int) ?? 0
            let t1 = ($1["createdTime"] as? Int) ?? 0
            return t0 > t1
        }
    }

    func deleteFile(at filePath: String) -> Bool {
        let targetURL = URL(fileURLWithPath: filePath).standardizedFileURL.resolvingSymlinksInPath()
        guard isInsideDocuments(targetURL) else {
            return false
        }
        do {
            try FileManager.default.removeItem(at: targetURL)
            return true
        } catch {
            return false
        }
    }

    func importExternalFile(at sourceURL: URL) -> String? {
        ensureMusicDirectoryExists()
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let fileName = sourceURL.lastPathComponent
        let base = sourceURL.deletingPathExtension().lastPathComponent
        let ext = sourceURL.pathExtension
        var destURL = musicDirectoryURL.appendingPathComponent(fileName)
        var counter = 1
        while FileManager.default.fileExists(atPath: destURL.path) {
            let suffix = ext.isEmpty ? "" : ".\(ext)"
            destURL = musicDirectoryURL.appendingPathComponent("\(base) (\(counter))\(suffix)")
            counter += 1
        }

        do {
            try FileManager.default.copyItem(at: sourceURL, to: destURL)
            return destURL.path
        } catch {
            return nil
        }
    }

    private func isInsideDocuments(_ url: URL) -> Bool {
        let docRoot = documentsDirectoryURL.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = docRoot.hasSuffix("/") ? docRoot : docRoot + "/"
        return url.path == docRoot || url.path.hasPrefix(prefix)
    }
}
