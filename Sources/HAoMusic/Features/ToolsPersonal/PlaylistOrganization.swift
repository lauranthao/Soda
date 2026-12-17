import Foundation
import SwiftUI

/// 歌单文件夹 + 置顶（本机整理，不改平台上的歌单）。
/// 文件夹是本机的分组：把歌单放进文件夹，音乐库歌单列表
/// 按文件夹折叠展示；置顶的歌单永远排在最前。
/// 键是「平台:歌单id」，五个平台的歌单互不串扰。
struct PlaylistFolder: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var createdAt: Date
}

@MainActor
final class PlaylistOrganizationStore: ObservableObject {
    static let shared = PlaylistOrganizationStore()

    @Published private(set) var folders: [PlaylistFolder] = []
    /// 歌单键 → 文件夹 id。
    @Published private(set) var assignments: [String: String] = [:]
    /// 置顶歌单键（顺序即置顶先后）。
    @Published private(set) var pinnedKeys: [String] = []

    private let defaults: UserDefaults
    private static let foldersKey = "playlistOrganization.folders.v1"
    private static let assignmentsKey = "playlistOrganization.assignments.v1"
    private static let pinnedKey = "playlistOrganization.pinned.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.foldersKey),
           let decoded = try? JSONDecoder().decode([PlaylistFolder].self, from: data) {
            folders = decoded
        }
        if let data = defaults.data(forKey: Self.assignmentsKey),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            assignments = decoded
        }
        pinnedKeys = defaults.stringArray(forKey: Self.pinnedKey) ?? []
    }

    nonisolated static func key(provider: MusicProvider, playlistID: Int) -> String {
        "\(provider.rawValue):\(playlistID)"
    }

    // MARK: - 文件夹

    @discardableResult
    func createFolder(name: String) -> PlaylistFolder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let existing = folders.first(where: { $0.name == trimmed }) { return existing }
        let folder = PlaylistFolder(id: UUID().uuidString, name: trimmed, createdAt: Date())
        folders.append(folder)
        persist()
        return folder
    }

    func renameFolder(id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].name = trimmed
        persist()
    }

    /// 删文件夹：里面的歌单回到未分组，不删歌单本身。
    func deleteFolder(id: String) {
        folders.removeAll { $0.id == id }
        assignments = assignments.filter { $0.value != id }
        persist()
    }

    func folderID(provider: MusicProvider, playlistID: Int) -> String? {
        assignments[Self.key(provider: provider, playlistID: playlistID)]
    }

    /// 移入文件夹；folderID 为 nil 表示移出到未分组。
    func assign(provider: MusicProvider, playlistID: Int, toFolder folderID: String?) {
        let key = Self.key(provider: provider, playlistID: playlistID)
        if let folderID {
            assignments[key] = folderID
        } else {
            assignments.removeValue(forKey: key)
        }
        persist()
    }

    // MARK: - 置顶

    func isPinned(provider: MusicProvider, playlistID: Int) -> Bool {
        pinnedKeys.contains(Self.key(provider: provider, playlistID: playlistID))
    }

    func togglePin(provider: MusicProvider, playlistID: Int) {
        let key = Self.key(provider: provider, playlistID: playlistID)
        if let index = pinnedKeys.firstIndex(of: key) {
            pinnedKeys.remove(at: index)
        } else {
            pinnedKeys.append(key)
        }
        persist()
    }

    // MARK: - 排序与分组（纯函数，可测）

    /// 置顶在前（按置顶先后），其余保持原顺序。
    nonisolated static func pinnedFirst<T>(
        _ items: [T],
        key: (T) -> String,
        pinnedKeys: [String]
    ) -> [T] {
        let order = Dictionary(uniqueKeysWithValues: pinnedKeys.enumerated().map { ($0.element, $0.offset) })
        let pinned = items.filter { order[key($0)] != nil }
            .sorted { (order[key($0)] ?? 0) < (order[key($1)] ?? 0) }
        let rest = items.filter { order[key($0)] == nil }
        return pinned + rest
    }

    /// 按文件夹分组：文件夹按创建顺序，组内保持原顺序；
    /// 未分组的最后。空文件夹不出现。
    nonisolated static func grouped<T>(
        _ items: [T],
        key: (T) -> String,
        folders: [PlaylistFolder],
        assignments: [String: String]
    ) -> [(folder: PlaylistFolder?, items: [T])] {
        var result: [(folder: PlaylistFolder?, items: [T])] = []
        for folder in folders {
            let members = items.filter { assignments[key($0)] == folder.id }
            if !members.isEmpty {
                result.append((folder: folder, items: members))
            }
        }
        let ungrouped = items.filter { assignments[key($0)] == nil }
        if !ungrouped.isEmpty {
            result.append((folder: nil, items: ungrouped))
        }
        return result
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(folders) {
            defaults.set(data, forKey: Self.foldersKey)
        }
        if let data = try? JSONEncoder().encode(assignments) {
            defaults.set(data, forKey: Self.assignmentsKey)
        }
        defaults.set(pinnedKeys, forKey: Self.pinnedKey)
    }
}

/// 歌单长按菜单：置顶 / 移入文件夹 / 新建文件夹。
struct PlaylistOrganizationMenu: View {
    let provider: MusicProvider
    let playlist: PlaylistSummary
    @ObservedObject private var store = PlaylistOrganizationStore.shared
    @Binding var newFolderTarget: PlaylistSummary?

    var body: some View {
        Button {
            store.togglePin(provider: provider, playlistID: playlist.id)
        } label: {
            Label(store.isPinned(provider: provider, playlistID: playlist.id) ? "取消置顶" : "置顶",
                  systemImage: store.isPinned(provider: provider, playlistID: playlist.id)
                      ? "pin.slash" : "pin")
        }
        Menu {
            ForEach(store.folders) { folder in
                Button {
                    store.assign(provider: provider, playlistID: playlist.id, toFolder: folder.id)
                } label: {
                    Label(folder.name,
                          systemImage: store.folderID(provider: provider, playlistID: playlist.id) == folder.id
                              ? "checkmark" : "folder")
                }
            }
            if store.folderID(provider: provider, playlistID: playlist.id) != nil {
                Button {
                    store.assign(provider: provider, playlistID: playlist.id, toFolder: nil)
                } label: {
                    Label("移出文件夹", systemImage: "folder.badge.minus")
                }
            }
            Divider()
            Button {
                newFolderTarget = playlist
            } label: {
                Label("新建文件夹…", systemImage: "folder.badge.plus")
            }
        } label: {
            Label("移到文件夹", systemImage: "folder")
        }
    }
}
