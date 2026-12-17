#if os(macOS)
import SwiftUI

struct AutoMixSettingsSection: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        Section("AutoMix") {
            Toggle("AutoMix", isOn: $settings.automixEnabled)
            if settings.automixEnabled {
                Toggle("自动过渡", isOn: $settings.automixTransitionsEnabled)
                Toggle(isOn: $settings.automixOrderEnabled) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        Text("智能顺序")
                        Text("按歌曲契合度排序，会增加网络用量。")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel("智能顺序")
                .accessibilityHint("按歌曲契合度排序，会增加网络用量。")
                Toggle("响度均衡", isOn: $settings.loudnessCompensationEnabled)
                #if arch(arm64)
                StemTransitionSettings()
                #endif
            }
        }
        .settingsGlassRow()
    }
}

/// Only these controls need model state; download progress never reaches the form root.
private struct StemTransitionSettings: View {
    @EnvironmentObject private var settings: SettingsManager
    @ObservedObject private var downloader = StemModelDownloader.shared

    var body: some View {
        Toggle(isOn: Binding(
            get: { settings.automixStemsEnabled && downloader.vocalsInstalled },
            set: { settings.automixStemsEnabled = $0 }
        )) {
            Text("增强过渡")
        }
        .disabled(!downloader.vocalsInstalled)
        .accessibilityLabel("增强过渡")
        StemModelsSettingsSection()
            // On a single view, so the models are hashed once per appearance.
            .task {
                downloader.refresh()
                await downloader.verifyInstalled()
            }
    }
}
#elseif os(iOS)
import SwiftUI

/// The iOS AutoMix settings: the master switch plus the blend dials.
/// The switch lives in `SettingsManager` (off by default); the dials
/// live in `AutoMixPreferences`.
struct AutoMixSettingsSectionIOS: View {
    @EnvironmentObject private var settings: SettingsManager
    @ObservedObject private var autoMix = AutoMixPreferences.shared

    var body: some View {
        Section {
            Toggle("AutoMix", isOn: $settings.automixEnabled)
            if settings.automixEnabled {
                Picker("模式", selection: $autoMix.mode) {
                    Text("智能").tag(AutoMixMode.smart)
                    Text("固定").tag(AutoMixMode.fixed)
                }
                if autoMix.mode == .smart {
                    Stepper("过渡小节：\(autoMix.transitionBars)", value: $autoMix.transitionBars, in: 4...16, step: 4)
                } else {
                    Stepper("固定时长：\(Int(autoMix.fixedDuration)) 秒", value: $autoMix.fixedDuration, in: 3...20, step: 1)
                }
                Picker("淡入淡出", selection: $autoMix.fadeCurve) {
                    Text("等功率").tag(AutoMixFadeCurve.equalPower)
                    Text("平滑").tag(AutoMixFadeCurve.smooth)
                    Text("线性").tag(AutoMixFadeCurve.linear)
                }
                Toggle("速度匹配", isOn: $autoMix.tempoMatchingEnabled)
                if autoMix.tempoMatchingEnabled {
                    Stepper("最大变速：\(Int(autoMix.maximumTempoAdjustmentPercent))%", value: $autoMix.maximumTempoAdjustmentPercent, in: 1...8, step: 1)
                }
                Toggle("跳过安静开头", isOn: $autoMix.skipQuietOpening)
                Picker("接不上时", selection: $autoMix.fallbackBehavior) {
                    Text("固定淡出").tag(AutoMixFallbackBehavior.crossfade)
                    Text("短淡出").tag(AutoMixFallbackBehavior.shortCrossfade)
                    Text("正常结束").tag(AutoMixFallbackBehavior.normal)
                }
            }
        } header: {
            Text("AutoMix")
        } footer: {
            // 说明文字 footer 化（round 2 leg 4）：原来是分组内
            // 一行 caption，现在跟其他设置页一样走 footer。
            if settings.automixEnabled {
                Text("智能接歌需要两首歌都有节拍分析；没有分析时按“接不上时”处理。")
            }
        }
        .settingsGlassRow()
    }
}
#endif
