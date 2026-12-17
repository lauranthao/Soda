// AuthExpiry.swift — one place that decides "this platform's login
// is dead" and what follows from it.
//
// A fetch can fail with an auth error in two very different situations:
// the listener is a guest (no session, a login-gated resource says no)
// or the listener HAS a session and the server says it is dead (cookie
// invalid, token expired, 301/401). Only the second one is an expiry:
// it clears that platform's cached content, bumps its auth generation
// (so every gate key carrying it reopens) and tells the listener to
// sign in again — instead of leaving the old cards on screen, where
// every tap silently does nothing.
import Foundation

extension Error {
    /// True for the errors that mean "this session is dead", as opposed
    /// to "this resource needs a login". A bare `needLogin` from a guest
    /// fetch is not an expiry; `AuthExpiryCenter` checks for a saved or
    /// live account before treating it as one.
    var isAuthExpired: Bool {
        // `self` is the `Error` existential, so a concrete error type's
        // cases cannot be matched in a `switch self` — cast first,
        // then match on the concrete value.
        if let musicError = self as? MusicAPIError {
            switch musicError {
            case .needLogin, .http(401): return true
            default: break
            }
        }
        if let qishuiError = self as? QishuiError, case .expiredLogin = qishuiError { return true }
        if let bodianError = self as? BodianError, case .authRequired = bodianError { return true }
        if let qqError = self as? QQMusicSessionError, case .expired = qqError { return true }
        if let kugouError = self as? KugouPlaybackError, case .loginExpired = kugouError { return true }
        if let providerError = self as? MusicProviderError, case .authRequired = providerError { return true }
        return false
    }
}

/// The per-platform "login expired" state: which platforms are known
/// dead, and the cleanup that follows. Fetch catch sites call
/// `noteExpired` when a request fails with an auth error; sign-in and
/// sign-out call `noteSignedIn` / `noteSignedOut`.
@MainActor
final class AuthExpiryCenter: ObservableObject {
    static let shared = AuthExpiryCenter()

    /// Platforms whose login is known dead. Views read this to show the
    /// "登录已过期，请重新登录" state instead of stale content.
    @Published private(set) var expiredProviders: Set<MusicProvider> = []

    func isExpired(_ provider: MusicProvider) -> Bool {
        expiredProviders.contains(provider)
    }

    /// A request for `provider` failed with an auth error. A guest has
    /// no session to expire, so a login-gated fetch from a guest is
    /// ignored — only a platform with a saved or live account counts.
    func noteExpired(_ provider: MusicProvider) {
        let manager = MusicAccountManager.shared
        guard manager.accounts.contains(where: { $0.provider == provider })
                || manager.liveUserID(of: provider) != nil else { return }
        MusicProviderContext.shared.bumpAuthEpoch(of: provider)
        let newlyExpired = expiredProviders.insert(provider).inserted
        clearCachedContent(for: provider)
        // One toast per expiry episode: the polls retry every second
        // and would otherwise spam it.
        if newlyExpired {
            ToastCenter.shared.show(String(localized: "\(provider.name)登录已过期，请重新登录"))
        }
    }

    /// A fresh sign-in for `provider`: the dead flag lifts and the auth
    /// generation moves, so gate keys recorded under the old session
    /// reopen and the next load fetches under the new one.
    func noteSignedIn(_ provider: MusicProvider) {
        expiredProviders.remove(provider)
        MusicProviderContext.shared.bumpAuthEpoch(of: provider)
    }

    /// Signed out (including browse-as-guest): same generation move as
    /// a sign-in, plus the cached content goes — a guest must not see
    /// the old account's shelves.
    func noteSignedOut(_ provider: MusicProvider) {
        expiredProviders.remove(provider)
        MusicProviderContext.shared.bumpAuthEpoch(of: provider)
        clearCachedContent(for: provider)
    }

    /// Drops one platform's cached content everywhere it is kept, so
    /// an expired login never keeps showing that platform's stale
    /// shelves, charts, daily songs or catalog.
    private func clearCachedContent(for provider: MusicProvider) {
        ExploreCategoryModel.clearCachedContent(for: provider)
        AggregateExploreModel.shared.clearCachedContent(for: provider)
        AggregateHomeModel.shared.clearCachedContent(for: provider)
        AggregateMode.shared.clearCachedContent(for: provider)
    }
}
