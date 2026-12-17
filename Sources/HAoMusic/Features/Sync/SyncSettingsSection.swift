import SwiftUI
import UniformTypeIdentifiers

struct SyncSettingsSection: View {
    @ObservedObject private var sync = SyncService.shared
    @StateObject private var filePicker = FilePicker()
    @State private var connectionError: String?
    @State private var passphraseMode: LoginPassphraseMode?

    private var errorMessage: String? { connectionError ?? sync.errorMessage }

    var body: some View {
        Section {
            Toggle("同步", isOn: Binding(
                get: { sync.enabled },
                set: { enabled in
                    Task {
                        connectionError = nil
                        if enabled {
                            do {
                                if try await !sync.enable() {
                                    pickSyncDirectory()
                                }
                            }
                            catch is CancellationError { return }
                            catch { connectionError = error.localizedDescription }
                        } else { await sync.disable() }
                    }
                }
            ))
            if sync.enabled {
                Toggle("登录同步", isOn: Binding(
                    get: { sync.loginEnabled },
                    set: { enabled in
                        // Nothing is shared until this device holds the folder's key.
                        if enabled, sync.loginKeyState != .unlocked {
                            passphraseMode = sync.loginKeyState == .unset ? .create : .unlock
                        } else {
                            Task { await sync.setLoginEnabled(enabled) }
                        }
                    }
                ))

                if sync.loginEnabled, sync.connected { passphraseButtons }
            }
            if !sync.connected, sync.enabled || errorMessage != nil {
                Button("重新连接") {
                    pickSyncDirectory()
                }
                #if os(macOS)
                .controlSize(.small)
                #endif
            }
            if let error = errorMessage {
                Text(error).font(Theme.Typography.caption).foregroundStyle(Theme.destructiveText)
            }
        } header: {
            Text("iCloud")
        } footer: {
            Text("在设备间接续播放，同步设置")
        }
        .loginPassphraseAlert(mode: $passphraseMode) { mode, passphrase, confirmation in
            Task {
                connectionError = nil
                do {
                    switch mode {
                    case .create: try await sync.createLoginKey(passphrase: passphrase, confirmation: confirmation)
                    case .unlock: try await sync.unlockLogin(passphrase: passphrase)
                    }
                    if !sync.loginEnabled { await sync.setLoginEnabled(true) }
                } catch is CancellationError {
                } catch { connectionError = error.localizedDescription }
            }
        }
        // The picker host sits on the section because this file cannot
        // reach the Settings Form above it. On iOS the host is a
        // pass-through — the picker is presented imperatively — so a
        // settings re-render cannot dismiss it; on macOS it hosts the
        // file importer in the same place the old one sat.
        .filePickerHost(filePicker)
        // Settings Form 行透明（2026-12-06 sheet-wallpaper leg）。
        .settingsGlassRow()
    }

    /// Asks the user to pick the iCloud sync folder. The folder is not
    /// copied: the sync reads it in place. A cancelled pick is silent —
    /// the completion is never called — anything else reports its error.
    private func pickSyncDirectory() {
        filePicker.present(contentTypes: [.folder], asCopy: false, allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let directory = urls.first else { return }
                connectionError = nil
                Task { await sync.connect(to: directory) }
            case .failure(let error):
                connectionError = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var passphraseButtons: some View {
        HStack {
            switch sync.loginKeyState {
            case .unset:
                Button("设置同步密码") { passphraseMode = .create }
            case .locked:
                Button("输入同步密码") { passphraseMode = .unlock }
                // A forgotten passphrase is replaced, not recovered.
                Button("重设同步密码") { passphraseMode = .create }
            case .unlocked:
                Button("更改同步密码") { passphraseMode = .create }
            }
        }
        #if os(macOS)
        .controlSize(.small)
        #endif
    }
}
