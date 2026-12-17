import SwiftUI
#if os(iOS)
import UIKit

/// The four preset app icons. A1 is the primary icon;
/// A2–A4 are registered alternate icons (CFBundleAlternateIcons in
/// Info.plist). Only presets: iOS cannot turn a photo picked at runtime
/// into an app icon — switching is limited to icons registered at build
/// time, so there is no "pick from library" option here by design.
enum AppIconOption: String, CaseIterable, Identifiable {
    case a1, a2, a3, a4

    var id: String { rawValue }

    /// Chinese display name in 设置.
    var displayName: String {
        switch self {
        case .a1: return "红粉"
        case .a2: return "蓝绿"
        case .a3: return "翠绿"
        case .a4: return "黑白"
        }
    }

    /// The name passed to `setAlternateIconName`, or nil for the primary
    /// icon (A1). Must match the CFBundleAlternateIcons keys in Info.plist
    /// exactly — one typo and the switch fails at runtime.
    var alternateIconName: String? {
        switch self {
        case .a1: return nil
        case .a2: return "AppIcon-BlueNote"
        case .a3: return "AppIcon-GreenNote"
        case .a4: return "AppIcon-MonoNote"
        }
    }

    /// Asset-catalog preview image for the picker thumbnail
    /// (AppIconPreview-A1…A4 imagesets — app icon sets themselves cannot
    /// be loaded with Image(named:)).
    var previewImageName: String { "AppIconPreview-" + rawValue.uppercased() }

    /// Maps the system's current alternate icon name to an option.
    /// nil means the primary icon (A1); an unknown name falls back to A1
    /// so the picker never shows a state with nothing selected.
    static func option(forAlternateIconName name: String?) -> AppIconOption {
        guard let name else { return .a1 }
        return allCases.first { $0.alternateIconName == name } ?? .a1
    }
}

/// The "App 图标" picker inside 设置 → 外观设置 (iOS only; macOS has no
/// alternate icons): four preset icons in a 3-column grid. Tapping one
/// calls `setAlternateIconName`; iOS shows its own confirmation alert,
/// which is system behaviour and cannot be suppressed. While a change is
/// in flight the grid is disabled so a second tap cannot race it.
struct AppIconPickerSection: View {
    @State private var selected: AppIconOption = .option(forAlternateIconName: UIApplication.shared.alternateIconName)
    @State private var isChanging = false
    @State private var showsError = false

    private let columns = [
        GridItem(.flexible(), spacing: Theme.Spacing.small),
        GridItem(.flexible(), spacing: Theme.Spacing.small),
        GridItem(.flexible(), spacing: Theme.Spacing.small),
    ]

    var body: some View {
        HStack {
            Text("App 图标")
            Spacer()
            Text(selected.displayName)
                .foregroundStyle(.secondary)
        }
        LazyVGrid(columns: columns, spacing: Theme.Spacing.control) {
            ForEach(AppIconOption.allCases) { option in
                Button { changeIcon(to: option) } label: {
                    VStack(spacing: Theme.Spacing.tight) {
                        Image(option.previewImageName)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                                    .stroke(Color.primary, lineWidth: 2)
                                    .opacity(selected == option ? 1 : 0)
                            )
                            .overlay(alignment: .topTrailing) {
                                if selected == option {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Theme.accent, Color(.systemBackground))
                                        .font(.system(size: 20))
                                        .padding(Theme.Spacing.tight)
                                }
                            }
                        Text(option.displayName)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(selected == option ? .primary : .secondary)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isChanging)
                .accessibilityLabel(option.displayName)
                .accessibilityValue(selected == option ? "当前图标" : "")
            }
        }
        .onAppear { selected = .option(forAlternateIconName: UIApplication.shared.alternateIconName) }
        .alert("换图标失败", isPresented: $showsError) {
            Button("好", role: .cancel) {}
        } message: {
            Text("没换成，请再试一次。")
        }
    }

    private func changeIcon(to option: AppIconOption) {
        guard option != selected, !isChanging else { return }
        isChanging = true
        UIApplication.shared.setAlternateIconName(option.alternateIconName) { error in
            // The completion handler is not guaranteed to run on the main
            // thread; hop back before touching @State.
            DispatchQueue.main.async {
                isChanging = false
                if error == nil {
                    selected = option
                } else {
                    showsError = true
                }
            }
        }
    }
}
#endif
