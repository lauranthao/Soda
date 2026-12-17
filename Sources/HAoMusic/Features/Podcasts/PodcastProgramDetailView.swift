import SwiftUI

/// One episode: cover, play, the owning podcast, and the episode's
/// facts + description. Playing uses the same queue entry as the
/// podcast page (a one-track queue when played from here).
struct PodcastProgramDetailView: View {
    let program: PodcastProgram

    private let player = PlayerService.shared
    @State private var showComments = false

    private var track: Track? { program.playbackTrack }

    private var isCurrent: Bool {
        guard let track else { return false }
        return player.currentTrack?.id == track.id
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: Theme.Spacing.component) {
                    CachedAsyncImage(url: program.artworkURL, animated: false)
                        .frame(width: 200, height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                                .strokeBorder(Theme.Surface.hairlineStrong, lineWidth: 0.5)
                        )
                        .themeShadow(Theme.Shadow.card)
                    Text(program.name)
                        .font(Theme.Typography.detailTitle)
                        .multilineTextAlignment(.center)
                    if let hostName = program.host?.nickname, !hostName.isEmpty {
                        Text(hostName)
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.secondary)
                    }
                    Button(action: play) {
                        Label(isCurrent && player.isPlaying ? "暂停" : "播放节目",
                              systemImage: isCurrent && player.isPlaying ? "pause.fill" : "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accentText)
                    .disabled(track == nil)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.small)
            }
            .listRowBackground(Color.clear)

            Section("播客") {
                NavigationLink(value: Destination.podcast(program.podcastSummary)) {
                    LabeledContent("来自", value: program.radio.name)
                }
            }
            .listRowBackground(Color.clear)

            Section("节目信息") {
                if let createTime = program.createTime {
                    LabeledContent("发布日期", value: Formatters.date(fromMS: Int(createTime)))
                }
                if program.durationMS > 0 {
                    LabeledContent("时长", value: PodcastFormatting.durationText(milliseconds: program.durationMS))
                }
                if program.listenerCount > 0 {
                    LabeledContent("播放", value: Formatters.playCount(program.listenerCount))
                }
                if program.likedCount > 0 {
                    LabeledContent("喜欢", value: Formatters.playCount(program.likedCount))
                }
                // Comments (2026-12-06 podcast leg): the count row opens
                // the comments sheet (list + like + post — the same sheet
                // songs use, on the program's `A_DJ_1_` thread). A program
                // with no comments yet still opens, so the first comment
                // can be posted from the sheet. A program with no playback
                // track has no sheet to open — its row stays display-only,
                // as before.
                if let track {
                    Button {
                        showComments = true
                    } label: {
                        HStack {
                            Text("评论")
                            Spacer()
                            Text(program.commentCount > 0
                                 ? Formatters.playCount(program.commentCount)
                                 : String(localized: "暂无评论"))
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                } else if program.commentCount > 0 {
                    LabeledContent("评论", value: Formatters.playCount(program.commentCount))
                }
            }
            .listRowBackground(Color.clear)

            if let description = program.programDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
               !description.isEmpty {
                Section("节目简介") {
                    Text(description)
                        .textSelection(.enabled)
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        // List 默认是不透明底，会盖住身后的壁纸（2026-12-06，播客搜索同款
        // 问题）。去底 + 行透明，整页透出壁纸。
        .scrollContentBackground(.hidden)
        .navigationTitle("节目")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(isPresented: $showComments) {
            if let track {
                SongCommentsView(program: program, track: track)
            }
        }
    }

    private func play() {
        guard let track else { return }
        if isCurrent {
            player.togglePlayPause()
            return
        }
        player.play(tracks: [track], source: .none, startAt: track)
    }
}
