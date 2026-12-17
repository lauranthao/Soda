import SwiftUI

/// Share a song / playlist to a NetEase contact as a private message,
/// or forward it to the timeline (动态). Presented from the song row's
/// long-press menu and the playlist page's share entries — never from a
/// dead button: callers check the NetEase login first and open the
/// login sheet instead when logged out. The contact list is the same
/// `MessageContactsView` the inbox uses, in pick mode.
struct MessageShareSheet: View {
    let resource: MessageShareResource

    @Environment(\.dismiss) private var dismiss

    @State private var note = ""
    @State private var isSending = false
    @State private var isSharingToTimeline = false
    @State private var sendError: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    MessageResourcePreview(resource: resource)

                    TextField(String(localized: "给 TA 留句话（可选）"), text: $note)
                        .textFieldStyle(.roundedBorder)

                    if resource.supportsTimelineSharing {
                        Button {
                            shareToTimeline()
                        } label: {
                            Label(String(localized: "转发到动态"), systemImage: "square.and.arrow.up")
                                .font(Theme.Typography.secondary.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, Theme.Spacing.small)
                                .background(Theme.Surface.hairline, in: Capsule())
                                .overlay(Capsule().strokeBorder(Theme.Surface.hairlineStrong, lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .disabled(isSharingToTimeline || isSending)
                    }
                }
                .padding(.horizontal, Theme.Layout.contentInset)
                .padding(.vertical, Theme.Spacing.small)

                Divider()

                MessageContactsView(
                    navigationTitle: String(localized: "选择联系人"),
                    onSelect: { send(to: $0) })
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
            }
            .alert(
                String(localized: "发送失败"),
                isPresented: Binding(
                    get: { sendError != nil },
                    set: { if !$0 { sendError = nil } }
                )
            ) {
                Button(String(localized: "好"), role: .cancel) {
                    sendError = nil
                }
            } message: {
                Text(sendError ?? String(localized: "发送未完成，请稍后重试"))
            }
        }
        // Sheets had no wallpaper at all (2026-12-06 sheet-wallpaper
        // leg). The embedded contacts List is already transparent (b1e7f99).
        .sheetWallpaperBackground()
        .sheetChrome()
    }

    private func send(to contact: MessageContact) {
        guard !isSending else { return }
        isSending = true
        let message = note.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { isSending = false }
            do {
                try await MusicAPI.sendPrivateMessage(resource, to: [contact.id], message: message)
                ToastCenter.shared.show(String(localized: "已发送给\(contact.displayName)"))
                dismiss()
            } catch is CancellationError {
                return
            } catch {
                sendError = error.localizedDescription
            }
        }
    }

    private func shareToTimeline() {
        guard !isSharingToTimeline else { return }
        isSharingToTimeline = true
        let message = note.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { isSharingToTimeline = false }
            do {
                try await MusicAPI.shareToTimeline(resource, message: message)
                ToastCenter.shared.show(String(localized: "已转发到动态"))
                dismiss()
            } catch is CancellationError {
                return
            } catch {
                sendError = error.localizedDescription
            }
        }
    }
}

/// The shared content's card: cover + title + subtitle + kind.
/// Same 44pt cover and spacing as the message resource card, so a
/// share looks like the message it becomes.
struct MessageResourcePreview: View {
    let resource: MessageShareResource

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            Group {
                if let url = resource.artworkURL {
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
                    .lineLimit(1)
                HStack(spacing: Theme.Spacing.tight) {
                    Text(resource.kindTitle)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                    if let subtitle = resource.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(Theme.Spacing.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Surface.wash, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.Surface.hairline, lineWidth: 0.5)
        )
    }
}
