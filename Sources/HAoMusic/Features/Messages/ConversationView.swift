import SwiftUI

/// One private-message conversation: history plus a composer. The first
/// history load sends `time: -1`, which also reports the conversation
/// read to the server — that is why the inbox badge clears after the
/// conversation is opened, not before. A shared song/playlist/album card
/// opens its own page (a song resolves through `songDetails` first: the
/// card's wire object is only display data, never a playable track).
struct ConversationView: View {
    let contact: MessageContact

    @Environment(\.openDestination) private var openDestination

    @State private var messages: [PrivateMessage] = []
    @State private var currentUserID = 0
    @State private var draft = ""
    @State private var isLoading = false
    @State private var isSending = false
    @State private var errorMessage: String?
    @State private var sendError: String?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Theme.Spacing.small) {
                    ForEach(messages) { message in
                        messageRow(message)
                            .id(message.id)
                    }
                }
                .padding(.horizontal, Theme.Layout.contentInset)
                .padding(.vertical, Theme.Spacing.small)
            }
            .refreshable {
                await load()
            }
            // iOS 16 target: no `.defaultScrollAnchor` (iOS 17) — the
            // last-id change below scrolls to the newest message, which
            // covers both the first load and each send.
            .onChange(of: messages.last?.id) { messageID in
                guard let messageID else { return }
                withAnimation {
                    proxy.scrollTo(messageID, anchor: .bottom)
                }
            }
        }
        .navigationTitle(contact.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            composer
        }
        .overlay {
            if isLoading, messages.isEmpty {
                ProgressView()
            } else if let errorMessage, messages.isEmpty {
                VStack(spacing: Theme.Spacing.component) {
                    Text(errorMessage)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button(String(localized: "重试")) {
                        Task { await load() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, Theme.Layout.contentInset)
            } else if messages.isEmpty {
                VStack(spacing: Theme.Spacing.small) {
                    Image(systemName: "bubble.left")
                        .font(.system(size: Theme.Layout.emptyStateIconSize))
                        .foregroundStyle(.tertiary)
                    Text(String(localized: "还没有消息，来打个招呼吧"))
                        .font(Theme.Typography.cardTitle)
                }
                .padding(.horizontal, Theme.Layout.contentInset)
            }
        }
        .task(id: contact.id) {
            await load()
        }
        .alert(
            String(localized: "发送失败"),
            isPresented: Binding(
                get: { sendError != nil },
                set: { if !$0 { sendError = nil } }
            )
        ) {
            // The draft is kept on failure, so retry sends the same
            // text instead of making the listener retype it.
            Button(String(localized: "重试")) {
                sendError = nil
                send()
            }
            Button(String(localized: "好"), role: .cancel) {
                sendError = nil
            }
        } message: {
            Text(sendError ?? String(localized: "发送未完成，请稍后重试"))
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: Theme.Spacing.small) {
            TextField(String(localized: "发私信…"), text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.send)
                .onSubmit {
                    send()
                }

            Button {
                send()
            } label: {
                if isSending {
                    ProgressView()
                        .frame(width: 32, height: 32)
                } else {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title)
                        .foregroundStyle(Theme.accentText)
                }
            }
            .disabled(trimmedDraft.isEmpty || isSending)
            .accessibilityLabel(String(localized: "发送"))
        }
        .padding(.horizontal, Theme.Layout.contentInset)
        .padding(.vertical, Theme.Spacing.small)
    }

    private func messageRow(_ message: PrivateMessage) -> some View {
        let isOutgoing = message.isOutgoing(currentUserID: currentUserID)
        return HStack {
            if isOutgoing {
                Spacer(minLength: 56)
            }
            VStack(alignment: isOutgoing ? .trailing : .leading, spacing: 5) {
                messageContent(message.payload, isOutgoing: isOutgoing)
                if message.time > 0 {
                    Text(messageTime(message.time))
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            if !isOutgoing {
                Spacer(minLength: 56)
            }
        }
    }

    @ViewBuilder
    private func messageContent(_ payload: MessagePayload, isOutgoing: Bool) -> some View {
        if let resource = payload.resource {
            Button {
                openResource(resource)
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    if !payload.text.isEmpty {
                        Text(payload.text)
                            .foregroundStyle(isOutgoing ? .white : .primary)
                    }
                    HStack(spacing: 9) {
                        Group {
                            if let url = resource.coverURL {
                                CachedAsyncImage(url: url)
                            } else {
                                Image(systemName: "music.note")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Theme.Surface.hairline, lineWidth: 0.5)
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(resource.title)
                                .font(Theme.Typography.secondary.weight(.medium))
                                .foregroundStyle(isOutgoing ? .white : .primary)
                                .lineLimit(1)
                            Text(resource.kind.title)
                                .font(Theme.Typography.caption)
                                .foregroundStyle(isOutgoing ? Theme.OnDark.secondary : .secondary)
                        }
                    }
                }
                .padding(Theme.Spacing.small)
                .background(
                    isOutgoing ? Theme.accent : Theme.Surface.hairlineStrong,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        } else {
            Text(payload.summary)
                .foregroundStyle(isOutgoing ? .white : .primary)
                .padding(.horizontal, Theme.Spacing.small)
                .padding(.vertical, 9)
                .background(
                    isOutgoing ? Theme.accent : Theme.Surface.hairlineStrong,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func messageTime(_ milliseconds: Int64) -> String {
        Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1_000)
            .formatted(Date.FormatStyle(date: .abbreviated, time: .shortened))
    }

    private func openResource(_ resource: MessageResourceCard) {
        switch resource.kind {
        case .song:
            Task {
                do {
                    guard let track = try await MusicAPI.songDetails(ids: [resource.id]).songs.first else {
                        return
                    }
                    PlayerService.shared.playTrack(track)
                } catch {
                    ToastCenter.shared.show(error.localizedDescription)
                }
            }
        case .playlist:
            openDestination(.playlist(resource.id, .netease))
        case .album:
            openDestination(.album(resource.id, .netease))
        }
    }

    private func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            currentUserID = try await MusicAPI.currentNeteaseUserID()
            messages = try await MusicAPI.privateMessageHistory(userID: contact.id)
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
            // A non-empty history stays on screen, so a failed refresh
            // would otherwise fail silently — say so once.
            if !messages.isEmpty {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    private func send() {
        let content = trimmedDraft
        guard !content.isEmpty, !isSending else { return }

        isSending = true
        Task {
            defer { isSending = false }
            do {
                try await MusicAPI.sendPrivateText(content, to: [contact.id])
                draft = ""
                await load()
            } catch is CancellationError {
                return
            } catch {
                sendError = error.localizedDescription
            }
        }
    }
}
