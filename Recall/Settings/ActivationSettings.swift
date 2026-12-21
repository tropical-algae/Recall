import SwiftUI

private struct DirectionKeyToggles: View {
    @Binding var keys: DirectionKeys

    var body: some View {
        LabeledContent("方向输入") {
            Toggle("方向键", isOn: Binding(get: { keys != .wasd }, set: { keys = $0 ? .both : .wasd }))
                .disabled(keys == .arrowsOnly)
            Toggle("WASD", isOn: Binding(get: { keys != .arrowsOnly }, set: { keys = $0 ? .both : .arrowsOnly }))
                .disabled(keys == .wasd)
        }
        .toggleStyle(.switch)
        .help("至少开启一组。WASD 按物理键位对应 ↑ ← ↓ →，可与方向键混用。")
    }
}

struct ActivationSettings: View {
    @ObservedObject var model: AppModel
    @State private var shortcuts = HotKey.systemShortcuts()
    @State private var pending: Change?
    @State private var issue: String?

    private struct Change {
        let chord: HotKey
        let keys: DirectionKeys
    }

    private func risks(_ chord: HotKey) -> [HoldRisk] {
        chord.members.map { HoldRisk(key: $0, chord: chord, reserved: shortcuts) }
    }

    var body: some View {
        Group {
            LabeledContent("全局快捷键") {
                HotKeyRecorder(value: model.hotKey) { propose($0, keys: model.directionKeys, hold: model.holdEnabled) }
            }
            DirectionKeyToggles(keys: Binding(get: { model.directionKeys }, set: {
                propose(model.hotKey, keys: $0, hold: model.holdEnabled)
            }))
            Picker("呼出方式", selection: Binding(get: { model.holdEnabled }, set: {
                propose(model.hotKey, keys: model.directionKeys, hold: $0)
            })) {
                Text("点按").tag(false)
                Text("按住").tag(true)
            }
            .pickerStyle(.segmented)
            if model.holdEnabled { holdMenu }
        }
        .disabled(pending != nil)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            shortcuts = HotKey.systemShortcuts()
        }
        if let pending { replacement(pending) }
        if let error = issue ?? model.hotKeyError {
            Text(error).font(.callout).foregroundStyle(.red)
        }
    }

    @ViewBuilder private var holdMenu: some View {
        let options = risks(model.hotKey)
        let selected = options.first { $0.key == model.holdKey }
        LabeledContent("保持键") {
            Menu(selected?.key.label ?? "请选择") {
                ForEach(options, id: \.key) { option in
                    let label = option.key.label + (option.warning.map { " · " + $0 } ?? "")
                    Button(label) {
                        propose(model.hotKey, keys: model.directionKeys, hold: true, selected: option.key)
                    }
                    .disabled(!option.usable(model.directionKeys))
                }
            }
            .onHover { if $0 { shortcuts = HotKey.systemShortcuts() } }
        }
        if let selected {
            let notes = [selected.warning, selected.arrows, selected.letters, selected.transient(model.directionKeys),
                         selected.incomplete ? "未能完整检查系统快捷键，请试按" : nil].compactMap { $0 }
            if !notes.isEmpty {
                Text(notes.joined(separator: "。")).font(.callout).foregroundStyle(.orange)
            }
        }
        if selected?.usable(model.directionKeys) != true {
            Text("保持键不可用，暂用点按。请更换保持键或开启兼容的方向输入。").foregroundStyle(.orange)
        } else {
            Text("按住保持键，松开后仍可短暂补完指令。Esc 立即关闭。").foregroundStyle(.secondary)
        }
    }

    private func replacement(_ change: Change) -> some View {
        let options = risks(change.chord).filter { $0.usable(change.keys) }
        return VStack(alignment: .leading, spacing: 8) {
            Text(options.isEmpty ? "没有可用的保持键，请更换组合或开启另一组输入。" : "请选择与新设置兼容的保持键。")
            HStack {
                Button("取消") { pending = nil }
                Button("改用点按") { apply(change, key: nil) }
                if !options.isEmpty {
                    Menu("选择保持键") {
                        ForEach(options, id: \.key) { option in
                            Button(option.key.label) { apply(change, key: option.key) }
                        }
                    }
                }
            }
            ForEach(options, id: \.key) { option in
                if let warning = option.warning {
                    Text(option.key.label + " · " + warning).font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    private func propose(_ chord: HotKey, keys: DirectionKeys, hold: Bool, selected: HoldKey? = nil) {
        shortcuts = HotKey.systemShortcuts()
        issue = nil
        let change = Change(chord: chord, keys: keys)
        guard hold else { apply(change, key: nil); return }
        let options = risks(chord)
        if let original = selected ?? model.holdKey,
           options.contains(where: { $0.key == original && $0.usable(keys) }) {
            apply(change, key: original)
        } else if !model.holdEnabled, let preferred = options.first(where: { $0.compatible(keys) }) {
            apply(change, key: preferred.key)
        } else {
            pending = change
        }
    }

    private func apply(_ change: Change, key: HoldKey?) {
        pending = nil
        do {
            if change.chord != model.hotKey { try model.changeHotKey(change.chord) }
            model.directionKeys = change.keys
            if let key { model.holdKey = key }
            model.holdEnabled = key != nil
        } catch {
            issue = error.localizedDescription
        }
    }
}
