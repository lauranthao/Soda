#if os(iOS)
import SwiftUI

enum SoundEffectsSection: String, CaseIterable, Identifiable {
    case effects
    case soundFX
    case equalizer

    var id: String { rawValue }
}

private struct SoundEffectsPresentationModifier: ViewModifier {
    @Binding var isPresented: Bool
    @ObservedObject var settings: SettingsManager

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            NavigationStack {
                SoundEffectsPage(initialSection: .equalizer)
                    .environmentObject(settings)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { isPresented = false }
                                .tint(Color.primary)
                        }
                    }
            }
            // Sheets had no wallpaper at all (2026-12-06
            // sheet-wallpaper leg).
            .sheetWallpaperBackground()
            // Detents + grabber, the shared sheet chrome.
            .sheetChrome()
        }
    }
}

extension View {
    func soundEffectsPresentation(
        isPresented: Binding<Bool>,
        settings: SettingsManager
    ) -> some View {
        modifier(SoundEffectsPresentationModifier(
            isPresented: isPresented,
            settings: settings
        ))
    }
}

struct SoundEffectsPage: View {
    var initialSection: SoundEffectsSection = .effects

    var body: some View {
        SoundEffectsContent(
            initialSection: initialSection
        )
            .accessibilityIdentifier("soundEffectsPage")
    }
}

private struct SoundEffectsContent: View {
    @EnvironmentObject private var settings: SettingsManager
    @ObservedObject private var spectrum = AudioSpectrum.shared
    @ObservedObject private var tuning = PerTrackTuningStore.shared
    @State private var selectedSection: SoundEffectsSection

    private let standardPresets = SoundEffectPreset.allCases.filter { $0 != .custom }

    init(initialSection: SoundEffectsSection) {
        _selectedSection = State(initialValue: initialSection)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $selectedSection) {
                Text("预设").tag(SoundEffectsSection.effects)
                Text("音效").tag(SoundEffectsSection.soundFX)
                Text("均衡器").tag(SoundEffectsSection.equalizer)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, Theme.Spacing.section)
            .padding(.top, Theme.Spacing.small)
            .padding(.bottom, Theme.Spacing.small)
            .accessibilityIdentifier("soundEffectsSectionPicker")

