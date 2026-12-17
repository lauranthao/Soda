import XCTest

@testable import HAoMusic

/// Phase 7 B: QQ 收藏写门控 + App 扫码登录持久性（代码与单测层面）。
///
/// What this file tests, and what it deliberately does NOT test:
/// - The write gate at the layer that performs the write: a cookie-import
///   login that holds a musickey still has a collection credential, so the
///   old `collectionCredential() != nil` check alone let it attempt real
///   writes. All eight write methods must refuse before any network call,
///   with the accurate "不支持收藏/歌单写操作" message.
/// - The scan-login renewal chain as pure logic: credential expiry parsing,
///   the 6h-early renewal lead time, the hourly check cap/floor, and the
///   fact that a login that cannot renew schedules no further check.
/// - No real QQ login or network call is attempted anywhere here: the
///   credential tests use `QQMusicAuth.importCookies` (the same seam the
///   app's web-login import uses) on throwaway `QQMusicAuth(persistsSession:
///   false)` instances, and the API tests inject that auth into a
///   `QQMusicAPI(configuration: .ephemeral, authentication:)` whose writes
///   throw at the gate before any request is built.
/// - True-device persistence (does a scan login survive an app restart and
///   renew on a real phone) cannot be proven here; see the "待 chen 手机确认"
///   list in the Phase 7 B handoff.
final class QQCollectionWriteGateTests: XCTestCase {

    // MARK: - Fixtures

    /// App scan login: musickey + renewal material + key age.
    private func scanLoginAuth(now: Date = Date()) -> QQMusicAuth {
        let auth = QQMusicAuth(persistsSession: false)
        auth.importCookies([
            "uin": "12345",
            "musickey": "KEY-1",
            "refresh_token": "RT-1",
            "musickeyCreateTime": String(Int(now.timeIntervalSince1970) - 3600),
            "keyExpiresIn": String(8 * 3600),
        ], nickname: "Tester")
        return auth
    }

    /// Cookie-import login that holds a musickey but no renewal material:
    /// the exact state where the old gate leaked (credential != nil).
    private func cookieImportAuth() -> QQMusicAuth {
        let auth = QQMusicAuth(persistsSession: false)
        auth.importCookies([
            "uin": "12345",
            "musickey": "KEY-1",
            "p_skey": "PS-1",
        ], nickname: "Tester")
        return auth
    }

    /// Cookie-import login without any music key: no collection credential.
    private func cookieImportNoKeyAuth() -> QQMusicAuth {
        let auth = QQMusicAuth(persistsSession: false)
        auth.importCookies(["uin": "12345", "p_skey": "PS-1"], nickname: "Tester")
        return auth
    }

    /// WeChat scan login: wxuin id + refresh_key (the QQ Music App path).
    private func weChatScanAuth() -> QQMusicAuth {
        let auth = QQMusicAuth(persistsSession: false)
        auth.importCookies([
            "wxuin": "o12345",
            "musickey": "KEY-1",
            "refresh_key": "RK-1",
        ], nickname: "Tester")
        return auth
    }

    private func api(auth: QQMusicAuth) -> QQMusicAPI {
        QQMusicAPI(configuration: .ephemeral, authentication: auth)
    }

