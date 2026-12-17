import Foundation

/// 一起听 (listen together) room state: create / join / leave, progress
/// sync, member list.
///
/// Design:
/// - The host's playback drives the room: every member reports their
///   own transport changes (play / pause / track / seek) and follows
///   the latest server command, except their own echo. The playlist
///   itself is host-only: only the host reports queue snapshots, so a
///   member's local queue edits (or a similar-autoplay extension at a
///   natural tail) can never rewrite the room's list for everyone.
/// - Sync never touches local playback's iron laws. A remote command is
///   applied through the normal resolution chain
///   (`PlayerService.listenTogetherApplyPlayback` → `startPlaying`,
///   manual: false — a remote track change is automatic, so failure
///   memory is kept, exactly like an auto-advance). A sync failure only
///   flips the connection badge; local playback keeps going.
/// - The monitor ticks once a second. Local transport is detected by
///   diffing player snapshots on the tick (no Combine observers, one
///   mechanism for both directions), and the server is polled on the
///   same tick. Transport is applied only when the server command
///   actually changed — never re-seeked every poll.
/// - NetEase-only: every entry point requires the NetEase provider and
///   a MUSIC_U cookie. Under QQ / 酷狗 / 汽水 / 波点 the feature does
///   not exist (the menu entry leads to the login sheet instead).
@MainActor
final class ListenTogetherStore: ObservableObject {
    static let shared = ListenTogetherStore()

    @Published var room: MusicAPI.ListenTogetherRoom?
    @Published var isHost = false
    @Published var connectionState: ListenTogetherConnectionState = .idle
    @Published private(set) var operation: ListenTogetherOperation?
    @Published var lastSyncDate: Date?
    @Published var errorMessage: String?
    @Published var noticeMessage: String?
    /// Presentation flags for the room / login sheets. They live here —
    /// not in the menu button — because a `.sheet` attached inside a
    /// `Menu` never presents on iOS: the sheets are attached once at
    /// the Now Playing root (next to the sound-effects / source-picker
    /// sheets), and the menu button only flips these flags (2026-12-06,
    /// chen: 一起听点了也没反应).
    @Published var showRoom = false
    @Published var showLogin = false

    var isInRoom: Bool { room != nil }
    var isBusy: Bool { operation != nil }

    /// The share link for the room: song + room + inviter, so a friend
    /// pasting it into the join box lands in this room.
    var invitationURL: URL? {
        guard let room,
              let inviterID = localUserID.map(String.init) ?? nonEmpty(room.creatorID),
              let songID = PlayerService.shared.currentTrack?.id else {
            return nil
        }
        var components = URLComponents(
            string: "https://st.music.163.com/listen-together/share/"
        )
        components?.queryItems = [
            URLQueryItem(name: "songId", value: String(songID)),
            URLQueryItem(name: "roomId", value: room.id),
            URLQueryItem(name: "inviterId", value: inviterID),
        ]
        return components?.url
    }

    /// The gate the menu entry and the sheet both use: NetEase provider
    /// and a NetEase login cookie. A profile is not required here — the
    /// store fetches it with `userAccount()` when it needs the user id,
    /// so a fresh login works before the library bootstrap finishes.
    static var isNetEaseLoggedIn: Bool {
        MusicProviderContext.shared.current == .netease && MusicClient.shared.isLoggedIn
    }

    /// The menu entry's tap: NetEase logged in → room sheet, else the
    /// NetEase login sheet; after a successful login the room opens.
    func requestOpen() {
        if Self.isNetEaseLoggedIn {
            showRoom = true
        } else {
            showLogin = true
        }
    }

