import Foundation

enum HAoPaths {
    static var applicationSupport: URL {
        #if DEBUG
        if let path = Bundle.main.object(forInfoDictionaryKey: "KumoneTestingDirectory") as? String {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kumone", isDirectory: true)
    }

    /// The app's Documents folder — the one the Files app shows
    /// (UIFileSharingEnabled). Downloads mirror and ringtones live
    /// here under display names; the playable store stays in
    /// Application Support.
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    static var imageCache: URL {
        #if DEBUG
        if isOfflineUITest { return applicationSupport.appendingPathComponent("images", isDirectory: true) }
        #endif
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("sb.moe.kumone/images", isDirectory: true)
    }

    static var isOfflineUITest: Bool {
        #if DEBUG
        return Bundle.main.object(forInfoDictionaryKey: "KumoneTestingDirectory") is String
            && Bundle.main.object(forInfoDictionaryKey: "KumoneOfflineUITest") as? Bool == true
        #else
        return false
        #endif
    }

    static var networkCache: URL {
        if isOfflineUITest { return applicationSupport.appendingPathComponent("network-cache") }
        let identifier = Bundle.main.bundleIdentifier ?? "sb.moe.kumone"
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(identifier, isDirectory: true)
    }

    /// Downloaded motion-cover videos and their match index. Cache, not
    /// documents: the system may drop them and they are fetched again.
    static var motionCovers: URL {
        networkCache.appendingPathComponent("motion-covers", isDirectory: true)
    }

    static var storageRoots: [URL] {
        if isOfflineUITest { return [applicationSupport] }
        #if os(iOS)
        // These are inside this app's sandbox, including preferences,
        // URLSession data and any update IPA saved to Files.
        return FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)
            + FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
            + [FileManager.default.temporaryDirectory]
        #else
        return [applicationSupport, networkCache]
        #endif
    }

    /// Drops abandoned files from the system temporary directory: part
    /// files, joined audio, stem downloads and update IPAs that never
    /// finished. Only files untouched for longer than `olderThan` go —
    /// anything recent may still be in use. The OS may purge this
    /// directory on its own, but nothing in the app did, so it grew
    /// without bound while the storage page counted it.
    static func cleanTemporaryDirectory(olderThan: TimeInterval) {
        let cutoff = Date().addingTimeInterval(-olderThan)
        let tmp = FileManager.default.temporaryDirectory
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isDirectoryKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: tmp, includingPropertiesForKeys: Array(keys)) else { return }
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isDirectory != true,
                  let modified = values.contentModificationDate,
                  modified < cutoff else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }
}
