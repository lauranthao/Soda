import SwiftUI

/// The private-message inbox: one row per conversation, newest first,
/// with the other party's avatar, the last message and an unread badge.
/// The compose button opens the contacts picker; tapping a row opens
/// the conversation (which clears its badge once history loads — the
/// first history request also reports read to the server).
struct PrivateMessagesView: View {
    @Environment(\.openDestination) private var openDestination

    @State private var conversations: [PrivateConversation] = []
    @State private var currentUserID = 0
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            ForEach(conversations) { conversation in
                let contact = conversation.participant(currentUserID: currentUserID)
                Button {
                    openDestination(.conversation(contact))
                } label: {
                    conversationRow(conversation, contact: contact)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        // List 默认是不透明底，会盖住身后的壁纸（2026-12-06，chen 实测
        // 私信列表下面一片白）。去底 + 行透明，整页透出壁纸。
        .scrollContentBackground(.hidden)
        .navigationTitle(String(localized: "私信"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    openDestination(.messageContacts)
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel(String(localized: "写私信"))
            }
        }
        .refreshable {
            await load()
        }
        .overlay {
            if isLoading, conversations.isEmpty {
                ProgressView()
            } else if let errorMessage, conversations.isEmpty {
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
            } else if conversations.isEmpty {
                VStack(spacing: Theme.Spacing.small) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: Theme.Layout.emptyStateIconSize))
                        .foregroundStyle(.tertiary)
                    Text(String(localized: "暂无私信"))
                        .font(Theme.Typography.cardTitle)
                    Text(String(localized: "点右上角给关注的人发一条私信"))
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, Theme.Layout.contentInset)
            }
        }
        // Reload on every appearance, not just the first: returning
        // from a conversation is when its badge must clear (the first
        // history request already reported read to the server).
        .onAppear {
            Task { await load() }
        }
    }

    private func conversationRow(
        _ conversation: PrivateConversation, contact: MessageContact
    ) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            MessageAvatarView(contact: contact, diameter: 52)

            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                HStack(alignment: .firstTextBaseline) {
                    Text(contact.displayName)
                        .font(Theme.Typography.cardTitle)
                        .lineLimit(1)
                    Spacer()
                    if conversation.lastMessageTime > 0 {
                        Text(formattedTime(conversation.lastMessageTime))
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                HStack {
                    Text(conversation.lastMessage.summary)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if conversation.unreadCount > 0 {
                        Text("\(conversation.unreadCount)")
                            .font(Theme.Typography.badge)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.accent, in: Capsule())
                    }
                }
            }
        }
        .padding(.vertical, Theme.Spacing.tight)
    }

    private func formattedTime(_ milliseconds: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1_000)
        if Calendar.current.isDateInToday(date) {
            return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened))
        }
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted))
    }

    private func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            currentUserID = try await MusicAPI.currentNeteaseUserID()
            conversations = try await MusicAPI.privateMessageConversations()
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
            // A non-empty list stays on screen, so a failed refresh
            // would otherwise fail silently — say so once.
            if !conversations.isEmpty {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }
}

/// A contact's avatar: the cached remote image, or a person glyph on
/// the same quiet fill the library rows use. One place, so the inbox,
/// the contacts picker and the conversation header all match.
struct MessageAvatarView: View {
    let contact: MessageContact
    var diameter: CGFloat = 48

    var body: some View {
        Group {
            if let url = contact.avatarURL {
                CachedAsyncImage(url: url)
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Theme.Surface.hairline, lineWidth: 0.5))
    }
}
