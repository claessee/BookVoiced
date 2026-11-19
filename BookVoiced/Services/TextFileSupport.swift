import CryptoKit
import Foundation

enum TextFileNames {
    static func safeTitle(_ title: String) -> String {
        let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:"))
        let cleaned = title.components(separatedBy: forbidden).joined(separator: " ")
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        let result = String(cleaned.prefix(140))
        return result.isEmpty || result == "." || result == ".." ? "Untitled text" : result
    }

    static func digest(_ data: Data) -> String {
        hex(SHA256.hash(data: data))
    }

    /// Hashes a file in fixed-size chunks so long audiobooks are never loaded into memory whole.
    static func digest(fileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hex(hasher.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// A listening-length guide, not a prediction of conversion time.
enum NarrationEstimate {
    static func label(characters: Int, speed: Double) -> String? {
        guard characters > 0, speed.isFinite, (0.5...2).contains(speed) else { return nil }
        let minutes = Double(characters) / (900 * speed)
        if minutes < 1 { return "under 1 min" }
        let rounded = Int(minutes.rounded())
        let hours = rounded / 60
        let remainder = rounded % 60
        if hours == 0 { return "\(rounded) min" }
        if remainder == 0 { return "\(hours) hr" }
        return "\(hours) hr \(remainder) min"
    }

    static func characterCount(in data: Data) -> Int? {
        let bytes = [UInt8](data.prefix(3))
        let text: String?
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16)
        } else {
            text = String(data: data, encoding: .utf8)
        }
        guard let text else { return nil }
        let scalars = text.unicodeScalars
        return scalars.count - (scalars.first?.value == 0xFEFF ? 1 : 0)
    }
}

struct TextFileObservation: Sendable {
    var size: Int
    var modified: Date
    var stableSince: Date
    var submitted = false
}

struct DiscoveredTextFile: Sendable {
    let name: String
    let data: Data
    let digest: String
    let characterCount: Int?
}

struct TextFolderScan: Sendable {
    var observations: [String: TextFileObservation]
    var files: [DiscoveredTextFile] = []
    var waitingForDownload = false
    var notices: [String] = []
}

/// Polling also discovers files missed during sleep, relaunch, and iCloud reconciliation.
/// File coordination and a stable size/date check precede the immutable input snapshot.
enum TextFolderScanner {
    static func scan(_ folder: URL, previous: [String: TextFileObservation], now: Date,
                     settleInterval: TimeInterval = 3) throws -> TextFolderScan {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
            .contentModificationDateKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
            .ubiquitousItemHasUnresolvedConflictsKey]
        let entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                 options: [.skipsHiddenFiles])
        var result = TextFolderScan(observations: [:])
        for file in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where file.pathExtension.lowercased() == "txt" {
            do {
                let values = try file.resourceValues(forKeys: keys)
                guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                if values.ubiquitousItemHasUnresolvedConflicts == true {
                    result.notices.append("Resolve the iCloud conflict for \(file.lastPathComponent) before narration.")
                    continue
                }
                if values.isUbiquitousItem == true, values.ubiquitousItemDownloadingStatus != .current {
                    try FileManager.default.startDownloadingUbiquitousItem(at: file)
                    result.waitingForDownload = true
                    continue
                }
                let size = values.fileSize ?? 0
                let modified = values.contentModificationDate ?? .distantPast
                let name = file.lastPathComponent
                var observation = previous[name] ?? TextFileObservation(size: size, modified: modified, stableSince: now)
                if observation.size != size || observation.modified != modified {
                    observation = TextFileObservation(size: size, modified: modified, stableSince: now)
                }
                result.observations[name] = observation
                guard !observation.submitted, now.timeIntervalSince(observation.stableSince) >= settleInterval else { continue }
                var coordinatorError: NSError?
                var readResult: Result<Data, Error>?
                NSFileCoordinator().coordinate(readingItemAt: file, options: .withoutChanges, error: &coordinatorError) { url in
                    readResult = Result { try Data(contentsOf: url) }
                }
                if let coordinatorError { throw coordinatorError }
                guard let readResult else { continue }
                let data = try readResult.get()
                let after = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                guard after.fileSize == size, after.contentModificationDate == modified, data.count == size else {
                    result.observations[name] = nil
                    continue
                }
                result.files.append(DiscoveredTextFile(name: name, data: data, digest: TextFileNames.digest(data),
                                                       characterCount: NarrationEstimate.characterCount(in: data)))
                observation.submitted = true
                result.observations[name] = observation
            } catch {
                result.notices.append("\(file.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return result
    }
}

enum FolderBookmarks {
    static func create(_ url: URL) throws -> Data {
        let access = DocumentAccess(url)
        return try withExtendedLifetime(access) {
            try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
    }

    static func resolve(_ data: Data) throws -> DocumentAccess {
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale else {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSLocalizedDescriptionKey:
                "Folder access needs to be renewed. Choose the folder again in Automatic Narration."])
        }
        return DocumentAccess(url)
    }
}