    /// Runs a write and demands the gate error — no network call may happen
    /// before it, so a refusal here proves the gate is at the entry.
    private func assertWriteRefused(
        _ work: () async throws -> Void,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            try await work()
            XCTFail("This login must refuse the write before any network call",
                    file: file, line: line)
        } catch let error as ProviderRequestError {
            if case .unknown(let message) = error {
                XCTAssertEqual(message, QQMusicAuth.collectionWriteUnsupportedMessage,
                               "A refused write must say the login cannot write, not a generic failure",
                               file: file, line: line)
            } else {
                XCTFail("Expected the .unknown gate error, got \(error)", file: file, line: line)
            }
        } catch {
            XCTFail("Expected ProviderRequestError, got \(error)", file: file, line: line)
        }
    }

    // MARK: - Gate predicates

    func testScanLogin_SupportsCollectionWrites() {
        let auth = scanLoginAuth()
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertNotNil(auth.collectionCredential, "Scan login must yield a collection credential")
        XCTAssertTrue(auth.canRenewCredential, "Scan login carries refresh material")
        XCTAssertTrue(auth.supportsCollectionWrites)
    }

    func testCookieImport_WithMusicKey_HasCredentialButCannotWrite() {
        let auth = cookieImportAuth()
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertNotNil(auth.collectionCredential,
                        "A cookie import holding a musickey still yields a credential — that alone must not authorize a write")
        XCTAssertFalse(auth.canRenewCredential, "No refresh_token and no refresh_key means no renewal")
        XCTAssertFalse(auth.supportsCollectionWrites)
    }

    func testCookieImport_WithoutMusicKey_HasNoCredential() {
        let auth = cookieImportNoKeyAuth()
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertNil(auth.collectionCredential, "A uin + p_skey alone yields no collection credential")
        XCTAssertFalse(auth.supportsCollectionWrites)
    }

    func testLoggedOut_CannotWrite() {
        let auth = QQMusicAuth(persistsSession: false)
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertNil(auth.collectionCredential)
        XCTAssertFalse(auth.canRenewCredential)
        XCTAssertFalse(auth.supportsCollectionWrites)
    }

    func testLogout_DropsWriteSupport() {
        let auth = scanLoginAuth()
        XCTAssertTrue(auth.supportsCollectionWrites)
        auth.logout()
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertNil(auth.collectionCredential)
        XCTAssertFalse(auth.supportsCollectionWrites)
    }

    func testWeChatScanLogin_SupportsWrites() {
        let auth = weChatScanAuth()
        XCTAssertNotNil(auth.collectionCredential, "wxuin is a usable account id for the credential")
        XCTAssertTrue(auth.canRenewCredential, "refresh_key alone is renewal material")
        XCTAssertTrue(auth.supportsCollectionWrites)
    }

    func testAppLogin_RefreshKeyOnly_CanRenew() {
        let auth = QQMusicAuth(persistsSession: false)
        auth.importCookies([
            "uin": "12345", "musickey": "KEY-1", "refresh_key": "RK-1",
        ], nickname: nil)
        XCTAssertTrue(auth.canRenewCredential)
        XCTAssertTrue(auth.supportsCollectionWrites)
    }

    func testCookieImport_EmptyRefreshToken_DoesNotCountAsRenewalMaterial() {
        let auth = QQMusicAuth(persistsSession: false)
        auth.importCookies([
            "uin": "12345", "musickey": "KEY-1", "refresh_token": "",
        ], nickname: nil)
        XCTAssertNotNil(auth.collectionCredential)
        XCTAssertFalse(auth.canRenewCredential, "An empty refresh_token is the same as no refresh_token")
        XCTAssertFalse(auth.supportsCollectionWrites)
    }

    // MARK: - Renewal timing (pure logic)

    func testCredentialExpiry_FromCreateTimePlusLifetime() throws {
        let auth = QQMusicAuth(persistsSession: false)
        auth.importCookies([
            "uin": "12345", "musickey": "KEY-1",
            "musickeyCreateTime": "1700000000", "keyExpiresIn": "7776000",
        ], nickname: nil)
        let expiry = try XCTUnwrap(auth.credentialExpiry)
        XCTAssertEqual(expiry.timeIntervalSince1970, 1_707_776_000, accuracy: 0.5)
    }

    func testCredentialExpiry_MissingOrInvalidFields_IsNil() {
        let missing = QQMusicAuth(persistsSession: false)
        missing.importCookies(["uin": "12345", "musickey": "KEY-1"], nickname: nil)
        XCTAssertNil(missing.credentialExpiry, "Without create time and lifetime there is no known expiry")

        let invalid = QQMusicAuth(persistsSession: false)
        invalid.importCookies([
            "uin": "12345", "musickey": "KEY-1",
            "musickeyCreateTime": "not-a-number", "keyExpiresIn": "7776000",
        ], nickname: nil)
        XCTAssertNil(invalid.credentialExpiry, "An unparsable create time is the same as no expiry")
    }

    func testRenewalConstants_MatchAuditClaims() {
        XCTAssertEqual(QQMusicAuth.renewalLeadTime, 6 * 60 * 60, "Renewal starts 6h before expiry")
        XCTAssertEqual(QQMusicAuth.playbackRenewalInterval, 10 * 60, "Playback forces a renewal check at most every 10 minutes")
        XCTAssertEqual(QQMusicAuth.renewalRetryDelay, 5 * 60, "A failed renewal backs off for 5 minutes")
    }

    @MainActor
    func testNextRenewalCheckDelay_FarExpiry_CappedAtOneHour() {
        // Expiry now + 7h: due at expiry - 6h = now + 1h, capped at 3600s.
        let now = Date()
        let auth = QQMusicAuth(persistsSession: false)
        auth.importCookies([
            "uin": "12345", "musickey": "KEY-1", "refresh_token": "RT-1",
            "musickeyCreateTime": String(Int(now.timeIntervalSince1970) - 3600),
            "keyExpiresIn": String(8 * 3600),
        ], nickname: nil)
        let delay = auth.nextRenewalCheckDelay(now: now)
        XCTAssertEqual(delay ?? -1, 3600, accuracy: 1.0)
    }

    @MainActor
    func testNextRenewalCheckDelay_NearExpiry_FlooredAtOneMinute() {
        // Expiry now + 1h is already inside the 6h lead window: check now,
        // floored at 60s so a due check never busy-loops.
        let now = Date()
        let auth = QQMusicAuth(persistsSession: false)
        auth.importCookies([
            "uin": "12345", "musickey": "KEY-1", "refresh_token": "RT-1",
            "musickeyCreateTime": String(Int(now.timeIntervalSince1970) - 3600),
            "keyExpiresIn": String(2 * 3600),
        ], nickname: nil)
        let delay = auth.nextRenewalCheckDelay(now: now)
        XCTAssertEqual(delay ?? -1, 60, accuracy: 1.0)
    }

    @MainActor
    func testNextRenewalCheckDelay_MidExpiry_LeadTimeApplied() {
        // Expiry now + 6.5h: due at expiry - 6h = now + 30min.
        let now = Date()
        let auth = QQMusicAuth(persistsSession: false)
        auth.importCookies([
            "uin": "12345", "musickey": "KEY-1", "refresh_token": "RT-1",
            "musickeyCreateTime": String(Int(now.timeIntervalSince1970) - 3600),
            "keyExpiresIn": String(Int(7.5 * 3600)),
        ], nickname: nil)
        let delay = auth.nextRenewalCheckDelay(now: now)
        XCTAssertEqual(delay ?? -1, 1800, accuracy: 1.0)
    }

    @MainActor
    func testNextRenewalCheckDelay_NoExpiry_DefaultsToOneHour() {
        // A scan login whose key carries no age: hourly check, capped at 3600s.
        let auth = QQMusicAuth(persistsSession: false)
        auth.importCookies([
            "uin": "12345", "musickey": "KEY-1", "refresh_token": "RT-1",
        ], nickname: nil)
        let delay = auth.nextRenewalCheckDelay(now: Date())
        XCTAssertEqual(delay ?? -1, 3600, accuracy: 1.0)
    }

    @MainActor
    func testNextRenewalCheckDelay_CookieImport_IsNil() {
        let delay = cookieImportAuth().nextRenewalCheckDelay(now: Date())
        XCTAssertNil(delay, "A login that cannot renew schedules no further check — the renewal loop ends instead of retrying forever")
    }

    @MainActor
    func testNextRenewalCheckDelay_LoggedOut_IsNil() {
        let delay = QQMusicAuth(persistsSession: false).nextRenewalCheckDelay(now: Date())
        XCTAssertNil(delay)
    }

    // MARK: - API-layer write gate (no network)

    func testWriteGateSeam_ScanLoginPasses_CookieImportRefused_LoggedOutRefused() throws {
        let scanAPI = api(auth: scanLoginAuth())
        let scanCredential = try scanAPI.collectionWriteCredential()
        XCTAssertEqual(scanCredential.id, "12345", "A login that can write passes the seam with its credential")

        let importAPI = api(auth: cookieImportAuth())
        XCTAssertThrowsError(try importAPI.collectionWriteCredential()) { error in
            guard case .unknown(let message) = error as? ProviderRequestError else {
                return XCTFail("Expected the .unknown gate error, got \(error)")
            }
            XCTAssertEqual(message, QQMusicAuth.collectionWriteUnsupportedMessage)
        }

        let loggedOutAPI = api(auth: QQMusicAuth(persistsSession: false))
        XCTAssertThrowsError(try loggedOutAPI.collectionWriteCredential()) { error in
            guard case .unknown(let message) = error as? ProviderRequestError else {
                return XCTFail("Expected the .unknown login error, got \(error)")
            }
            XCTAssertEqual(message, "请先登录 QQ 音乐")
        }
    }

    func testWriteGate_CookieImport_LikeRefused() async {
        let api = api(auth: cookieImportAuth())
        await assertWriteRefused { try await api.like(songID: 1, songmid: "003abc", liked: true) }
    }

    func testWriteGate_CookieImport_AllWritesRefused() async {
        let api = api(auth: cookieImportAuth())
        await assertWriteRefused { try await api.createPlaylist(name: "Gate", isPrivate: false) }
        await assertWriteRefused { try await api.deletePlaylist(tid: 1) }
        await assertWriteRefused { try await api.renamePlaylist(tid: 1, name: "NewName") }
        await assertWriteRefused { try await api.updatePlaylistTracks(tid: 1, songIDs: [1], adding: true) }
        await assertWriteRefused { try await api.subscribePlaylist(id: 1, subscribe: true) }
        await assertWriteRefused { try await api.subscribeAlbum(mid: "004abc", subscribe: true) }
        await assertWriteRefused { try await api.followArtist(mid: "002abc", follow: true) }
    }

    func testWriteGate_LoggedOut_LikeThrowsLoginError() async {
        let api = api(auth: QQMusicAuth(persistsSession: false))
        do {
            try await api.like(songID: 1, songmid: "003abc", liked: true)
            XCTFail("A logged-out login must refuse the write")
        } catch let error as ProviderRequestError {
            guard case .unknown(let message) = error else {
                return XCTFail("Expected the .unknown login error, got \(error)")
            }
            XCTAssertEqual(message, "请先登录 QQ 音乐")
        } catch {
            XCTFail("Expected ProviderRequestError, got \(error)")
        }
    }

    func testWriteGate_CookieImportNoKey_RefusedWithUnsupportedMessage() async {
        // Even without a music key, the message is the accurate one: this
        // login method cannot write, not "credential missing mid-write".
        let api = api(auth: cookieImportNoKeyAuth())
        await assertWriteRefused { try await api.like(songID: 1, songmid: "003abc", liked: true) }
    }
}
