import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import CoreImage
import PhotosUI


struct LibraryView: View {
    // .audio alone greys out flac/aac files in the picker; list extensions too.
    static let audioTypes: [UTType] = {
        var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff]
        for ext in ["flac", "aac", "m4a", "alac", "caf", "mp4", "mov", "m4r", "aif"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        return types
    }()
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var showImport = false
    @State private var showCreate = false
    @State private var newName = ""
    @State private var message: String?
    @State private var coverTargetID: String?
    @State private var importDone = 0
    @State private var importTotal = 0
    @State private var showCoverPicker = false
    @State private var coverItem: PhotosPickerItem?
    // One route value for the whole quick-action grid. Four
    // NavigationLinks inside a single List row share the row's
    // activation: one tap pushed several destinations at once
    // (wrong page, or every page stacked). Buttons set exactly
    // one route and a single navigationDestination pushes it.
    private enum LibraryRoute: String, Identifiable {
        case liked, recent, downloads, report
        var id: String { rawValue }
    }
    @State private var route: LibraryRoute?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: SodaSpacing.lg) {
                        SodaPageHeader(eyebrow: "Soda · Library", title: "资料库",
                                       subtitle: "喜欢、歌单、下载和本地音乐都在这里。")
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: SodaSpacing.md),
                                            GridItem(.flexible(), spacing: SodaSpacing.md)], spacing: SodaSpacing.md) {
                            Button { route = .liked } label: {
                                SodaQuickAction(title: "我喜欢的音乐", detail: "点亮的歌曲", icon: "heart.fill", count: library.liked.count, emphasized: true)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button { route = .recent } label: {
                                SodaQuickAction(title: "最近播放", detail: "刚刚听过", icon: "clock.fill", count: library.recent.count)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button { route = .downloads } label: {
                                SodaQuickAction(title: "已下载 / 本地", detail: "断网也能听", icon: "arrow.down.circle.fill", count: library.downloads.count)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button { route = .report } label: {
                                SodaQuickAction(title: "听歌报告", detail: "你的听歌足迹", icon: "chart.bar.fill")
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: SodaSpacing.sm, leading: SodaLayout.inset,
                                              bottom: SodaSpacing.md, trailing: SodaLayout.inset))
                }
                .listRowBackground(Color.clear)
                Section {
                    if library.playlists.isEmpty {
                        SodaEmptyState(title: "还没有歌单", icon: "music.note.list",
                                       message: "新建一个，或导入现成歌单。")
                            .listRowSeparator(.hidden)
                    }
                    ForEach(library.playlists) { playlist in
                        NavigationLink { SongListView(title: playlist.name, songs: playlist.songs, live: .playlist(playlist.id)) } label: {
                            HStack(spacing: 12) {
                                if let coverFile = playlist.coverFile {
                                    // Cached loader, not a synchronous
                                    // file decode in the row body on
                                    // every render while scrolling.
                                    CoverImage(cover: Library.coverURL(coverFile).path)
                                        .frame(width: 52, height: 52).clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                } else if let first = playlist.songs.first {
                                    CoverView(song: first, size: 52)
                                } else {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.secondary.opacity(0.15))
                                        Image(systemName: "music.note.list").foregroundStyle(.secondary)
                                    }.frame(width: 52, height: 52)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name).lineLimit(1)
                                    Text("\(playlist.songs.count) 首").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical, 2)
                        }
                        .contextMenu {
                            Button {
                                coverTargetID = playlist.id
                                showCoverPicker = true
                            } label: { Label("更换封面", systemImage: "photo") }
                            if playlist.coverFile != nil {
                                Button(role: .destructive) {
                                    library.clearPlaylistCover(playlist.id)
                                } label: { Label("恢复默认封面", systemImage: "arrow.uturn.backward") }
                            }
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { library.playlists[$0].id }
                        ids.forEach { library.deletePlaylist($0) }
                    }
                } header: {
                    SodaSectionHeader(title: "我的歌单", subtitle: library.playlists.isEmpty ? "从这里开始整理" : "共 \(library.playlists.count) 个，长按换封面，左滑删除")
                        .textCase(nil)
                }
                .listRowBackground(Color.clear)
                Section {
                    VStack(spacing: SodaSpacing.sm) {
                        Button { showCreate = true } label: {
                            Label("新建歌单", systemImage: "plus")
                                .font(.body.weight(.semibold)).foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(sodaGradient, in: Capsule())
                        }.buttonStyle(.plain)
                        HStack(spacing: SodaSpacing.sm) {
                            Button { showImport = true } label: {
                                Label("导入歌单", systemImage: "link")
                                    .frame(maxWidth: .infinity, minHeight: SodaLayout.touchTarget)
                            }.buttonStyle(.bordered)
                            Button { presentLocalAudioPicker() } label: {
                                Label(importTotal > 0 ? "导入中 \(importDone)/\(importTotal)" : "本地音频", systemImage: "folder")
                                    .frame(maxWidth: .infinity, minHeight: SodaLayout.touchTarget)
                            }.buttonStyle(.bordered).disabled(importTotal > 0)
                        }
                        Text("删除歌单只移除列表，不会删除已下载的本地文件。")
                            .font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: SodaSpacing.md, leading: SodaLayout.inset,
                                              bottom: 110, trailing: SodaLayout.inset))
                } header: {
                    SodaSectionHeader(title: "添加音乐", subtitle: "新建、导入或添加本地文件").textCase(nil)
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .ambientBackground()
            .overlay(alignment: .top) {
                if importTotal > 0 {
                    HStack(spacing: 8) {
                        ProgressView(value: Double(importDone), total: Double(max(importTotal, 1)))
                            .frame(width: 90)
                        Text("正在导入本地音频 \(importDone)/\(importTotal)")
                            .font(.caption.weight(.medium)).monospacedDigit()
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 6)
                }
            }
            .navigationTitle("资料库")
            .navigationBarTitleDisplayMode(.inline)
            // navigationDestination(item:) is iOS 17; deployment is
            // iOS 16, so drive the same single push with isPresented.
            .navigationDestination(isPresented: Binding(
                get: { route != nil },
                set: { if !$0 { route = nil } }
            )) {
                switch route ?? .liked {
                case .liked:
                    SongListView(title: "我喜欢的音乐", songs: library.liked, live: .liked)
                case .recent:
                    SongListView(title: "最近播放", songs: library.recent, live: .recent)
                case .downloads:
                    DownloadsView()
                case .report:
                    ReportView()
                }
            }
            .sheet(isPresented: $showImport) { ImportView() }
            .photosPicker(isPresented: $showCoverPicker, selection: $coverItem, matching: .images)
            .onChange(of: coverItem) { item in
                guard let item, let target = coverTargetID else { return }
                Task { @MainActor in
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data),
                       let jpeg = image.jpegData(compressionQuality: 0.85) {
                        library.setPlaylistCover(target, jpeg: jpeg)
                    } else {
                        message = "封面读取失败，换一张试试"
                    }
                    coverItem = nil; coverTargetID = nil
                }
            }
            .alert("新建歌单", isPresented: $showCreate) {
                TextField("歌单名", text: $newName)
                Button("取消", role: .cancel) { newName = "" }
                Button("创建") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { library.addPlaylist(name: name, songs: []) }
                    newName = ""
                }
            }
            .background {
                Color.clear
                    .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                        Button("好") { message = nil }
                    } message: { Text(message ?? "") }
            }
        }
    }
    // UIKit document picker with asCopy: the system hands over a
    // copy inside the app sandbox (iCloud files are downloaded by
    // the system first), so no security-scope dance can silently
    // fail after tapping Open. The SwiftUI fileImporter stacked
    // with the sheet/alerts on this page swallowed the callback.
    private func presentLocalAudioPicker() {
        guard importTotal == 0 else { return }
        LocalAudioPicker.present(types: Self.audioTypes) { urls in
            Task { @MainActor in
                // Let the picker finish dismissing before any alert.
                try? await Task.sleep(nanoseconds: 400_000_000)
                importDone = 0; importTotal = urls.count
                var ok = 0; var failed: [String] = []
                for url in urls {
                    if await importLocal(url) { ok += 1 }
                    else { failed.append(url.lastPathComponent) }
                    importDone += 1
                }
                importTotal = 0; importDone = 0
                message = failed.isEmpty
                    ? "已导入 \(ok) 个文件，在「已下载 / 本地」里"
                    : "导入成功 \(ok) 个，失败 \(failed.count) 个：\(failed.joined(separator: "、"))"
            }
        }
    }
    private func libraryRow(_ title: String, icon: String, color: Color, count: Int?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(LinearGradient(colors: [color.opacity(0.85), color],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .shadow(color: color.opacity(0.30), radius: 5, y: 2)
            Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
            Spacer()
            if let count {
                Text("\(count)").font(.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
        }.padding(.vertical, 3)
        .contentShape(Rectangle())
    }
    @MainActor
    func importLocal(_ url: URL) async -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var ext = url.pathExtension.lowercased()
        if ext.isEmpty { ext = "m4a" }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var dest = dir.appendingPathComponent(url.lastPathComponent)
        if dest.pathExtension.isEmpty { dest = dest.appendingPathExtension(ext) }
        if FileManager.default.fileExists(atPath: dest.path) {
            // Second-resolution stamps collide inside one batch;
            // a short unique suffix never overwrites a sibling.
            let stem = url.deletingPathExtension().lastPathComponent
            dest = dir.appendingPathComponent(
                "\(stem)-\(UUID().uuidString.prefix(8)).\(ext)")
        }
        // The picker already copied the file into our sandbox;
        // move it into Downloads (copy as fallback).
        let copied: Bool = await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if (try? FileManager.default.copyItem(at: url, to: dest)) != nil { return true }
            if let data = try? Data(contentsOf: url), !data.isEmpty {
                return (try? data.write(to: dest, options: .atomic)) != nil
            }
            return false
        }.value
        guard copied else { return false }
        // A file the player cannot decode must not import as a
        // song that only fails on tap: check playability now,
        // transcode what the system can read but not stream,
        // and report the rest as a failed import.
        var playableDest = dest
        let probe = AVURLAsset(url: dest)
        let isPlayable = (try? await probe.load(.isPlayable)) ?? false
        let hasAudio = ((try? await probe.loadTracks(
            withMediaType: .audio)) ?? []).isEmpty == false
        if !isPlayable || !hasAudio {
            // Unique output name: deleting a same-name .m4a first
            // destroyed an existing download when conversion then
            // failed.
            let converted = dir.appendingPathComponent(
                dest.deletingPathExtension().lastPathComponent
                    + "-" + String(UUID().uuidString.prefix(8)) + ".m4a")
            let session = AVAssetExportSession(
                asset: probe, presetName: AVAssetExportPresetAppleM4A)
            var convertedOK = false
            if let session {
                session.outputURL = converted
                session.outputFileType = .m4a
                convertedOK = await withCheckedContinuation { cont in
                    session.exportAsynchronously {
                        cont.resume(returning: session.status == .completed)
                    }
                }
            }
            if convertedOK,
               FileManager.default.fileExists(atPath: converted.path) {
                try? FileManager.default.removeItem(at: dest)
                playableDest = converted
            } else {
                try? FileManager.default.removeItem(at: dest)
                try? FileManager.default.removeItem(at: converted)
                return false
            }
        }
        var name = url.deletingPathExtension().lastPathComponent
        var artist = "本地"
        var album = ""
        var cover: String? = nil
        var durationMS = 0
        let asset = AVURLAsset(url: playableDest)
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                if item.commonKey == .commonKeyTitle,
                   let v = try? await item.load(.stringValue), !v.isEmpty { name = v }
                if item.commonKey == .commonKeyArtist,
                   let v = try? await item.load(.stringValue), !v.isEmpty { artist = v }
                if item.commonKey == .commonKeyAlbumName,
                   let v = try? await item.load(.stringValue), !v.isEmpty { album = v }
                if item.commonKey == .commonKeyArtwork,
                   let data = try? await item.load(.dataValue), !data.isEmpty {
                    // Embedded cover saved beside the downloads so
                    // rows and the player can show it offline.
                    let dir = FileManager.default.urls(
                        for: .documentDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("local-covers", isDirectory: true)
                    try? FileManager.default.createDirectory(
                        at: dir, withIntermediateDirectories: true)
                    let file = dir.appendingPathComponent(
                        playableDest.deletingPathExtension().lastPathComponent + ".jpg")
                    if (try? data.write(to: file, options: .atomic)) != nil {
                        cover = file.path
                    }
                }
            }
        }
        if let d = try? await asset.load(.duration), d.isNumeric {
            durationMS = Int(CMTimeGetSeconds(d) * 1000)
        }
        // "歌手 - 歌名" file names with no embedded tags: split
        // so the online match has a real title and artist.
        if artist == "本地" {
            for separator in [" - ", " – ", " — "] {
                let parts = name.components(separatedBy: separator)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                if parts.count == 2 {
                    artist = parts[0]; name = parts[1]
                    break
                }
            }
        }
        var song = Song(name: name, artist: artist, album: album, cover: cover,
                        durationMS: durationMS,
                        platform: .local, handle: playableDest.lastPathComponent,
                        localFile: playableDest.lastPathComponent)
        // Whatever the file itself does not carry (cover, album,
        // artist) is filled from an online same-song match.
        song = await SearchService.enrichLocal(song)
        library.addDownload(song)
        return true
    }
}

