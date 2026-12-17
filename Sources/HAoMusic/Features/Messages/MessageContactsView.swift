import SwiftUI

/// The follow list, used two ways: as a page (tapping a contact opens
/// the conversation) and inside the share sheet (tapping picks the
/// recipient — `onSelect` set — and the sheet sends). One list, one
/// loader, no second copy of the follow fetch.
struct MessageContactsView: View {
    /// Title shown in the navigation bar. The share sheet passes its
    /// own ("选择联系人"); the page keeps the default.
    var navigationTitle: String = String(localized: "写私信")
    /// When set, rows pick a recipient instead of navigating.
    var onSelect: ((MessageContact) -> Void)? = nil

    @Environment(\.openDestination) private var openDestination

    @State private var contacts: [MessageContact] = []
    @State private var searchQuery = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List(filteredContacts) { contact in
            if let onSelect {
                Button {
                    onSelect(contact)
                } label: {
                    contactRow(contact)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
            } else {
                Button {
                    openDestination(.conversation(contact))
                } label: {
                    contactRow(contact)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        // List 默认是不透明底，会盖住身后的壁纸（2026-12-06 附属全扫：
        // 播客搜索同款问题，唯一用 List(data) 形式的漏网）。去底 + 行透明。
        .scrollContentBackground(.hidden)
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchQuery, prompt: String(localized: "搜索关注的人"))
        .overlay {
            if isLoading, contacts.isEmpty {
                ProgressView()
            } else if let errorMessage, contacts.isEmpty {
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
            } else if filteredContacts.isEmpty {
                VStack(spacing: Theme.Spacing.small) {
                    Image(systemName: searchQuery.isEmpty ? "person.2.slash" : "magnifyingglass")
                        .font(.system(size: Theme.Layout.emptyStateIconSize))
                        .foregroundStyle(.tertiary)
                    Text(searchQuery.isEmpty
                         ? String(localized: "还没有关注的人")
                         : String(localized: "没有找到相关联系人"))
                        .font(Theme.Typography.cardTitle)
                }
                .padding(.horizontal, Theme.Layout.contentInset)
            }
        }
        .task {
            await load()
        }
    }

    private func contactRow(_ contact: MessageContact) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            MessageAvatarView(contact: contact, diameter: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(contact.displayName)
                    .font(Theme.Typography.body)
                    .lineLimit(1)
                if let signature = contact.signature?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !signature.isEmpty {
                    Text(signature)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var filteredContacts: [MessageContact] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return contacts }
        return contacts.filter { contact in
            contact.displayName.localizedCaseInsensitiveContains(query)
                || contact.nickname.localizedCaseInsensitiveContains(query)
        }
    }

    private func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let userID = try await MusicAPI.currentNeteaseUserID()
            contacts = try await MusicAPI.messageContacts(userID: userID)
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
