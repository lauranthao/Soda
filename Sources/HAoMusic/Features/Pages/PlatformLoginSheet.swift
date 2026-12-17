// Platform QR login sheet: QQ (three channels), Kugou, Qishui, Bodian.
//
// Licence attribution: see ThirdPartyNotices. NetEase keeps HAo's own LoginSheet.
import SwiftUI
import CoreImage.CIFilterBuiltins

struct PlatformLoginSheet: View {
    let provider: MusicProvider
    /// Adds the scanned account to the list instead of switching to it.
    var addsAccount = false
    /// Reported to the unified login switcher (I2): while a save is in
    /// flight the switcher holds still and the sheet cannot close.
    /// `onDone` runs instead of dismissing when the sheet is embedded in
    /// the unified switcher; nil dismisses directly (standalone use).
    @Binding var isBusy: Bool
    var onDone: (() -> Void)? = nil

    init(provider: MusicProvider, addsAccount: Bool = false, isBusy: Binding<Bool> = .constant(false), onDone: (() -> Void)? = nil) {
        self.provider = provider
        self.addsAccount = addsAccount
        _isBusy = isBusy
        self.onDone = onDone
    }

    /// Sign-in ways beyond the QR code, where the platform has one:
    /// QQ signs in on its web page, Kugou by SMS code. Qishui and
    /// Bodian keep QR only — no verified interface for the others.
    private enum Method: String, CaseIterable, Identifiable {
        case qr = "扫码登录"
        case sms = "手机验证码"
        case web = "网页登录"

        var id: String { rawValue }
    }

