// Library account header (Phase 8, I3; 2026-12-07 item 12 slimmed to
// a 100pt bare row).
// The "我的" header after Phase 5's multi-account state: the current
// account's avatar stack (tap or swipe cycles accounts, 14pt step /
// 0.12 scale per layer), a platform mark + name line, the nickname, and
// The shortcut circles live in the library page's one quick row
// below the header, not in a second row here.
import SwiftUI

/// One signed-in account for the header: provider + display name +
/// avatar. Built from the aggregate set (Phase 5), so the stack can
/// hold more than one account.
struct LibraryAccountEntry: Identifiable {
    let provider: MusicProvider
    let nickname: String
    let avatarURL: URL?
    var id: MusicProvider { provider }

    /// Signed-in, enabled platforms in the user's order. The current
    /// provider's entry takes its nickname/avatar from the live
    /// AccountStore profile; the others read their saved MusicAccount.
    @MainActor static func entries() -> [LibraryAccountEntry] {
        let mode = AggregateMode.shared
        return mode.providers.compactMap { provider in
            if provider == AccountStore.shared.provider, let profile = AccountStore.shared.profile {
                return LibraryAccountEntry(provider: provider, nickname: profile.nickname, avatarURL: profile.avatarUrl.flatMap(URL.init(string:)))
            }
            guard let item = mode.account(of: provider) else { return nil }
            return LibraryAccountEntry(provider: provider, nickname: item.nickname, avatarURL: item.avatarURL.flatMap(URL.init(string:)))
        }
    }
}

struct LibraryAccountHeader: View {
    let entries: [LibraryAccountEntry]
    var onSelectProvider: (MusicProvider) -> Void

    @EnvironmentObject private var account: AccountStore

    private var current: LibraryAccountEntry? {
        entries.first { $0.provider == account.provider } ?? entries.first
    }
    /// The next accounts behind the current one in the stack, in cycle
    /// order (at most two) — the closest peek is the account a tap
    /// switches to, in depth order.
    private var behind: [LibraryAccountEntry] {
        guard let current, entries.count > 1 else { return [] }
        let index = entries.firstIndex { $0.provider == current.provider } ?? 0
        return (1...min(2, entries.count - 1)).map { entries[(index + $0) % entries.count] }
    }
    private var nextProvider: MusicProvider? {
        guard entries.count > 1, let current else { return nil }
        let index = entries.firstIndex { $0.provider == current.provider } ?? 0
        return entries[(index + 1) % entries.count].provider
    }
    private var previousProvider: MusicProvider? {
        guard entries.count > 1, let current else { return nil }
        let index = entries.firstIndex { $0.provider == current.provider } ?? 0
        return entries[(index + entries.count - 1) % entries.count].provider
    }
    /// The 100pt bare row: the avatar stack's height is the row
    /// height — the platform line sits on the avatar's top edge and
    /// the nickname under it. No glass card, no captions.
    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.component) {
            avatarStack
            VStack(alignment: .leading, spacing: 0) {
                platformLine
                Spacer(minLength: 2)
                if let current {
                    Text(current.nickname)
                        .font(.system(size: 21, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                Spacer(minLength: 3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: 100)
    }

    /// platformLine: 16pt platform mark + 13pt medium provider
    /// name, secondary. The red short-name pill is gone.
    private var platformLine: some View {
        let provider = current?.provider ?? account.provider
        return HStack(spacing: Theme.Spacing.small) {
            PlatformMark(provider: provider, size: 16)
                .frame(width: 28, height: 28)
                .background(Theme.Surface.wash, in: Circle())
                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.cover)
            Text(provider.name)
                .font(.system(size: 13, weight: .medium))
                .tracking(-0.1)
                .lineLimit(1)
        }
        .frame(height: 28)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    /// Current avatar in front at 100pt, the next accounts peeking out
    /// behind it to the right (14pt step, 0.12 scale per layer). Tap
    /// cycles to the next account; a horizontal
    /// swipe cycles either way. Switching goes through `manager.select`,
    /// the same path as the settings list.
    private var avatarStack: some View {
        ZStack(alignment: .leading) {
            ForEach(Array(behind.enumerated()), id: \.element.id) { offset, entry in
                let depth = offset + 1
                avatarImage(for: entry, size: 100)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 1))
                    .themeShadow(Theme.Shadow.cover)
                    .scaleEffect(1 - CGFloat(depth) * 0.12, anchor: .trailing)
                    .offset(x: CGFloat(depth) * 14)
                    .opacity(0.72 - Double(depth) * 0.14)
                    .zIndex(Double(entries.count - depth))
            }
            if let current {
                avatarImage(for: current, size: 100)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 1))
                    .themeShadow(Theme.Shadow.floating)
                    .zIndex(Double(entries.count))
            }
        }
        .frame(width: 100 + CGFloat(behind.count) * 14, height: 100, alignment: .leading)
        .background {
            // Soft accent glow under the stack, so the avatar sits
            // on light instead of flat page colour.
            Circle()
                .fill(Theme.accent.opacity(0.16))
                .frame(width: 92, height: 92)
                .blur(radius: 24)
                .offset(x: 4, y: 10)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let next = nextProvider { onSelectProvider(next) }
        }
        .gesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    if value.translation.width < 0, let next = nextProvider { onSelectProvider(next) }
                    else if value.translation.width > 0, let previous = previousProvider { onSelectProvider(previous) }
                }
        )
        .accessibilityLabel(current.map { "\($0.nickname)，\($0.provider.name)" } ?? "账号")
        .accessibilityHint(entries.count > 1 ? "轻点切换账号" : "")
    }

    private func avatarImage(for entry: LibraryAccountEntry, size: CGFloat) -> some View {
        Group {
            if let avatarURL = entry.avatarURL {
                CachedAsyncImage(url: avatarURL.absoluteString.resizedImageURL(256))
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: size))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}