struct SongListView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @State private var downloading = false
    @State private var downloadDone = 0
    @State private var downloadTotal = 0
    @State private var message: String?
    let title: String; let songs: [Song]
    // Library-backed lists must read current library data, not
    // the snapshot captured when the row was tapped: unliking or
    // adding a song inside the page otherwise never shows until
    // the page is reopened. Search/album/artist pages keep the
    // static list they were handed.
    enum LiveSource {
        case liked, recent, playlist(String)
    }
    var live: LiveSource? = nil
    private var liveSongs: [Song] {
        switch live {
        case .liked: return library.liked
        case .recent: return library.recent
        case .playlist(let id):
            return library.playlists.first { $0.id == id }?.songs ?? []
        case nil: return songs
        }
    }
    private var displayTitle: String {
        if case .playlist(let id) = live,
           let name = library.playlists.first(where: { $0.id == id })?.name {
            return name
        }
        return title
    }
    var cover: String? = nil
    var subtitle: String? = nil
    var circular = false
    var albumStyle = false
    var loadingMore = false
    var body: some View {
        Group {
            if liveSongs.isEmpty {
                SodaEmptyState(title: "还没有歌曲", icon: "music.note", message: "收藏或添加歌曲后会出现在这里。").frame(maxHeight: .infinity)
            } else {
                List {
                    Section {
                        DetailHero(cover: cover ?? liveSongs.first?.cover, title: displayTitle,
                                   subtitle: subtitle,
                                   metadata: "\(liveSongs.count) 首歌曲",
                                   circular: circular) {
                            PlayShuffleActions(songs: liveSongs)
                        }
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets())
                    }
                    .listRowBackground(Color.clear)
                    if downloading {
                        Section {
                            let current = max(0, liveSongs.compactMap { player.downloadProgress[$0.id] }.first ?? 0)
                            let overall = downloadTotal > 0
                                ? (Double(downloadDone) + current) / Double(downloadTotal) : 0
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("批量下载 \(downloadDone)/\(downloadTotal) 首")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text("\(Int(overall * 100))%")
                                        .font(.subheadline).monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                                ProgressView(value: overall)
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                    Section {
                        SodaSectionHeader(title: albumStyle ? "曲目" : "歌曲", subtitle: "共 \(liveSongs.count) 首，点一首直接播放")
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: SodaSpacing.md, leading: SodaLayout.inset,
                                                      bottom: SodaSpacing.sm, trailing: SodaLayout.inset))
                        if albumStyle {
                            ForEach(Array(liveSongs.enumerated()),
                                    id: \.offset) { i, song in
                                SongRow(song: song, list: liveSongs, index: i + 1)
                            }
                        } else {
                            ForEach(Array(liveSongs.enumerated()), id: \.offset) { _, song in
                                SongRow(song: song, list: liveSongs)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    if loadingMore {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在加载全部歌曲…")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                    Color.clear.frame(height: 90).listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }.listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .ambientBackground()
        .navigationTitle(displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if albumStyle {
                        Button {
                            library.addPlaylist(name: displayTitle, songs: liveSongs)
                            message = "整张专辑已收藏到我的歌单"
                        } label: { Label("收藏整张专辑", systemImage: "heart") }
                    }
                    Button { batchDownload() } label: {
                        Label(downloading ? "下载中 \(downloadDone)/\(downloadTotal) · \(downloadTotal > 0 ? Int(Double(downloadDone) / Double(downloadTotal) * 100) : 0)%" : "批量下载全部",
                              systemImage: "arrow.down.circle")
                    }.disabled(downloading)
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
    }
    private func batchDownload() {
        let pending = liveSongs.filter { song in
            song.localFile == nil && !library.downloads.contains { $0.id == song.id }
        }
        guard !pending.isEmpty else { message = "这个歌单已经全部下载过了"; return }
        downloading = true; downloadDone = 0; downloadTotal = pending.count
        Task {
            var failed = 0
            for song in pending {
                do { library.addDownload(try await player.download(song)) }
                catch { failed += 1 }
                downloadDone += 1
            }
            downloading = false
            message = failed == 0
                ? "全部下载完成，共 \(pending.count) 首"
                : "下载完成：成功 \(pending.count - failed) 首，失败 \(failed) 首，失败的可以单独重试"
        }
    }
}

struct DownloadsView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    var body: some View {
        Group {
            if !player.downloadSongs.isEmpty {
                List {
                    Section {
                        ForEach(Array(player.downloadSongs.values), id: \.id) { song in
                            SongRow(song: song, list: Array(player.downloadSongs.values))
                        }
                    } header: { SodaSectionHeader(title: "下载中", subtitle: "完成后自动进入本地").textCase(nil) }
                    .listRowBackground(Color.clear)
                    if !library.downloads.isEmpty {
                        Section {
                            ForEach(Array(library.downloads.enumerated()), id: \.offset) { _, song in SongRow(song: song, list: library.downloads) }
                        } header: { SodaSectionHeader(title: "已下载 / 本地", subtitle: "共 \(library.downloads.count) 首").textCase(nil) }
                        .listRowBackground(Color.clear)
                    }
                }.listStyle(.plain)
                .scrollContentBackground(.hidden)
            } else if library.downloads.isEmpty {
                SodaEmptyState(title: "还没有本地歌曲", icon: "arrow.down.circle", message: "下载的歌和导入的音频都在这里，断网也能听。").frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(library.downloads.enumerated()), id: \.offset) { _, song in SongRow(song: song, list: library.downloads) }
                        .onDelete { offsets in
                            let songs = offsets.map { library.downloads[$0] }
                            songs.forEach { library.deleteDownload($0) }
                        }
                        .listRowBackground(Color.clear)
                }.listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .ambientBackground()
        .navigationTitle("已下载 / 本地")
    }
}

struct ImportView: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var library: Library
    @State private var text = ""
    @State private var busy = false
    @State private var message: String?
    @State private var imported: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("粘贴歌单链接或歌曲文本") {
                    TextEditor(text: $text).frame(minHeight: 140)
                        .scrollContentBackground(.hidden)
                    Text("支持主流音乐服务公开歌单链接；文本每行一首「歌名 - 歌手」。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
                Button(busy ? "导入中…" : "一键导入") {
                    busy = true
                    Task {
                        do {
                            let playlist = try await SearchService.importPlaylist(text)
                            library.addPlaylist(name: playlist.name, songs: playlist.songs)
                            let dropped = playlist.importDropped ?? 0
                            imported = dropped > 0
                                ? "已导入「\(playlist.name)」\(playlist.songs.count) 首，有 \(dropped) 首没读进来。"
                                : "已导入「\(playlist.name)」\(playlist.songs.count) 首。"
                        } catch { message = error.localizedDescription }
                        busy = false
                    }
                }.disabled(busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .ambientBackground()
            .navigationTitle("导入歌单")
            .toolbar { Button("取消") { dismiss() } }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") { message = nil }
            } message: { Text(message ?? "") }
            .alert("导入完成", isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })) {
                Button("好") { imported = nil; dismiss() }
            } message: { Text(imported ?? "") }
        }
    }
}

// Mini player and player page follow Apple-mode layout values:
// mini 30pt cover / 12pt title / 44pt controls / 2pt progress line;
// player inset 24, controls width min(available-16, 420), metric scale
// clamped 0.95...1.15, scrubber 52, transport 82, volume 32, utility 50,
// gaps 24 / 36 / 4 (all scaled).

private struct MiniControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .opacity(configuration.isPressed ? 0.62 : 1.0)
            .animation(configuration.isPressed
                ? .spring(response: 0.23, dampingFraction: 0.7)
                : .spring(response: 0.22, dampingFraction: 0.7),
                value: configuration.isPressed)
    }
}