    private var methods: [Method] {
        switch provider {
        case .qq: return [.qr, .web]
        case .kugou: return [.qr, .sms]
        default: return [.qr]
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var method = Method.qr
    @State private var phone = ""
    @State private var smsCode = ""
    @State private var smsCooldown = 0
    @State private var smsSending = false
    @State private var smsLoggingIn = false
    @State private var smsMessage: String?
    @State private var cooldownTask: Task<Void, Never>?
    @State private var image: PlatformImage?
    @State private var qqChannel = QQMusicLoginChannel.qq
    @State private var status = "正在获取二维码…"
    @State private var refresh = UUID()
    @State private var isSaving = false
    @StateObject private var qishuiAuth = QishuiMusicAPI(diagnostics: true)
    @StateObject private var qqAuth = QQMusicAuth(persistsSession: false)
    @State private var pending: PendingQR?
    @State private var isWaiting = false
    @State private var resumeOnNextRun = false
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @State private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    #endif

    var body: some View {
        VStack(spacing: Theme.Spacing.section) {
            if methods.count > 1 {
                Picker("", selection: $method) {
                    ForEach(methods) { item in
                        Text(LocalizedStringKey(item.rawValue)).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, Theme.Layout.contentInset)
                .disabled(isSaving || smsLoggingIn)
                .onChange(of: method) { _ in
                    // Leaving QR cancels its poll (task id below) and
                    // drops the pending code; coming back starts fresh.
                    pending = nil
                    refresh = UUID()
                }
            }
            if method == .sms {
                smsSection
            } else if method == .web {
                webSection
            } else {
                qrSection
            }
        }
        .interactiveDismissDisabled(isSaving || smsLoggingIn)
        .onChange(of: isSaving) { isBusy = $0 }
        .onChange(of: smsLoggingIn) { isBusy = $0 || isSaving }
        .task(id: refresh) { await login() }
        .onDisappear {
            cooldownTask?.cancel()
            if provider == .qishui { qishuiAuth.cancelLogin() }
            if provider == .bodian, case .bodian(let key) = pending { BodianMusicAPI.shared.cancelLogin(key) }
            #if os(iOS)
            endBackgroundTask()
            #endif
        }
        #if os(iOS)
        // Resume on notifications, not scenePhase: iPadOS 16 does not keep
        // scenePhase current inside presented hosts (F2 lifecycle).
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            updateBackgroundTask(for: .background)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            updateBackgroundTask(for: .active)
            resumeIfNeeded()
        }
        #else
        .onChange(of: scenePhase) { phase in
            if phase == .active { resumeIfNeeded() }
        }
        #endif
        .sheet(isPresented: Binding(get: { qishuiAuth.verificationWebView != nil }, set: { if !$0 { qishuiAuth.cancelVerification() } })) {
            if let web = qishuiAuth.verificationWebView {
                QishuiSecurityVerificationView(webView: web, onCancel: { qishuiAuth.cancelVerification() })
            }
        }
    }

    private var qrSection: some View {
        VStack(spacing: Theme.Spacing.section) {
            if provider == .qq {
                Picker("扫码方式", selection: $qqChannel) {
                    ForEach(QQMusicLoginChannel.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Theme.Layout.contentInset)
                .disabled(isSaving)
                .onChange(of: qqChannel) { _ in refresh = UUID() }
            }
            Text(provider == .qishui ? "请使用已登录的汽水音乐 App 扫码并确认登录" : provider == .bodian ? "请使用波点音乐 App 扫码并确认登录" : provider == .qq ? "请使用\(qqChannel.name)扫描二维码并确认登录" : "请使用酷狗音乐扫描二维码并确认登录")
                .font(Theme.Typography.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(.horizontal, Theme.Layout.contentInset)
            LoginQRCodeFrame(image: image)
            Text(status).font(Theme.Typography.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(.horizontal, Theme.Layout.contentInset)
            #if os(iOS)
            if let singleDeviceHint {
                Text(singleDeviceHint)
                    .font(Theme.Typography.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.Layout.contentInset)
            }
            #endif
            Button("刷新二维码") { refresh = UUID() }
                .font(Theme.Typography.secondary.weight(.semibold)).foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity).padding(.vertical, Theme.Spacing.control)
                .background(Theme.accentGradient, in: Capsule())
                .buttonStyle(.pressable)
                .padding(.horizontal, Theme.Layout.contentInset)
                .disabled(isSaving)
        }
    }

    // MARK: - SMS (Kugou)

    private var smsSection: some View {
        VStack(spacing: Theme.Spacing.component) {
            VStack(spacing: Theme.Spacing.control) {
                HStack(spacing: Theme.Spacing.small) {
                    Image(systemName: "iphone")
                        .font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 20)
                    Text("+86").font(Theme.Typography.secondary.weight(.medium))
                    Rectangle().fill(.quaternary).frame(width: 1, height: 20)
                    TextField("手机号", text: $phone)
                        .textFieldStyle(.plain).font(Theme.Typography.secondary)
                        #if os(iOS)
                        .keyboardType(.phonePad).textContentType(.telephoneNumber)
                        #endif
                }
                .smsFieldChrome()

                HStack(spacing: Theme.Spacing.small) {
                    TextField("验证码", text: $smsCode)
                        .textFieldStyle(.plain).font(Theme.Typography.secondary)
                        #if os(iOS)
                        .keyboardType(.numberPad).textContentType(.oneTimeCode)
                        #endif
                    Button {
                        sendSMSCode()
                    } label: {
                        Group {
                            if smsSending {
                                ProgressView().controlSize(.small)
                            } else if smsCooldown > 0 {
                                Text("\(smsCooldown)s").monospacedDigit()
                            } else {
                                Text("获取验证码")
                            }
                        }
                        .font(Theme.Typography.secondary.weight(.medium))
                        .foregroundStyle(canSendSMSCode ? Theme.accentText : .secondary)
                    }
                    .buttonStyle(.plain).disabled(!canSendSMSCode)
                }
                .smsFieldChrome()
            }
            .padding(.horizontal, Theme.Layout.contentInset)

            if let smsMessage {
                Text(smsMessage)
                    .font(Theme.Typography.caption).foregroundStyle(Theme.accentText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.Layout.contentInset)
            }

            Button {
                loginWithSMSCode()
            } label: {
                Group {
                    if smsLoggingIn {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Text("登录")
                    }
                }
                .font(Theme.Typography.secondary.weight(.semibold))
                .foregroundStyle(canLoginWithSMSCode ? Color.white : Color.secondary)
                .frame(maxWidth: .infinity).padding(.vertical, Theme.Spacing.control)
                .background(
                    Capsule().fill(canLoginWithSMSCode
                        ? AnyShapeStyle(Theme.accentGradient)
                        : AnyShapeStyle(Color.secondary.opacity(0.25))))
            }
            .buttonStyle(.pressable).disabled(!canLoginWithSMSCode)
            .padding(.horizontal, Theme.Layout.contentInset)
            .padding(.top, Theme.Spacing.micro)

            Text("短信登录可能被风控拦截")
                .font(Theme.Typography.badge)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Theme.Layout.contentInset)
        }
    }

    private var mainlandPhone: String? {
        var digits = phone.filter { $0.isASCII && $0.isNumber }
        for prefix in ["0086", "86"]
        where digits.count == 11 + prefix.count && digits.hasPrefix(prefix) {
            digits.removeFirst(prefix.count)
        }
        return digits.count == 11 && digits.first == "1" ? digits : nil
    }

    private var canSendSMSCode: Bool {
        !smsSending && smsCooldown == 0 && mainlandPhone != nil
    }

    private var canLoginWithSMSCode: Bool {
        !smsLoggingIn && !isSaving && mainlandPhone != nil
            && smsCode.filter { $0.isASCII && $0.isNumber }.count >= 4
    }

    private func sendSMSCode() {
        guard let phone = mainlandPhone else { return }
        smsSending = true
        smsMessage = nil
        Task {
            defer { smsSending = false }
            do {
                try await KugouMusicAPI.shared.sendSMSCode(phone: phone)
                smsMessage = String(localized: "验证码已发送")
                smsCooldown = 60
                cooldownTask?.cancel()
                cooldownTask = Task {
                    while smsCooldown > 0, !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        smsCooldown -= 1
                    }
                }
            } catch {
                smsMessage = error.localizedDescription
            }
        }
    }

    private func loginWithSMSCode() {
        guard canLoginWithSMSCode, let phone = mainlandPhone else { return }
        let code = smsCode.filter { $0.isASCII && $0.isNumber }
        smsLoggingIn = true
        smsMessage = nil
        Task {
            defer { smsLoggingIn = false }
            do {
                let credentials = try await KugouMusicAPI.shared.loginSMS(
                    phone: phone, code: code)
                await finish(
                    credentials: credentials,
                    nickname: credentials["nickname"] ?? "酷狗音乐用户")
            } catch {
                smsMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Web (QQ)

    /// QQ's own web page in a throwaway cookie store. Sign-in is only
    /// claimed once the cookies carry an account id plus a music
    /// credential (the same check the cookie import uses), and the
    /// account save still verifies them before switching.
    @ViewBuilder
    private var webSection: some View {
        if let url = URL(string: "https://y.qq.com/") {
            VStack(spacing: Theme.Spacing.component) {
                WebLoginView(
                    startURL: url,
                    cookieDomains: ["qq.com"],
                    isComplete: { QQMusicAuth.loginValidationMessage($0) == nil },
                    onComplete: { cookies in
                        Task {
                            await finish(
                                credentials: cookies,
                                nickname: QQMusicAuth.fallbackNickname(cookies))
                        }
                    })
                if isSaving {
                    ProgressView().controlSize(.small)
                }
            }
        } else {
            Text("网页登录暂不可用")
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// The QR a poll or wait loop is attached to; kept across app switches so
    /// returning from the official app resumes the same code instead of a new one.
    private enum PendingQR: Equatable {
        case qq
        case kugou(String)
        case bodian(String)
        case qqMusic(QQMusicAdditionalLogin.MusicAppQR)
    }

    private enum PollResult {
        case waiting, scanned, expired
        case error(String)
        case success([String: String], String)
    }

    /// Consecutive transient failures tolerated while the app is backgrounded.
    private static let maxTransientFailures = 15

    private func login() async {
        // SMS and web sign-in run from their own sections; the QR poll
        // only runs while the QR method is showing.
        guard method == .qr else { return }
        let resume = resumeOnNextRun && pending != nil
        resumeOnNextRun = false
        if !resume {
            pending = nil
            image = nil
            status = "正在获取二维码…"
        }
        isWaiting = true
        defer { isWaiting = false }
        do {
            if provider == .qishui { try await loginQishui(); return }
            if provider == .qq, qqChannel == .wechat {
                let result = try await QQMusicAdditionalLogin.wechat(onImage: { data in
                    image = PlatformImage(data: data)
                    status = "等待使用微信扫码"
                }, onScanned: {
                    status = "已扫码，请在微信中确认"
                })
                try Task.checkCancellation()
                await finish(credentials: result.credentials, nickname: result.nickname)
                return
            }
            let qr: PendingQR
            if resume, let pending {
                qr = pending
            } else {
                qr = try await makeQR()
                try Task.checkCancellation()
                pending = qr
            }
            if case .qqMusic(let app) = qr { try await waitQQMusic(app) } else { try await poll(qr) }
        } catch is CancellationError { return }
        catch { if !Task.isCancelled { status = error.localizedDescription } }
    }

    private func makeQR() async throws -> PendingQR {
        if provider == .qq, qqChannel == .qqmusic {
            // Shown on subscription, so a scan is never missed before the topic is live.
            return .qqMusic(try await QQMusicAdditionalLogin.createMusicAppQR())
        }
        if provider == .qq {
            let data = try await qqAuth.fetchQRCode()
            try Task.checkCancellation()
            image = PlatformImage(data: data)
            status = "等待扫码"
            return .qq
        }
        if provider == .bodian {
            let qr = try await BodianMusicAPI.shared.qrCode()
            try Task.checkCancellation()
            image = Self.qrImage(qr.scanURL.absoluteString)
            status = "等待使用波点音乐扫码"
            return .bodian(qr.key)
        }
        let qr = try await KugouMusicAPI.shared.qrKey()
        try Task.checkCancellation()
        image = Self.qrImage(qr.url)
        status = "等待扫码"
        return .kugou(qr.key)
    }

    /// Polls the QQ / KuGou / Bodian QR, riding out network errors from being backgrounded.
    private func poll(_ qr: PendingQR) async throws {
        var failures = 0
        while !Task.isCancelled {
            try await Task.sleep(for: .seconds(3))
            let result: PollResult
            do {
                result = try await pollOnce(qr)
                failures = 0
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures += 1
                if failures >= Self.maxTransientFailures { throw error }
                continue
            }
            try Task.checkCancellation()
            switch result {
            case .waiting: status = "等待扫码"
            case .scanned: status = "已扫码，请在\(provider == .qq ? "QQ" : provider == .bodian ? "波点音乐" : "酷狗音乐")中确认"
            case .expired: pending = nil; status = "二维码已过期，请刷新"; return
            case .error(let message): pending = nil; status = message; return
            case .success(let credentials, let nickname):
                pending = nil
                await finish(credentials: credentials, nickname: nickname)
                return
            }
        }
    }

    private func pollOnce(_ qr: PendingQR) async throws -> PollResult {
        switch qr {
        case .qq:
            switch try await qqAuth.poll() {
            case .waiting: return .waiting
            case .scanned: return .scanned
            case .expired: return .expired
            case .error(let message): return .error(message)
            case .success(let nickname): return .success(qqAuth.exportedCredentials, nickname)
            }
        case .kugou(let key):
            switch try await KugouMusicAPI.shared.pollQR(key: key) {
            case .waiting: return .waiting
            case .scanned: return .scanned
            case .expired: return .expired
            case .error(let message): return .error(message)
            case .success(let credentials): return .success(credentials, credentials["nickname"] ?? "酷狗音乐用户")
            }
        case .bodian(let key):
            switch try await BodianMusicAPI.shared.pollQRCode(key) {
            case .waiting: return .waiting
            case .scanned: return .scanned
            case .expired: return .expired
            case .confirmed(let credentials): return .success(credentials, credentials["nickname"] ?? "波点音乐用户")
            }
        case .qqMusic:
            return .error("QQ 音乐 App 二维码不支持轮询")
        }
    }

    /// Waits on the QQ Music App QR, reconnecting with the same code after the
    /// socket drops (e.g. while the user confirms in QQ Music on this device).
    private func waitQQMusic(_ qr: QQMusicAdditionalLogin.MusicAppQR) async throws {
        var failures = 0
        var scanned = false
        while true {
            if qr.isExpired { pending = nil; status = "二维码已过期，请刷新"; return }
            do {
                let result = try await QQMusicAdditionalLogin.waitMusicApp(qr, onSubscribed: {
                    failures = 0
                    image = PlatformImage(data: qr.image)
                    status = scanned ? "已扫码，请在 QQ 音乐 App 中确认" : "等待使用 QQ 音乐 App 扫码"
                }, onScanned: {
                    scanned = true
                    status = "已扫码，请在 QQ 音乐 App 中确认"
                })
                try Task.checkCancellation()
                pending = nil
                await finish(credentials: result.credentials, nickname: result.nickname)
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch let error where Self.isTransient(error) {
                failures += 1
                if failures >= Self.maxTransientFailures { throw error }
                try await Task.sleep(for: .seconds(2))
            } catch {
                pending = nil
                throw error
            }
        }
    }

    /// Connection-level failures (worth reconnecting) versus answers from the
    /// service such as expiry or cancellation (final).
    private static func isTransient(_ error: Error) -> Bool {
        if error is URLError { return true }
        if case ProviderRequestError.network = error { return true }
        let domain = (error as NSError).domain
        return domain == NSPOSIXErrorDomain || domain == NSURLErrorDomain
    }

    /// Picks up the pending QR when coming back from the official app.
    private func resumeIfNeeded() {
        guard method == .qr, !isWaiting, let pending, !isSaving else { return }
        if case .qqMusic(let app) = pending, app.isExpired { return }
        resumeOnNextRun = true
        refresh = UUID()
    }

    /// One short shared hint (same wording as LoginSheet). WeChat is the
    /// only exception: it may not read a QR from the photo library at all.
    private var singleDeviceHint: String? {
        switch provider {
        case .qq where qqChannel == .wechat:
            return "微信可能不支持从相册识别二维码，可能需要另一台设备"
        case .qq, .kugou, .bodian, .qishui:
            return "只有一台设备？截图二维码，到官方 App 的扫一扫里从相册识别"
        default:
            return nil
        }
    }

    #if os(iOS)
    /// Keeps polling / the socket alive briefly while the user is in the official app.
    private func updateBackgroundTask(for phase: ScenePhase) {
        if phase == .background, pending != nil, backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Music account QR login") {
                endBackgroundTask()
            }
        } else if phase == .active {
            endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
    #endif

    private func loginQishui() async throws {
        let qr = try await qishuiAuth.qrCode()
        try Task.checkCancellation()
        guard let decoded = Self.qrImage(qr.scanURL.absoluteString) else { throw QishuiError.invalidResponse }
        image = decoded
        status = "等待使用汽水音乐扫码"
        while !Task.isCancelled {
            try await Task.sleep(for: .seconds(3))
            if qishuiAuth.isQRCodeExpired(token: qr.token) { status = "二维码已过期，请刷新"; return }
            let state = try await qishuiAuth.pollQRCode(token: qr.token)
            try Task.checkCancellation()
            switch state {
            case .waiting: status = "等待使用汽水音乐扫码"
            case .scanned: status = "已扫码，请在汽水音乐中确认"
            case .processing: status = "正在等待平台完成登录，请稍候…"
            case .expired: status = "二维码已过期，请刷新"; return
            case .confirmed(let credentials):
                await finish(credentials: credentials, nickname: credentials["nickname"] ?? "汽水音乐用户")
                return
            }
        }
    }

    private func finish(credentials: [String: String], nickname: String) async {
        isSaving = true
        defer { isSaving = false }
        do {
            if addsAccount {
                let item = try await MusicAccountManager.shared.addAccount(provider: provider, credentials: credentials, nickname: nickname)
                ToastCenter.shared.show(MusicAccountManager.shared.addedMessage(for: item))
            } else {
                try await MusicAccountManager.shared.saveAndActivate(provider: provider, credentials: credentials, nickname: nickname)
            }
            // Success: hand control to the unified switcher when embedded;
            // standalone sheets dismiss directly.
            if let onDone { onDone() } else { dismiss() }
        } catch { status = error.localizedDescription }
    }

    private static func qrImage(_ value: String) -> PlatformImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        guard let output = filter.outputImage?.transformed(by: .init(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        #if os(macOS)
        return NSImage(cgImage: cg, size: NSSize(width: 200, height: 200))
        #else
        return UIImage(cgImage: cg)
        #endif
    }
}

/// White QR tile, same look as HAo's NetEase LoginSheet.
private struct LoginQRCodeFrame: View {
    let image: PlatformImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                .fill(.white)
                .frame(width: 208, height: 208)
                .themeShadow(Theme.Shadow.card)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                    .strokeBorder(Theme.Surface.hairline, lineWidth: 0.5))
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .interpolation(.none)
                    .frame(width: 180, height: 180)
            } else {
                ProgressView()
            }
        }
    }
}

private extension View {
    /// Same field chrome as the NetEase SMS form.
    func smsFieldChrome() -> some View {
        self
            .padding(.horizontal, Theme.Spacing.control)
            .padding(.vertical, Theme.Spacing.control)
            .background(Theme.Surface.mutedFill,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.large,
                                             style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.large,
                                      style: .continuous)
                .strokeBorder(Theme.Surface.hairline, lineWidth: 0.5))
    }
}