    /// The login sheet's onDone: close it, then open the room the tap
    /// was originally for (after the dismiss lands).
    func loginDidFinish() {
        showLogin = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            if Self.isNetEaseLoggedIn {
                self.showRoom = true
            }
        }
    }

    private var localUserID: Int?
    private var clientSequence = 0
    /// Sequences of commands this device just reported. The server
    /// echoes them back on the next poll; those echoes must not seek
    /// backward over playback that already moved on.
    private var locallyReportedCommandSequences: [Int] = []
    private var monitorTask: Task<Void, Never>?
    private var transportReportTask: Task<Void, Never>?
    private var pendingTransportReport: PendingListenTogetherTransportReport?
    private var sessionRevision = 0
    private var synchronizingSession: Int?
    private var lastPlaylistSignature: String?
    private var lastCommandSignature: String?
    private var lastReportedQueueIDs: [Int] = []
    private var lastLocalSnapshot: ListenTogetherPlaybackSnapshot?
    private var consecutiveSyncFailures = 0
    /// Whether the "network is down" notice is currently shown: set
    /// once when the device itself goes offline, cleared on the next
    /// successful sync, so it never goes stale or repeats every tick.
    private var offlineNoticeShown = false
    /// When the listener last acted locally (tap play/pause, skip, or
    /// seek): a remote command that arrives after this moment is older
    /// than the local action and must not reverse it.
    private var lastLocalActionAt: Date?

    private init() {}

    // MARK: - Room lifecycle

    func createRoom() async {
        guard !isBusy, !isInRoom else { return }
        guard PlayerService.shared.currentTrack != nil else {
            errorMessage = String(localized: "先播放一首歌，再创建房间")
            return
        }
        guard Self.isNetEaseLoggedIn else {
            errorMessage = String(localized: "一起听需要登录网易云账号")
            return
        }

        operation = .creating
        errorMessage = nil
        noticeMessage = nil
        defer { operation = nil }

        do {
            guard let profile = try await MusicAPI.userAccount() else {
                throw MusicAPIError.needLogin
            }
            let payload = try await MusicAPI.createListenTogetherRoom()
            guard let createdRoom = payload.roomInfo else {
                throw ListenTogetherSessionError.missingRoom
            }

            establishSession(room: createdRoom, localUserID: profile.userId)
            do {
                try await sendPlaylistSnapshot()
                try await sendCurrentPlaybackCommand(type: .goTo)
                try await sendHeartbeat()
            } catch is CancellationError {
                startMonitoring()
                return
            } catch {
                // The room exists; only its first sync failed.
                connectionState = .reconnecting
                errorMessage = String(localized: "房间已创建，但首次同步失败：\(error.localizedDescription)")
            }
            startMonitoring()
        } catch is CancellationError {
            return
        } catch {
            if isInRoom {
                clearSession()
            }
            errorMessage = error.localizedDescription
        }
    }

    func joinRoom(invitationText: String) async {
        guard !isBusy, !isInRoom else { return }
        guard Self.isNetEaseLoggedIn else {
            errorMessage = String(localized: "一起听需要登录网易云账号")
            return
        }

        operation = .joining
        errorMessage = nil
        noticeMessage = nil
        defer { operation = nil }

        do {
            let invitation = try ListenTogetherInvitation(text: invitationText)
            guard let profile = try await MusicAPI.userAccount() else {
                throw MusicAPIError.needLogin
            }
            let roomCheck = try await MusicAPI.checkListenTogetherRoom(roomID: invitation.roomID)
            guard roomCheck.isJoinable else {
                throw ListenTogetherSessionError.roomUnavailable(roomCheck.status)
            }

            let payload = try await MusicAPI.acceptListenTogetherInvitation(
                roomID: invitation.roomID,
                inviterID: invitation.inviterID
            )
            let joinedRoom: MusicAPI.ListenTogetherRoom
            if let acceptedRoom = payload.roomInfo {
                joinedRoom = acceptedRoom
            } else {
                let status = try await MusicAPI.listenTogetherRoomStatus()
                guard status.isInRoom,
                      let statusRoom = status.roomInfo,
                      statusRoom.id == invitation.roomID else {
                    throw ListenTogetherSessionError.missingRoom
                }
                joinedRoom = statusRoom
            }

            establishSession(room: joinedRoom, localUserID: profile.userId)
            do {
                try await synchronizeFromServer(initial: true)
                try await sendHeartbeat()
            } catch is CancellationError {
                startMonitoring()
                return
            } catch {
                // Joined, but the first sync failed: keep the room and
                // let the monitor repair it instead of dropping out.
                connectionState = .reconnecting
                errorMessage = String(localized: "已加入房间，正在等待房主的播放状态：\(error.localizedDescription)")
            }
            startMonitoring()
        } catch is CancellationError {
            return
        } catch {
            if isInRoom {
                clearSession()
            }
            errorMessage = error.localizedDescription
        }
    }

    func leaveRoom() async {
        guard !isBusy, let room else { return }

        operation = .leaving
        errorMessage = nil
        do {
            try await MusicAPI.endListenTogetherRoom(roomID: room.id)
        } catch is CancellationError {
            operation = nil
            return
        } catch {
            // The server did not confirm the exit, so the room may
            // still exist there: do not clear the local session (that
            // would strand the room server-side while this device
            // thinks it left). Stay in the room and surface the error
            // so the user can retry the leave.
            operation = nil
            errorMessage = String(localized: "离开房间失败，服务器没有确认：\(error.localizedDescription)")
            return
        }

        clearSession()
        operation = nil
    }

    /// Manual refresh from the sync-status row.
    func refresh() async {
        guard !isBusy, isInRoom else { return }
        do {
            try await refreshRoomStatus()
            guard isInRoom else { return }
            try await synchronizeFromServer(initial: false)
            try await sendHeartbeat()
            connectionState = .connected
            consecutiveSyncFailures = 0
            lastSyncDate = .now
        } catch is CancellationError {
            return
        } catch {
            connectionState = .reconnecting
            errorMessage = error.localizedDescription
        }
    }

    /// Restores a room the account is already in (launch / login).
    /// A missing room is a normal state, not an error: it just returns.
    func restoreSession() async {
        guard !isInRoom, Self.isNetEaseLoggedIn else { return }
        do {
            async let profile = MusicAPI.userAccount()
            async let roomStatus = MusicAPI.listenTogetherRoomStatus()
            let (loadedProfile, status) = try await (profile, roomStatus)
            guard let loadedProfile,
                  status.isInRoom,
                  let restoredRoom = status.roomInfo,
                  !restoredRoom.id.isEmpty else {
                return
            }

            establishSession(room: restoredRoom, localUserID: loadedProfile.userId)
            do {
                try await synchronizeFromServer(initial: true)
            } catch is CancellationError {
                startMonitoring()
                return
            } catch {
                connectionState = .reconnecting
            }
            startMonitoring()
        } catch is CancellationError {
            return
        } catch {
            return
        }
    }

    func dismissError() {
        errorMessage = nil
    }

    func dismissNotice() {
        noticeMessage = nil
    }

    // MARK: - Session bookkeeping

    private func establishSession(room: MusicAPI.ListenTogetherRoom, localUserID: Int) {
        sessionRevision += 1
        monitorTask?.cancel()
        transportReportTask?.cancel()
        transportReportTask = nil
        pendingTransportReport = nil
        self.room = room
        self.localUserID = localUserID
        isHost = ListenTogetherSync.isHost(roomCreatorID: room.creatorID, localUserID: localUserID)
        clientSequence = 0
        locallyReportedCommandSequences = []
        lastPlaylistSignature = nil
        lastCommandSignature = nil
        lastReportedQueueIDs = PlayerService.shared.queue.map(\.id)
        lastLocalSnapshot = ListenTogetherSync.snapshot(of: PlayerService.shared)
        lastLocalActionAt = nil
        consecutiveSyncFailures = 0
        connectionState = .connected
        lastSyncDate = nil
        #if os(iOS)
        // The room takes over the queue: a liked-roam loop or a 心动模式
        // session underneath would fight it at the next natural tail, so
        // both stand down on entry. They do not resume on leave; the user
        // re-enters them explicitly.
        PlayerService.shared.listenTogetherBeginSession()
        #endif
    }

    private func clearSession(notice: String? = nil) {
        sessionRevision += 1
        monitorTask?.cancel()
        monitorTask = nil
        transportReportTask?.cancel()
        transportReportTask = nil
        pendingTransportReport = nil
        room = nil
        localUserID = nil
        isHost = false
        clientSequence = 0
        locallyReportedCommandSequences = []
        lastPlaylistSignature = nil
        lastCommandSignature = nil
        lastReportedQueueIDs = []
        lastLocalSnapshot = nil
        lastLocalActionAt = nil
        consecutiveSyncFailures = 0
        connectionState = .idle
        lastSyncDate = nil
        // Local playback is deliberately untouched: leaving a room never
        // stops the song playing on this device. But the room queue
        // displaced the listener's own queue on entry — leaving puts
        // that queue back (same track, same position).
        PlayerService.shared.restoreDisplacedQueue()
        if let notice {
            noticeMessage = notice
        }
    }

    private func nonEmpty(_ value: String) -> String? {
        value.isEmpty ? nil : value
    }

    // MARK: - Monitoring (1 s tick)

    private func startMonitoring() {
        monitorTask?.cancel()
        monitorTask = Task { @MainActor [weak self] in
            await self?.monitorSession()
        }
    }

    private func monitorSession() async {
        var tick = 0
        while !Task.isCancelled, isInRoom {
            tick += 1
            await pollServer(includesRoomStatus: tick == 1 || tick.isMultiple(of: 3))
            // A dead network must not spin the 1 s poll: back off while
            // sync keeps failing (1 s → 2 s → 4 s → 8 s), and return to
            // 1 s as soon as a poll succeeds.
            let backoffSeconds = min(8, 1 << min(consecutiveSyncFailures, 3))
            do {
                try await Task.sleep(for: .seconds(backoffSeconds))
            } catch {
                return
            }
        }
    }

    private func pollServer(includesRoomStatus: Bool) async {
        let session = sessionRevision
        // Stamp a local tap that happened since the last snapshot, so
        // a remote command already in flight cannot reverse it below.
        noteLocalActionIfNeeded()
        do {
            // A logout or a provider switch ends the room locally: the
            // NetEase session the room belongs to is gone either way.
            guard Self.isNetEaseLoggedIn else {
                clearSession(notice: String(localized: "网易登录已失效，一起听已结束"))
                return
            }
            await reportLocalTransportIfNeeded()
            guard isInRoom, sessionRevision == session else { return }
            await reportHostPlaylistIfNeeded()
            guard isInRoom, sessionRevision == session else { return }

            try await synchronizeFromServer(initial: false)
            guard isInRoom, sessionRevision == session else { return }

            if includesRoomStatus {
                try await refreshRoomStatus()
                guard isInRoom, sessionRevision == session else { return }
                try await sendHeartbeat()
            }

            guard sessionRevision == session else { return }
            consecutiveSyncFailures = 0
            connectionState = .connected
            lastSyncDate = .now
            if offlineNoticeShown {
                offlineNoticeShown = false
                errorMessage = nil
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, sessionRevision == session else { return }
            // Sync failures never stop local playback: only the badge
            // flips to reconnecting, and the next tick retries.
            consecutiveSyncFailures += 1
            if consecutiveSyncFailures >= 2 {
                connectionState = .reconnecting
                // The device itself is offline, not just the server
                // slow: say so once, instead of leaving the badge to
                // guess. Unknown network state is not offline.
                let network = DownloadManager.shared.network
                if network.isKnown, !network.connected, !offlineNoticeShown {
                    offlineNoticeShown = true
                    errorMessage = String(localized: "网络已断开，一起听等待重连")
                }
            }
        }
    }

    /// Stamps the moment the listener last acted locally (play/pause,
    /// skip, or seek), so a remote command that was already in flight
    /// when the tap landed cannot reverse it in this tick. Runs before
    /// the host's transport report, which also diffs against the same
    /// snapshot.
    private func noteLocalActionIfNeeded() {
        #if os(iOS)
        let player = PlayerService.shared
        let current = ListenTogetherSync.snapshot(of: player)
        guard let previous = lastLocalSnapshot,
              ListenTogetherSync.localChange(
                from: previous,
                to: current,
                queueIDs: player.queue.map(\.id)
              ) != .none
        else { return }
        lastLocalActionAt = .now
        #endif
    }

    private func refreshRoomStatus() async throws {
        guard let expectedRoom = room else { return }
        let session = sessionRevision
        let status = try await MusicAPI.listenTogetherRoomStatus()
        try Task.checkCancellation()
        guard sessionRevision == session else { return }
        guard status.isInRoom else {
            clearSession(notice: String(localized: "房间已结束"))
            return
        }
        guard let updatedRoom = status.roomInfo else { return }
        guard updatedRoom.id == expectedRoom.id else {
            clearSession(notice: String(localized: "账号已加入另一个房间"))
            return
        }
        // Member changes need a prompt, not a silent row swap: diff the
        // server's member list against the one already shown. The local
        // user's own join is not announced.
        let joined = updatedRoom.users.filter { user in
            !expectedRoom.users.contains(where: { $0.id == user.id })
        }
        let left = expectedRoom.users.filter { user in
            !updatedRoom.users.contains(where: { $0.id == user.id })
        }
        room = updatedRoom
        // Room user ids are strings; the local id is an Int, so compare
        // through its string form (nil local id excludes nobody).
        let localUserIDString = localUserID.map(String.init)
        for user in joined where user.id != localUserIDString {
            ToastCenter.shared.show(String(localized: "\(user.nickname) 加入了房间"))
        }
        for user in left where user.id != localUserIDString {
            ToastCenter.shared.show(String(localized: "\(user.nickname) 离开了房间"))
        }
        if let localUserID {
            let wasHost = isHost
            isHost = ListenTogetherSync.isHost(roomCreatorID: updatedRoom.creatorID, localUserID: localUserID)
            if isHost != wasHost {
                // The host changed hands: the old baseline (sequence
                // numbers, snapshot, reported records, signatures)
                // belongs to the previous host's commands. Reset it so
                // a stale sequence or snapshot cannot echo or reverse
                // the new host's first commands.
                clientSequence = 0
                locallyReportedCommandSequences = []
                lastLocalSnapshot = ListenTogetherSync.snapshot(of: PlayerService.shared)
                lastLocalActionAt = nil
                lastPlaylistSignature = nil
                lastCommandSignature = nil
                lastReportedQueueIDs = PlayerService.shared.queue.map(\.id)
            }
        }
    }

    // MARK: - Sync from the server

    private func synchronizeFromServer(initial: Bool) async throws {
        guard let room, operation != .leaving else { return }
        let session = sessionRevision
        guard synchronizingSession != session, transportReportTask == nil else { return }
        synchronizingSession = session
        defer {
            if synchronizingSession == session {
                synchronizingSession = nil
            }
        }
        // The remote command predates this request: its progress is
        // stale by the round-trip (and the song load below), so the
        // elapsed time is added back when the command is applied.
        let pollStartedAt = Date()
        let payload = try await MusicAPI.listenTogetherPlayback(roomID: room.id)
        try Task.checkCancellation()
        guard sessionRevision == session, operation != .leaving else { return }

        let playlistSignature = ListenTogetherSync.signature(for: payload.playlist)
        let commandSignature = ListenTogetherSync.signature(for: payload.playCommand)
        let playlistChanged = playlistSignature != lastPlaylistSignature
        let commandChanged = commandSignature != lastCommandSignature
        // The room list is authoritative: a local queue that drifted
        // from it (e.g. a similar-autoplay extension at a natural tail)
        // is repaired even when the server playlist itself did not
        // change, so the next poll does not keep re-adopting it.
        let serverSongIDs = payload.playlist?.playbackSongIDs ?? []
        let queueDrifted = ListenTogetherSync.queueNeedsRepair(
            localIDs: PlayerService.shared.queue.map(\.id),
            serverIDs: serverSongIDs
        )
        guard initial || playlistChanged || commandChanged || queueDrifted else { return }

        let command = payload.playCommand
        var appliesTransport = initial || (
            commandChanged && command != nil && !ListenTogetherSync.isEcho(
                command: command,
                localUserID: localUserID,
                reportedSequences: locallyReportedCommandSequences
            )
        )
        // Timestamp arbitration: a local tap that landed while this
        // poll was in flight is newer than the command it returns, so
        // the remote transport is skipped this round instead of
        // reversing the tap. The playlist is still adopted and the
        // signatures still advance, so the next poll re-syncs.
        if appliesTransport,
           let lastLocalActionAt, lastLocalActionAt > pollStartedAt {
            appliesTransport = false
        }
        if !appliesTransport, !playlistChanged, !queueDrifted {
            lastCommandSignature = commandSignature
            return
        }

        var songIDs = payload.playlist?.playbackSongIDs ?? []
        if songIDs.isEmpty {
            songIDs = PlayerService.shared.queue.map(\.id)
        }
        let targetSongID = (appliesTransport ? command?.targetSongNumericID : nil)
            ?? PlayerService.shared.currentTrack?.id ?? songIDs.first
        guard let targetSongID else {
            throw ListenTogetherSessionError.invalidPlaybackState
        }
        if !songIDs.contains(targetSongID) {
            songIDs.append(targetSongID)
        }

        let songs: [Track]
        if songIDs == PlayerService.shared.queue.map(\.id) {
            songs = PlayerService.shared.queue
        } else {
            songs = try await loadSongsPreservingOrder(ids: songIDs)
        }
        try Task.checkCancellation()
        guard sessionRevision == session, operation != .leaving else { return }
        guard songs.contains(where: { $0.id == targetSongID }) else {
            throw ListenTogetherSessionError.invalidPlaybackState
        }

        if appliesTransport {
            let shouldPlay = command?.shouldPlay ?? lastLocalSnapshot?.isPlaying ?? PlayerService.shared.isPlaying
            let rawProgress = command.map { TimeInterval($0.progressMilliseconds) / 1_000 }
                ?? PlayerService.shared.progress
            // Compensate the poll + load latency: a playing command's
            // playhead has advanced since the server recorded it, so
            // applying the raw value would seek backward and read as
            // drift on the next poll. A paused command stays frozen.
            let progress = ListenTogetherSync.expectedRemoteProgress(
                commandProgress: rawProgress,
                commandIsPlaying: shouldPlay,
                secondsSinceCommand: Date().timeIntervalSince(pollStartedAt)
            )
            #if os(iOS)
            PlayerService.shared.listenTogetherApplyPlayback(
                tracks: songs,
                targetSongID: targetSongID,
                progress: progress,
                isPlaying: shouldPlay
            )
            #endif
            lastLocalSnapshot = ListenTogetherPlaybackSnapshot(
                trackID: targetSongID,
                isPlaying: shouldPlay,
                progress: progress,
                at: .now
            )
            lastReportedQueueIDs = songs.map(\.id)
        } else {
            #if os(iOS)
            PlayerService.shared.listenTogetherAdoptQueue(songs, keepingCurrentID: PlayerService.shared.currentTrack?.id)
            #endif
            lastReportedQueueIDs = songs.map(\.id)
        }
        guard sessionRevision == session, operation != .leaving else { return }
        lastPlaylistSignature = playlistSignature
        lastCommandSignature = commandSignature
    }

    /// Loads tracks the room lists but this device has never seen,
    /// through the normal song-details chain (first playable source
    /// still resolves per song at play time, as usual). Order is the
    /// room's order, not the server's reply order.
    private func loadSongsPreservingOrder(ids: [Int]) async throws -> [Track] {
        var loadedByID: [Int: Track] = [:]
        for track in PlayerService.shared.queue {
            loadedByID[track.id] = track
        }
        let missingIDs = ids.filter { loadedByID[$0] == nil }
        var start = 0
        while start < missingIDs.count {
            try Task.checkCancellation()
            let end = min(start + 100, missingIDs.count)
            let page = try await MusicAPI.songDetails(ids: Array(missingIDs[start..<end]))
            for track in page.songs {
                loadedByID[track.id] = track
            }
            start = end
        }
        return ids.compactMap { loadedByID[$0] }
    }

    // MARK: - Reporting local transport

    /// Diffs the player against the last reported / applied snapshot.
    /// Runs on the monitor tick, so a local play / pause / skip / seek
    /// reaches the room within a second — fast enough for shared
    /// listening, and one mechanism instead of a second observer.
    private func reportLocalTransportIfNeeded() async {
        // Only the host drives the room: a member's local play / pause /
        // skip / seek must never become a room command, or any listener
        // could pause or skip the song for everyone.
        guard isHost, isInRoom, operation != .leaving else { return }
        let player = PlayerService.shared
        let current = ListenTogetherSync.snapshot(of: player)
        guard let previous = lastLocalSnapshot else {
            lastLocalSnapshot = current
            return
        }
        let change = ListenTogetherSync.localChange(
            from: previous,
            to: current,
            queueIDs: player.queue.map(\.id)
        )
        switch change {
        case .none:
            return
        case .trackChanged(let type, let formerSongID, let targetSongID, let isPlaying, let progress):
            lastLocalSnapshot = current
            await reportTransport(
                type: type,
                formerSongID: formerSongID,
                targetSongID: targetSongID,
                isPlaying: isPlaying,
                progress: progress
            )
        case .playStateChanged(let isPlaying, let progress):
            lastLocalSnapshot = current
            await reportTransport(
                type: isPlaying ? .play : .pause,
                formerSongID: current.trackID,
                targetSongID: current.trackID,
                isPlaying: isPlaying,
                progress: progress
            )
        case .seeked(let progress):
            lastLocalSnapshot = current
            await reportTransport(
                type: .progress,
                formerSongID: current.trackID,
                targetSongID: current.trackID,
                isPlaying: current.isPlaying,
                progress: progress
            )
        }
    }

    private func reportTransport(
        type: ListenTogetherCommandType,
        formerSongID: Int?,
        targetSongID: Int?,
        isPlaying: Bool,
        progress: TimeInterval
    ) async {
        guard let room, let targetSongID else { return }
        // Merge nearby actions before sending: a skip followed at once
        // by a pause reports as one pause on the new song, not two
        // commands racing each other. The send runs serially so a newer
        // action can never be overtaken by an older one.
        pendingTransportReport = PendingListenTogetherTransportReport(
            type: type,
            formerSongID: formerSongID,
            targetSongID: targetSongID,
            isPlaying: isPlaying,
            progressMilliseconds: Int64((progress * 1_000).rounded())
        )
        guard transportReportTask == nil else { return }
        let session = sessionRevision
        transportReportTask = Task { @MainActor [weak self] in
            await self?.sendPendingTransportReports(session: session)
        }
    }

    private func sendPendingTransportReports(session: Int) async {
        defer {
            if sessionRevision == session {
                transportReportTask = nil
            }
        }
        while !Task.isCancelled, sessionRevision == session,
              pendingTransportReport != nil {
            var pending: PendingListenTogetherTransportReport?
            do {
                try await Task.sleep(for: .milliseconds(40))
                guard sessionRevision == session, operation != .leaving,
                      let next = pendingTransportReport else { return }
                pending = next
                pendingTransportReport = nil
                try await sendCommand(
                    type: next.type,
                    formerSongID: next.formerSongID,
                    targetSongID: next.targetSongID,
                    isPlaying: next.isPlaying,
                    progressMilliseconds: next.progressMilliseconds
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, sessionRevision == session else { return }
                connectionState = .reconnecting
                // A failed send must not drop the report: unless a newer
                // action already replaced it, put it back so the next
                // pass retries it — after a pause, so a dead network
                // does not spin the retry loop.
                if pendingTransportReport == nil, let failed = pending {
                    pendingTransportReport = failed
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func sendCommand(
        type: ListenTogetherCommandType,
        formerSongID: Int?,
        targetSongID: Int,
        isPlaying: Bool,
        progressMilliseconds: Int64
    ) async throws {
        guard let room else { return }
        clientSequence += 1
        locallyReportedCommandSequences.append(clientSequence)
        if locallyReportedCommandSequences.count > 16 {
            locallyReportedCommandSequences.removeFirst()
        }
        try await MusicAPI.reportListenTogetherCommand(
            roomID: room.id,
            commandType: type,
            progressMilliseconds: progressMilliseconds,
            isPlaying: isPlaying,
            formerSongID: formerSongID,
            targetSongID: targetSongID,
            clientSequence: clientSequence
        )
    }

    private func sendCurrentPlaybackCommand(type: ListenTogetherCommandType) async throws {
        guard let songID = PlayerService.shared.currentTrack?.id else {
            throw ListenTogetherSessionError.noCurrentSong
        }
        try await sendCommand(
            type: type,
            formerSongID: songID,
            targetSongID: songID,
            isPlaying: PlayerService.shared.isPlaying,
            progressMilliseconds: Int64((PlayerService.shared.progress * 1_000).rounded())
        )
    }

    // MARK: - Reporting the playlist (host only)

    private func reportHostPlaylistIfNeeded() async {
        guard isInRoom, isHost, operation != .leaving else { return }
        let queueIDs = PlayerService.shared.queue.map(\.id)
        guard queueIDs != lastReportedQueueIDs, !queueIDs.isEmpty else { return }
        do {
            try await sendPlaylistSnapshot()
        } catch is CancellationError {
            return
        } catch {
            connectionState = .reconnecting
        }
    }

    private func sendPlaylistSnapshot() async throws {
        guard let room, let localUserID else {
            throw ListenTogetherSessionError.missingAccount
        }
        let player = PlayerService.shared
        let displaySongIDs = player.queue.map(\.id)
        guard !displaySongIDs.isEmpty else {
            throw ListenTogetherSessionError.noCurrentSong
        }
        let randomSongIDs = player.shuffleEnabled
            ? player.shuffledQueue.map(\.id)
            : displaySongIDs
        clientSequence += 1
        try await MusicAPI.reportListenTogetherPlaylist(
            roomID: room.id,
            userID: localUserID,
            version: clientSequence,
            displaySongIDs: displaySongIDs,
            randomSongIDs: randomSongIDs.isEmpty ? displaySongIDs : randomSongIDs
        )
        lastReportedQueueIDs = displaySongIDs
    }

    private func sendHeartbeat() async throws {
        guard let room,
              let songID = PlayerService.shared.currentTrack?.id else {
            return
        }
        try await MusicAPI.sendListenTogetherHeartbeat(
            roomID: room.id,
            songID: songID,
            isPlaying: PlayerService.shared.isPlaying,
            progressMilliseconds: Int64((PlayerService.shared.progress * 1_000).rounded())
        )
    }
}

// MARK: - Supporting types

enum ListenTogetherConnectionState: Equatable {
    case idle
    case connected
    case reconnecting
}

enum ListenTogetherOperation: Equatable {
    case creating
    case joining
    case leaving
}

enum ListenTogetherSessionError: LocalizedError {
    case noCurrentSong
    case roomUnavailable(String?)
    case missingRoom
    case missingAccount
    case invalidPlaybackState

    var errorDescription: String? {
        switch self {
        case .noCurrentSong:
            String(localized: "先播放一首歌，再创建房间")
        case .roomUnavailable(let status):
            if status?.uppercased() == "FULL" {
                String(localized: "房间已满，换个时间再来")
            } else {
                String(localized: "这个房间现在进不去")
            }
        case .missingRoom:
            String(localized: "没有找到房间，请检查邀请链接")
        case .missingAccount:
            String(localized: "需要登录网易云账号")
        case .invalidPlaybackState:
            String(localized: "房间的播放状态读不懂，稍后再试")
        }
    }
}

/// One playback command this device is about to report, merged from
/// nearby local actions before it is sent.
struct PendingListenTogetherTransportReport {
    let type: ListenTogetherCommandType
    let formerSongID: Int?
    let targetSongID: Int
    let isPlaying: Bool
    let progressMilliseconds: Int64
}

// MARK: - Pure sync logic (unit-tested, no player, no network)

/// A point-in-time read of local playback, for diffing.
struct ListenTogetherPlaybackSnapshot: Equatable {
    let trackID: Int?
    let isPlaying: Bool
    let progress: TimeInterval
    let at: Date
}

/// What changed locally since the last snapshot, if anything.
enum ListenTogetherLocalChange: Equatable {
    case none
    case trackChanged(type: ListenTogetherCommandType, formerSongID: Int?, targetSongID: Int, isPlaying: Bool, progress: TimeInterval)
    case playStateChanged(isPlaying: Bool, progress: TimeInterval)
    case seeked(progress: TimeInterval)
}

enum ListenTogetherSync {
    /// Progress drift worth a seek. Below this, the member just keeps
    /// playing: re-seeking on every poll would stutter the song.
    static let seekThreshold: TimeInterval = 2

    /// Reads @MainActor player state, so this one helper is @MainActor
    /// with it; the rest of the sync math stays plain and testable.
    @MainActor
    static func snapshot(of player: PlayerService) -> ListenTogetherPlaybackSnapshot {
        ListenTogetherPlaybackSnapshot(
            trackID: player.currentTrack?.id,
            isPlaying: player.isPlaying,
            progress: player.progress,
            at: .now
        )
    }

    /// Where the remote playhead should be by now, given the command's
    /// progress and whether it was playing when the command arrived.
    /// A paused command's progress is frozen; a playing one advances
    /// in real time.
    static func expectedRemoteProgress(
        commandProgress: TimeInterval,
        commandIsPlaying: Bool,
        secondsSinceCommand: TimeInterval
    ) -> TimeInterval {
        commandIsPlaying ? commandProgress + max(secondsSinceCommand, 0) : commandProgress
    }

    /// Whether the local playhead is far enough from the remote one to
    /// be worth a seek.
    static func shouldSeek(
        localProgress: TimeInterval,
        expectedRemoteProgress: TimeInterval,
        threshold: TimeInterval = seekThreshold
    ) -> Bool {
        abs(localProgress - expectedRemoteProgress) > threshold
    }

    /// The seek target, or nil when the drift is inside the threshold.
    static func seekTarget(
        localProgress: TimeInterval,
        remoteProgress: TimeInterval,
        threshold: TimeInterval = seekThreshold
    ) -> TimeInterval? {
        shouldSeek(localProgress: localProgress, expectedRemoteProgress: remoteProgress, threshold: threshold)
            ? remoteProgress
            : nil
    }

    /// Diffs two snapshots. Expected progress advances in real time
    /// while playing and freezes while paused, so a plain second of
    /// playback is not mistaken for a seek.
    static func localChange(
        from previous: ListenTogetherPlaybackSnapshot,
        to current: ListenTogetherPlaybackSnapshot,
        queueIDs: [Int]
    ) -> ListenTogetherLocalChange {
        if current.trackID != previous.trackID {
            guard let targetSongID = current.trackID else {
                // Playback drained (queue ended): nothing to report —
                // the room's last command still stands for the others.
                return .none
            }
            let type = commandTypeForTrackChange(
                from: previous.trackID,
                to: targetSongID,
                queueIDs: queueIDs
            )
            return .trackChanged(
                type: type,
                formerSongID: previous.trackID,
                targetSongID: targetSongID,
                isPlaying: current.isPlaying,
                progress: current.progress
            )
        }
        if current.isPlaying != previous.isPlaying {
            return .playStateChanged(isPlaying: current.isPlaying, progress: current.progress)
        }
        let elapsed = current.at.timeIntervalSince(previous.at)
        let expected = expectedRemoteProgress(
            commandProgress: previous.progress,
            commandIsPlaying: previous.isPlaying,
            secondsSinceCommand: elapsed
        )
        if shouldSeek(localProgress: current.progress, expectedRemoteProgress: expected) {
            return .seeked(progress: current.progress)
        }
        return .none
    }

    /// NEXT when the new song follows the old one in the queue, PREV
    /// when it precedes it, GOTO otherwise (tap a queue row, a fresh
    /// play, or a song from outside the queue).
    static func commandTypeForTrackChange(
        from formerSongID: Int?,
        to targetSongID: Int,
        queueIDs: [Int]
    ) -> ListenTogetherCommandType {
        guard let formerSongID,
              let formerIndex = queueIDs.firstIndex(of: formerSongID),
              let targetIndex = queueIDs.firstIndex(of: targetSongID) else {
            return .goTo
        }
        if targetIndex == formerIndex + 1 { return .next }
        if targetIndex == formerIndex - 1 { return .previous }
        return .goTo
    }

    /// Whether a polled server command is this device's own echo:
    /// same account, and a client sequence this device just reported.
    /// Echoes are ignored so a report never seeks backward over
    /// playback that already moved on.
    static func isEcho(
        command: MusicAPI.ListenTogetherPlayCommand?,
        localUserID: Int?,
        reportedSequences: [Int]
    ) -> Bool {
        guard let command,
              let localUserID,
              command.userID == String(localUserID),
              let sequence = Int(exactly: command.clientSequence) else {
            return false
        }
        return reportedSequences.contains(sequence)
    }

    static func isHost(roomCreatorID: String, localUserID: Int) -> Bool {
        roomCreatorID == String(localUserID)
    }

    /// Whether the local queue has drifted from the room's playlist
    /// and needs to be re-adopted (e.g. a member's similar-autoplay
    /// extension at a natural tail — the room list wins).
    static func queueNeedsRepair(localIDs: [Int], serverIDs: [Int]) -> Bool {
        localIDs != serverIDs
    }

    static func signature(for playlist: MusicAPI.ListenTogetherPlaylistSnapshot?) -> String? {
        guard let playlist else { return nil }
        let ids = playlist.playbackSongIDs.map(String.init).joined(separator: ",")
        let versions = playlist.versions.map {
            "\($0.userID):\($0.version)"
        }.joined(separator: ",")
        return "\(playlist.playMode ?? "")|\(ids)|\(versions)"
    }

    static func signature(for command: MusicAPI.ListenTogetherPlayCommand?) -> String? {
        guard let command else { return nil }
        return [
            String(command.serverSequence),
            String(command.clientSequence),
            command.userID ?? "",
            command.commandType ?? "",
            command.targetSongID ?? "",
            String(command.progressMilliseconds),
            command.playStatus ?? "",
        ].joined(separator: "|")
    }
}