            switch selectedSection {
            case .effects:
                effectsContent
            case .soundFX:
                soundFXContent
            case .equalizer:
                equalizerContent
            }
        }
        .navigationTitle("音效")
        .navigationBarTitleDisplayMode(.inline)
        .animation(AppAnimation.quick, value: settings.soundEffectPreset)
        // No accent-colored text on these pages: the app-wide accent tint
        // would turn every plain button red. Controls that should carry the
        // accent (the selection checkmark, the switch, the band handles) set
        // it themselves.
        .tint(Color.primary)
    }

    private var effectsContent: some View {
        List {
            if spectrum.tapState == .preparing || spectrum.tapState == .untappable {
                Section {
                    availabilityNotice
                }
                .settingsGlassRow()
            }

            Section {
                Toggle(isOn: $settings.aiTuningEnabled) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                        Text("AI 调音")
                            .font(Theme.Typography.trackTitle)
                            .foregroundStyle(Color.primary)
                        Text(aiTuningDetail)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .tint(Theme.accentText)
                .accessibilityIdentifier("soundEffectAITuning")

                Toggle(isOn: $settings.replayGainEnabled) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                        Text("响度均衡")
                            .font(Theme.Typography.trackTitle)
                            .foregroundStyle(Color.primary)
                        Text(replayGainDetail)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .tint(Theme.accentText)
                .accessibilityIdentifier("soundEffectReplayGain")
            } header: {
                Text("按歌自动")
            } footer: {
                Text("按每首歌自己的频谱与响度分析自动调整。没有分析数据的歌曲保持你选的预设，分析在后台完成，不影响播放。")
            }
            .settingsGlassRow()

            Section {
                ForEach(standardPresets) { preset in
                    presetRow(preset)
                }
            } header: {
                Text("预设")
            }
            .settingsGlassRow()
        }
        .listStyle(.insetGrouped)
        // List 默认是不透明底，会盖住身后的壁纸（2026-12-06
        // sheet-wallpaper leg，同播客搜索）。去底 + 行透明。
        .scrollContentBackground(.hidden)
    }

    private var aiTuningDetail: String {
        guard settings.aiTuningEnabled else {
            return String(localized: "按每首歌的频谱自动选音效预设")
        }
        if let picked = tuning.aiPreset {
            return String(localized: "当前歌曲：\(picked.displayName)")
        }
        return String(localized: "当前歌曲暂无分析，保持所选预设")
    }

    private var replayGainDetail: String {
        guard settings.replayGainEnabled else {
            return String(localized: "把每首歌拉到同一响度，大小声一致")
        }
        let gain = tuning.replayGainDB
        if abs(gain) < 0.05 {
            return String(localized: "当前歌曲暂无响度数据，不调整")
        }
        return String(localized: "当前歌曲调整 \(String(format: "%+.1f", gain)) dB")
    }

    private var soundFXContent: some View {
        List {
            if spectrum.tapState == .preparing || spectrum.tapState == .untappable {
                Section {
                    availabilityNotice
                }
                .settingsGlassRow()
            }

            Section {
                ForEach(SpatialEffect.allCases) { effect in
                    optionRow(
                        title: effect.displayName,
                        description: effect.effectDescription,
                        systemImage: effect.systemImage,
                        isSelected: settings.spatialEffect == effect,
                        identifier: "soundFXSpatial.\(effect.rawValue)"
                    ) {
                        settings.selectSpatialEffect(effect)
                    }
                }
            } header: {
                Text("空间")
            } footer: {
                Text("耳机串音为耳机设计，在音箱上请勿开启。")
            }
            .settingsGlassRow()

            Section {
                ForEach(ReverbScene.allCases) { scene in
                    optionRow(
                        title: scene.displayName,
                        description: scene.effectDescription,
                        systemImage: scene.systemImage,
                        isSelected: settings.reverbScene == scene,
                        identifier: "soundFXReverb.\(scene.rawValue)"
                    ) {
                        settings.selectReverbScene(scene)
                    }
                }
            } header: {
                Text("混响")
            }
            .settingsGlassRow()

            Section {
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    HStack(spacing: Theme.Spacing.control) {
                        Image(systemName: "music.mic")
                            .font(.body)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.secondary)
                            .frame(width: 28)

                        VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                            Text("K歌伴唱 · 人声")
                                .font(Theme.Typography.trackTitle)
                                .foregroundStyle(Color.primary)
                            Text(vocalLevelDetail)
                                .font(Theme.Typography.caption)
                                .foregroundStyle(Color.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Text("\(Int((settings.vocalLevel * 100).rounded()))%")
                            .font(Theme.Typography.caption.monospacedDigit())
                            .foregroundStyle(Color.secondary)
                    }

                    HStack(spacing: Theme.Spacing.small) {
                        Text("伴唱")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Color.secondary)
                        Slider(
                            value: Binding(
                                get: { Double(settings.vocalLevel) },
                                set: { settings.setVocalLevel(Float($0)) }
                            ),
                            in: 0...1
                        ) { editing in
                            if !editing { settings.flushDeferredSettingsWrites() }
                        }
                        .tint(Theme.accentText)
                        .accessibilityIdentifier("soundFXVocalLevel")
                        Text("原唱")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Color.secondary)
                    }

                    HStack(spacing: Theme.Spacing.small) {
                        Button("伴唱") { settings.setVocalLevel(0.15) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("半伴唱") { settings.setVocalLevel(0.5) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("原唱") { settings.setVocalLevel(1) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Spacer()
                    }
                    .tint(Color.primary)
                }
                .padding(.vertical, Theme.Spacing.micro)

                ForEach(DynamicsMode.allCases) { mode in
                    optionRow(
                        title: mode.displayName,
                        description: mode.effectDescription,
                        systemImage: mode.systemImage,
                        isSelected: settings.dynamicsMode == mode,
                        identifier: "soundFXDynamics.\(mode.rawValue)"
                    ) {
                        settings.selectDynamicsMode(mode)
                    }
                }
            } header: {
                Text("人声与动态")
            } footer: {
                Text("人声调节需要立体声，单声道歌曲无法去人声。拉到最左只留伴奏，拉到最右是原唱。")
            }
            .settingsGlassRow()
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    /// A plain settings row: tapping it selects the option, and the
    /// selected one carries an accent background plus a checkmark.
    private func optionRow(
        title: String,
        description: String,
        systemImage: String,
        isSelected: Bool,
        identifier: String,
        onSelect: @escaping () -> Void
    ) -> some View {
        Button(action: onSelect) {
            HStack(spacing: Theme.Spacing.control) {
                Image(systemName: systemImage)
                    .font(.body)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.secondary)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                    Text(title)
                        .font(Theme.Typography.trackTitle)
                        .foregroundStyle(Color.primary)
                    Text(description)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                    .opacity(isSelected ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .listRowBackground(
            isSelected
                ? RoundedRectangle(cornerRadius: 12).fill(Theme.accent.opacity(0.12))
                : RoundedRectangle(cornerRadius: 12).fill(Color.clear)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(description)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(identifier)
    }

    private var vocalLevelDetail: String {
        if settings.vocalLevel >= 0.999 {
            return String(localized: "原唱人声，不削减")
        }
        if settings.vocalLevel <= 0.15 {
            return String(localized: "只留伴奏，自己唱")
        }
        return String(localized: "原唱垫在下面，跟着唱")
    }

    private var equalizerContent: some View {
        GeometryReader { geometry in
            ScrollView {
                SoundEffectsEqualizerEditor(
                    isEnabled: settings.isCustomEqualizerEnabled,
                    availableHeight: max(geometry.size.height - 24, 520)
                )
                .padding(.horizontal, Theme.Spacing.section)
                .padding(.top, Theme.Spacing.group)
            }
        }
    }

    @ViewBuilder
    private var availabilityNotice: some View {
        switch spectrum.tapState {
        case .idle, .tapped:
            EmptyView()
        case .preparing:
            HStack(spacing: Theme.Spacing.small) {
                ProgressView().controlSize(.small)
                Text("正在准备当前音源的音效处理…")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        case .untappable:
            HStack(alignment: .top, spacing: Theme.Spacing.small) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.destructiveText)
                Text("当前音源暂不支持音效，将保持原声播放；所选方案会在下一首可处理歌曲自动生效。")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A plain settings row: tapping it selects the preset, and the selected
    /// one carries the checkmark.
    private func presetRow(_ preset: SoundEffectPreset) -> some View {
        let isSelected = settings.soundEffectPreset == preset
        return Button {
            settings.selectSoundEffect(preset)
        } label: {
            HStack(spacing: Theme.Spacing.control) {
                Image(systemName: preset.systemImage)
                    .font(.body)
                    .symbolRenderingMode(.hierarchical)
                    // Concrete colors: in a list the button's tint would
                    // otherwise recolor the hierarchical styles.
                    .foregroundStyle(Color.secondary)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                    Text(preset.displayName)
                        .font(Theme.Typography.trackTitle)
                        .foregroundStyle(Color.primary)
                    Text(preset.effectDescription)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                    .opacity(isSelected ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .listRowBackground(
            isSelected
                ? RoundedRectangle(cornerRadius: 12).fill(Theme.accent.opacity(0.12))
                : RoundedRectangle(cornerRadius: 12).fill(Color.clear)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(preset.displayName)
        .accessibilityValue(preset.effectDescription)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("soundEffectPreset.\(preset.rawValue)")
    }
}

private struct SoundEffectsEqualizerEditor: View {
    @EnvironmentObject private var settings: SettingsManager

    let isEnabled: Bool
    let availableHeight: CGFloat

    var body: some View {
        // Reserve only the space actually consumed by the header, labels and
        // stack spacing. The response graph then expands into every remaining
        // point instead of leaving an empty lower half on taller devices.
        let flexibleHeight = max(availableHeight - 140, 380)
        let sliderHeight = min(max(flexibleHeight * 0.58, 220), 360)

        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            HStack(alignment: .top, spacing: Theme.Spacing.control) {
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text("均衡器")
                        .font(Theme.Typography.cardTitle)
                    Text("拖动频段即可实时试听，设置会自动保存")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: Theme.Spacing.component) {
                    Button("重置") { settings.resetCustomEqualizer() }
                        .font(.subheadline.weight(.semibold))
                        .disabled(!isEnabled)

                    Toggle("均衡器", isOn: Binding(
                        get: { settings.isCustomEqualizerEnabled },
                        set: { settings.setCustomEqualizerEnabled($0) }
                    ))
                    .labelsHidden()
                    .tint(Theme.accentText)
                    .accessibilityValue(isEnabled ? "已开启" : "已关闭")
                    .accessibilityIdentifier("equalizerEnabledSwitch")
                }
                .padding(.top, 2)
            }

            HStack(alignment: .top, spacing: Theme.Spacing.small) {
                VStack {
                    Text("+12")
                    Spacer()
                    Text("0")
                    Spacer()
                    Text("−12")
                }
                .font(Theme.Typography.badge.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 28, height: sliderHeight)
                .padding(.top, 30)

                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: Theme.Spacing.small) {
                        ForEach(0..<EqualizerConfiguration.bandCount, id: \.self) { index in
                            EqualizerBandControl(
                                index: index,
                                value: settings.customEqualizerGains[index],
                                sliderHeight: sliderHeight,
                                onChange: { settings.updateCustomEqualizerGain(at: index, to: $0) }
                            )
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
                .equalizerHorizontalBounce()
            }
            // Keep the controls draggable while bypassed: the first value
            // change promotes the saved curve to the active custom preset.
            .opacity(isEnabled ? 1 : 0.72)
            .accessibilityIdentifier("customEqualizer")

            EqualizerResponseCurve(
                gains: settings.customEqualizerGains,
                isEnabled: isEnabled)
                .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
                .accessibilityIdentifier("equalizerResponseCurve")
        }
        .frame(maxWidth: .infinity)
        .frame(height: availableHeight, alignment: .top)
    }
}

private extension View {
    @ViewBuilder
    func equalizerHorizontalBounce() -> some View {
        if #available(iOS 16.4, *) {
            scrollBounceBehavior(.always, axes: .horizontal)
        } else {
            self
        }
    }
}

private struct EqualizerResponseCurve: View {
    let gains: [Float]
    let isEnabled: Bool

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }

            var response = Path()
            let pointCount = 160
            for point in 0..<pointCount {
                let fraction = Double(point) / Double(pointCount - 1)
                let frequency = 20 * pow(1_000, fraction)
                let value = EqualizerMath.responseDB(
                    gains: gains, frequency: frequency, sampleRate: 48_000)
                let clamped = min(max(value, -12), 12)
                let x = size.width * CGFloat(fraction)
                let y = size.height * CGFloat((12 - clamped) / 24)
                if point == 0 {
                    response.move(to: CGPoint(x: x, y: y))
                } else {
                    response.addLine(to: CGPoint(x: x, y: y))
                }
            }
            context.stroke(
                response,
                with: .color(isEnabled ? Theme.accentText : .secondary),
                style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .padding(.horizontal, Theme.Spacing.small)
        .padding(.top, Theme.Spacing.small)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("实时频响曲线")
        .accessibilityValue(isEnabled ? "已开启" : "已关闭")
    }
}

private struct EqualizerBandControl: View {
    private enum DragAxis {
        case horizontal
        case vertical
    }

    let index: Int
    let value: Float
    var sliderHeight: CGFloat = 142
    let onChange: (Float) -> Void

    @State private var dragAxis: DragAxis?

    var body: some View {
        VStack(spacing: Theme.Spacing.small) {
            Text(formattedGain)
                .font(Theme.Typography.badge.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42)

            GeometryReader { geometry in
                let height = geometry.size.height
                let y = position(for: value, height: height)
                ZStack {
                    Capsule()
                        .fill(.primary.opacity(0.25))
                        .frame(width: 5)
                    Rectangle()
                        .fill(.primary.opacity(0.25))
                        .frame(width: 18, height: 1)
                    Capsule()
                        .fill(Theme.accentText)
                        .frame(width: 16, height: 7)
                        .shadow(color: Theme.accent.opacity(0.35), radius: 5)
                        .frame(width: 34, height: 44)
                        .contentShape(Rectangle())
                        .position(x: geometry.size.width / 2, y: y)
                        .simultaneousGesture(
                            DragGesture(
                                minimumDistance: 8,
                                coordinateSpace: .named("equalizerTrack.\(index)")
                            )
                            .onChanged { gesture in
                                if dragAxis == nil {
                                    let horizontalDistance = abs(gesture.translation.width)
                                    let verticalDistance = abs(gesture.translation.height)
                                    dragAxis = verticalDistance >= horizontalDistance
                                        ? .vertical
                                        : .horizontal
                                }

                                if dragAxis == .vertical {
                                    update(locationY: gesture.location.y, height: height)
                                }
                            }
                            .onEnded { gesture in
                                if dragAxis == .vertical {
                                    update(locationY: gesture.location.y, height: height)
                                }
                                dragAxis = nil
                                SettingsManager.shared.flushDeferredSettingsWrites()
                            }
                        )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .coordinateSpace(name: "equalizerTrack.\(index)")
            }
            .frame(width: 34, height: sliderHeight)

            Text(EqualizerConfiguration.frequencyLabel(at: index))
                .font(Theme.Typography.badge)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(EqualizerConfiguration.frequencyLabel(at: index)) Hz")
        .accessibilityValue(formattedGain)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onChange(min(value + 1, EqualizerConfiguration.gainRange.upperBound))
            case .decrement: onChange(max(value - 1, EqualizerConfiguration.gainRange.lowerBound))
            @unknown default: break
            }
        }
        .accessibilityIdentifier("equalizerBand.\(index)")
    }

    private var formattedGain: String {
        let rounded = Int(value.rounded())
        if rounded > 0 { return "+\(rounded) dB" }
        return "\(rounded) dB"
    }

    private func position(for value: Float, height: CGFloat) -> CGFloat {
        let range = EqualizerConfiguration.gainRange
        let fraction = CGFloat((range.upperBound - value) / (range.upperBound - range.lowerBound))
        return min(max(fraction * height, 4), height - 4)
    }

    private func update(locationY: CGFloat, height: CGFloat) {
        guard height > 0 else { return }
        let fraction = Float(min(max(locationY / height, 0), 1))
        let range = EqualizerConfiguration.gainRange
        let raw = range.upperBound - fraction * (range.upperBound - range.lowerBound)
        onChange(raw.rounded())
    }
}
#endif
