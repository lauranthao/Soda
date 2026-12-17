import SwiftUI

/// 一起听房间页.
///
/// Presented from the player "…" menu. Three states, one sheet, no
/// dead ends:
/// - Not logged in to NetEase → a login section whose button opens
///   the unified login sheet (the menu already gates this, but the
///   sheet must still work if the login lapses while it is open).
/// - In no room → create a room (needs a song playing; the button is
///   disabled with an explanation otherwise) or join one by pasting
///   an invitation link.
/// - In a room → now playing, sync status, members, invite, leave.
///   Leaving never stops local playback.
struct ListenTogetherView: View {
    @ObservedObject private var store = ListenTogetherStore.shared
    @ObservedObject private var player = PlayerService.shared

    @Environment(\.dismiss) private var dismiss

    @State private var invitationText = ""
    @State private var showsLeaveConfirmation = false
    @State private var showsLogin = false

    var body: some View {
        NavigationStack {
            List {
                if let room = store.room {
                    activeRoomContent(room)
                } else if ListenTogetherStore.isNetEaseLoggedIn {
                    inactiveContent
                } else {
                    loginRequiredContent
                }
            }
            // List 默认是不透明底，会盖住身后的壁纸（2026-12-06
            // sheet-wallpaper leg，同播客搜索）。去底 + 行透明。
            .scrollContentBackground(.hidden)
            .navigationTitle("一起听")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        dismiss()
                    }
                    .disabled(store.operation == .leaving)
                }
                if store.operation != nil {
                    ToolbarItem(placement: .primaryAction) {
                        ProgressView()
                    }
                }
            }
            .disabled(store.isBusy)
            .confirmationDialog(
                store.isHost ? "结束房间？" : "离开房间？",
                isPresented: $showsLeaveConfirmation
            ) {
                Button(
                    store.isHost ? "结束房间" : "离开房间",
                    role: .destructive
                ) {
                    Task {
                        await store.leaveRoom()
                    }
                }
            } message: {
                Text(
                    store.isHost
                        ? "你是房主，结束房间后所有成员都会离开。"
                        : "离开后本地会继续播放这首歌。"
                )
            }
            .alert(
                "一起听",
                isPresented: Binding(
                    get: { store.errorMessage != nil },
                    set: { isPresented in
                        if !isPresented {
                            store.dismissError()
                        }
                    }
                )
            ) {
                Button("好", role: .cancel) {
                    store.dismissError()
                }
            } message: {
                Text(store.errorMessage ?? "操作没有完成，请稍后再试")
            }
            .alert(
                "一起听",
                isPresented: Binding(
                    get: { store.noticeMessage != nil },
                    set: { isPresented in
                        if !isPresented {
                            store.dismissNotice()
                        }
                    }
                )
            ) {
                Button("好", role: .cancel) {
                    store.dismissNotice()
                }
            } message: {
                Text(store.noticeMessage ?? "")
            }
            .sheet(isPresented: $showsLogin) {
                UnifiedLoginSheet(initialProvider: .netease)
            }
            .task {
                // Restores a room this account is already in (e.g. the
                // app relaunched mid-room). A missing room is normal.
                await store.restoreSession()
            }
        }
        // Sheets had no wallpaper at all (2026-12-06 sheet-wallpaper leg).
        .sheetWallpaperBackground()
    }

    // MARK: - Not logged in

    @ViewBuilder
    private var loginRequiredContent: some View {
        Section {
            VStack(spacing: Theme.Spacing.component) {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Text("需要登录网易云")
                    .font(Theme.Typography.cardTitle)

                Text("一起听是网易云的同步听歌，登录后才能创建或加入房间。")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Button("去登录") {
                    showsLogin = true
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.control)
            .listRowBackground(Color.clear)
        }
    }

    // MARK: - No room yet

    @ViewBuilder
    private var inactiveContent: some View {
        Section {
            VStack(spacing: Theme.Spacing.component) {
                Image(systemName: "person.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.accentText)
                    .accessibilityHidden(true)

                Text("和朋友同步听同一首歌")
                    .font(Theme.Typography.cardTitle)

                Text("创建一个房间，把邀请链接发给朋友；你们的播放、暂停和进度会保持一致。进房后这里会显示真实的房间人数。")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.control)
            .listRowBackground(Color.clear)
        }

        Section {
            Button {
                Task {
                    await store.createRoom()
                }
            } label: {
                Label("创建房间", systemImage: "person.badge.plus")
            }
            .disabled(player.currentTrack == nil)
        } header: {
            Text("创建房间")
        } footer: {
            if player.currentTrack == nil {
                Text("先播放一首歌，再创建房间。")
            } else {
                Text("以正在播放的这首歌创建房间。")
            }
        }
        .listRowBackground(Color.clear)

        Section {
            TextField(
                "粘贴邀请链接",
                text: $invitationText,
                axis: .vertical
            )
            .lineLimit(2...4)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            Button {
                Task {
                    await store.joinRoom(invitationText: invitationText)
                }
            } label: {
                Label("加入房间", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .disabled(
                invitationText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
        } header: {
            Text("加入房间")
        } footer: {
            Text("粘贴朋友发来的邀请链接，链接里有房间号和邀请人。")
        }
        .listRowBackground(Color.clear)
    }

    // MARK: - In a room

    @ViewBuilder
    private func activeRoomContent(_ room: MusicAPI.ListenTogetherRoom) -> some View {
        Section("正在播放") {
            if let track = player.currentTrack {
                HStack(spacing: Theme.Spacing.control) {
                    CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(128))
                        .frame(width: 52, height: 52)
                        .background(.quaternary, in: .rect(cornerRadius: Theme.Radius.standard))
                        .clipShape(.rect(cornerRadius: Theme.Radius.standard))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.standard, style: .continuous)
                                .strokeBorder(Theme.Surface.hairline, lineWidth: 0.5)
                        )
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                        Text(track.name)
                            .font(Theme.Typography.trackTitle)
                            .lineLimit(1)
                        Text(track.artistNames)
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, Theme.Spacing.micro)
                .accessibilityElement(children: .combine)
            } else {
                Label("等待房主的播放", systemImage: "music.note")
                    .foregroundStyle(.secondary)
            }
        }
        .listRowBackground(Color.clear)

        Section("同步状态") {
            ListenTogetherSyncStatusView()
        }
        .listRowBackground(Color.clear)

        Section {
            Label("\(room.users.count) 人正在同听", systemImage: "person.wave.2.fill")
                .font(Theme.Typography.cardTitle)
                .foregroundStyle(Theme.accentText)
            ListenTogetherMemberRows(room: room)
        } header: {
            Text("房间成员")
        } footer: {
            Text("共 \(room.users.count) 人在线。这是房间人数；全站有多少人在听这首歌，平台没有接口，不显示编的数字。")
        }
        .listRowBackground(Color.clear)

        Section {
            LabeledContent("房间号", value: room.id)
                .textSelection(.enabled)

            if let invitationURL = store.invitationURL {
                ShareLink(
                    item: invitationURL,
                    subject: Text("一起来听歌"),
                    message: Text("加入我的一起听房间，和我同步听歌。")
                ) {
                    Label("邀请朋友", systemImage: "square.and.arrow.up")
                }
            }
        } header: {
            Text("邀请")
        } footer: {
            Text("朋友粘贴这条链接就能加入房间。")
        }
        .listRowBackground(Color.clear)

        Section {
            Button(
                store.isHost ? "结束房间" : "离开房间",
                systemImage: "rectangle.portrait.and.arrow.right",
                role: .destructive
            ) {
                showsLeaveConfirmation = true
            }
        }
        .listRowBackground(Color.clear)
    }
}
