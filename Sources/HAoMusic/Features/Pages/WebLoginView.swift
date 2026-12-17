import SwiftUI
#if os(iOS)
import WebKit
#endif

/// Web sign-in inside the login sheet: the platform's own page in a
/// web view with a throwaway cookie store. When the cookies the
/// platform's session needs are present, they are handed to the caller
/// exactly once; until then the page stays up and nothing is claimed
/// as signed in. The store is non-persistent, so closing the sheet
/// leaves no web session behind.
struct WebLoginView: View {
    let startURL: URL
    /// Cookie domain suffixes to read (for example "163.com").
    let cookieDomains: [String]
    /// Whether these cookies already carry a signed-in session.
    let isComplete: ([String: String]) -> Bool
    let onComplete: ([String: String]) -> Void

    @State private var message: String?

    var body: some View {
        VStack(spacing: Theme.Spacing.component) {
            #if os(iOS)
            WebLoginBrowser(
                startURL: startURL,
                cookieDomains: cookieDomains,
                isComplete: isComplete,
                onComplete: onComplete,
                onFailure: { message = $0 })
                .frame(height: 420)
                .clipShape(RoundedRectangle(
                    cornerRadius: Theme.Radius.detail, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                        .strokeBorder(Theme.Surface.hairline, lineWidth: 0.5))
            #else
            Text("网页登录仅在 iPhone 与 iPad 上可用")
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
            #endif
            if let message {
                Text(message)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.accentText)
                    .multilineTextAlignment(.center)
            }
            Text("在官方网页完成登录后将自动同步登录状态")
                .font(Theme.Typography.badge)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, Theme.Layout.contentInset)
    }
}

#if os(iOS)
private struct WebLoginBrowser: UIViewRepresentable {
    let startURL: URL
    let cookieDomains: [String]
    let isComplete: ([String: String]) -> Bool
    let onComplete: ([String: String]) -> Void
    let onFailure: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            cookieDomains: cookieDomains,
            isComplete: isComplete,
            onComplete: onComplete,
            onFailure: onFailure)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.attach(webView)
        webView.load(URLRequest(url: startURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.detach()
        uiView.stopLoading()
        uiView.navigationDelegate = nil
    }

    /// Polls the cookie store while the page is up: sign-in completes
    /// inside the page without a navigation the delegate can rely on,
    /// so the cookies themselves are the signal.
    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private let cookieDomains: [String]
        private let isComplete: ([String: String]) -> Bool
        private let onComplete: ([String: String]) -> Void
        private let onFailure: (String) -> Void
        private weak var webView: WKWebView?
        private var pollTask: Task<Void, Never>?
        private var finished = false

        init(cookieDomains: [String],
             isComplete: @escaping ([String: String]) -> Bool,
             onComplete: @escaping ([String: String]) -> Void,
             onFailure: @escaping (String) -> Void) {
            self.cookieDomains = cookieDomains
            self.isComplete = isComplete
            self.onComplete = onComplete
            self.onFailure = onFailure
        }

        func attach(_ webView: WKWebView) {
            self.webView = webView
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1.5))
                    guard let self, !self.finished else { return }
                    await self.checkCookies()
                }
            }
        }

        func detach() {
            pollTask?.cancel()
            pollTask = nil
            webView = nil
        }

        private func checkCookies() async {
            guard let store = webView?.configuration.websiteDataStore.httpCookieStore
            else { return }
            let cookies = await store.allCookies()
            var dict: [String: String] = [:]
            for cookie in cookies where cookieDomains.contains(where: {
                cookie.domain == $0 || cookie.domain.hasSuffix("." + $0)
            }) {
                dict[cookie.name] = cookie.value
            }
            guard !finished, isComplete(dict) else { return }
            finished = true
            pollTask?.cancel()
            onComplete(dict)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { await checkCookies() }
        }

        func webView(_ webView: WKWebView,
                     didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            guard !finished else { return }
            onFailure(error.localizedDescription)
        }
    }
}
#endif
