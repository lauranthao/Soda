import SwiftUI

/// Smart Playlist editor (Phase 5, 0.2.0): name + match mode + rules.
///
/// The editor works on a draft — nothing is saved until Save, and
/// cancelling leaves the saved playlist untouched. Deleting a rule
/// from the draft is undoable by cancelling; deleting the whole
/// playlist (edit mode only) needs a confirmation and deletes only
/// the rule record, never any song.
struct SmartPlaylistEditor: View {
    private let playlist: SmartPlaylist
    private let isNew: Bool
    private let onSave: (SmartPlaylist) -> Void
    private let onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var matchMode: SmartPlaylistMatchMode
    @State private var rules: [SmartPlaylistRule]
    @State private var showDeleteConfirm = false

    init(playlist: SmartPlaylist, isNew: Bool = false,
         onSave: @escaping (SmartPlaylist) -> Void, onDelete: (() -> Void)? = nil) {
        self.playlist = playlist
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
        _name = State(initialValue: playlist.name)
        _matchMode = State(initialValue: playlist.matchMode)
        // A new playlist starts with one empty rule to fill in.
        _rules = State(initialValue: playlist.rules.isEmpty ? [SmartPlaylistRule()] : playlist.rules)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !rules.isEmpty
            && rules.allSatisfy(\.isValid)
    }

    private var saveHint: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            return "请给智能歌单起个名字。"
        }
        if rules.isEmpty {
            return "至少需要一条规则。"
        }
        if !rules.allSatisfy(\.isValid) {
            return "每条规则都要填完整的值。"
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("歌单名", text: $name)
                }
                .listRowBackground(Color.clear)
                Section("匹配方式") {
                    Picker("匹配方式", selection: $matchMode) {
                        ForEach(SmartPlaylistMatchMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(matchMode == .all
                         ? "全部规则都满足的歌曲才会出现。"
                         : "任一规则满足的歌曲就会出现。")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
                Section("规则") {
                    ForEach($rules) { $rule in
                        SmartPlaylistRuleRow(rule: $rule)
                    }
                    .onDelete { rules.remove(atOffsets: $0) }
                    Button("添加规则") {
                        rules.append(SmartPlaylistRule())
                    }
                }
                .listRowBackground(Color.clear)
                if let saveHint {
                    Section {
                        Text(saveHint)
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.clear)
                }
                if onDelete != nil {
                    Section {
                        Button("删除智能歌单", role: .destructive) {
                            showDeleteConfirm = true
                        }
                        .foregroundStyle(Theme.destructiveText)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            // Form 默认是不透明底，会盖住身后的壁纸（2026-12-06
            // sheet-wallpaper leg，同播客搜索）。去底 + 行透明。
            .scrollContentBackground(.hidden)
            .navigationTitle(isNew ? "新建智能歌单" : "编辑智能歌单")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(!canSave)
                }
            }
            .confirmationDialog("删除智能歌单", isPresented: $showDeleteConfirm) {
                Button("删除", role: .destructive) {
                    onDelete?()
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只删除这条规则，不会删除任何歌曲。")
            }
        }
        // Sheets had no wallpaper at all (2026-12-06 sheet-wallpaper leg).
        .sheetWallpaperBackground()
        .sheetChrome()
    }

    private func save() {
        var saved = playlist
        saved.name = name.trimmingCharacters(in: .whitespaces)
        saved.matchMode = matchMode
        saved.rules = rules
        onSave(saved)
        dismiss()
    }
}

/// One rule row: field picker + operator picker, then the value control
/// for that field. Changing the field resets the operator to the
/// field's first one and gives the value a sane default (5 minutes for
/// duration, 30 days for dates) — a stale value from the old field
/// must never survive the switch.
private struct SmartPlaylistRuleRow: View {
    @Binding var rule: SmartPlaylistRule

    private var fieldBinding: Binding<SmartPlaylistField> {
        Binding(
            get: { rule.field },
            set: { newField in
                rule.field = newField
                rule.op = newField.operators[0]
                rule.text = nil
                rule.number = newField == .duration || newField == .playCount ? 5 : 30
            })
    }

    private var textPlaceholder: String {
        switch rule.field {
        case .title: return "输入歌名…"
        case .artist: return "输入歌手…"
        case .album: return "输入专辑…"
        case .duration, .addedDate, .lastPlayed, .playCount: return ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            HStack(spacing: Theme.Spacing.small) {
                Picker("字段", selection: fieldBinding) {
                    ForEach(SmartPlaylistField.allCases, id: \.self) { field in
                        Text(field.displayName).tag(field)
                    }
                }
                .pickerStyle(.menu)
                Picker("条件", selection: $rule.op) {
                    ForEach(rule.field.operators, id: \.self) { op in
                        Text(op.displayName).tag(op)
                    }
                }
                .pickerStyle(.menu)
            }
            valueEditor
        }
    }

    @ViewBuilder
    private var valueEditor: some View {
        if rule.field.isText {
            TextField(textPlaceholder, text: Binding(
                get: { rule.text ?? "" },
                set: { rule.text = $0 }))
        } else if rule.field == .duration {
            Stepper("\(rule.number ?? 5) 分钟", value: Binding(
                get: { rule.number ?? 5 },
                set: { rule.number = $0 }), in: 1...180)
        } else if rule.field == .playCount {
            Stepper("\(rule.op.displayName) \(rule.number ?? 5) 次", value: Binding(
                get: { rule.number ?? 5 },
                set: { rule.number = $0 }), in: 1...100)
        } else {
            Stepper("最近 \(rule.number ?? 30) 天", value: Binding(
                get: { rule.number ?? 30 },
                set: { rule.number = $0 }), in: 1...365)
        }
    }
}