private struct MiniProgress: View {
    @ObservedObject var clock: PlaybackClock
    var body: some View {
        // Visible track + fill, inset from the capsule edges: a bare
        // 2pt line flush with the bottom edge was clipped by the
        // rounded accessory surface and read as no progress bar.
        GeometryReader { geo in
            let fraction = clock.duration > 0
                ? min(max(clock.position / clock.duration, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.16))
                Capsule().fill(sodaGradient)
                    .frame(width: max(geo.size.width * fraction, fraction > 0 ? 3 : 0))
            }
        }
        .frame(height: 3)
    }
}

struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    let open: () -> Void
    var inline = false
    var body: some View {
        if let song = player.current {
            content(song)
        }
    }
    @ViewBuilder private func content(_ song: Song) -> some View {
        if #available(iOS 26.0, *) {
            // System accessory owns the glass surface; no own background.
            bar(song, inline: inline)
        } else {
            bar(song, inline: false)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
                .padding(.horizontal, 12)
        }
    }
    private func bar(_ song: Song, inline: Bool) -> some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(alignment: .top, spacing: 8) {
                    CoverImage(cover: song.cover)
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.name)
                            .font(inline ? .caption2.weight(.semibold)
                                         : .system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(player.isLoading ? "加载中…" : song.artist)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .contentShape(Rectangle())
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(song.name)，\(song.artist)")
            .accessibilityHint("打开正在播放")
            if !inline {
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(MiniControlButtonStyle())
                .accessibilityLabel("上一首")
            }
            Button { player.toggle() } label: {
                Group {
                    if player.isLoading {
                        ProgressView().progressViewStyle(.circular)
                            .tint(.primary).controlSize(.small)
                    } else if #available(iOS 17.0, *) {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                    }
                }
                .foregroundStyle(.primary)
                .background(Circle().fill(Color.primary.opacity(0.08)))
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(MiniControlButtonStyle())
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            if !inline {
                Button { player.next() } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(MiniControlButtonStyle())
                .accessibilityLabel("下一首")
            }
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .padding(.top, 4).padding(.bottom, 9)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            MiniProgress(clock: player.clock)
                .padding(.horizontal, 14)
                .padding(.bottom, 3)
        }
        .simultaneousGesture(DragGesture(minimumDistance: 8).onEnded { value in
            if value.translation.height < -24 { open() }
        })
    }
}

