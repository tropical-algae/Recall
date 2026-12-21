import SwiftUI

struct GeneralSettings: View {
    @ObservedObject var model: AppModel
    @StateObject private var scrollStyle = SettingsScrollStyle.Policy()
    @State private var volumeBeforeEditing: Double?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Form {
            Section("通用") {
                LoginItemSetting()
                ActivationSettings(model: model)
                    .background(SettingsScrollStyle(policy: scrollStyle).allowsHitTesting(false))
                LabeledContent("显示顺序") {
                    Picker("显示顺序", selection: $model.commandOrder) {
                        Text("最近使用").tag(CommandOrder.recent)
                        Text("手动排序").tag(CommandOrder.manual)
                    }
                    .labelsHidden().pickerStyle(.segmented)
                    .frame(width: 184)
                }
                Picker("显示数量", selection: $model.recentLimit) {
                    ForEach(1...8, id: \.self) { Text("\($0) 条").tag($0) }
                }
                .help("只限制呼出时显示的条数，输入时仍会匹配全部已启用指令。")
                percentage("战备音量", value: $model.soundVolume, range: AppModel.volumeRange, step: 0.01,
                           zeroLabel: Text("关闭"), onEditingChanged: editVolume)
                    .help("调至最左端关闭战备音效。")
            }
            Section("外观") {
                percentage("背景压暗", value: $model.dimStrength, range: AppModel.dimRange, step: 0.02)
                    .help("呼出时，面板以外的桌面会变暗。0% 表示保持原亮度。")
                percentage("面板透明度", value: $model.panelTransparency, range: AppModel.transparencyRange, step: 0.01)
                    .disabled(reduceTransparency)
                    .help("调至 100% 时隐藏三块底板，保留图标、文字和箭头。")
                if reduceTransparency {
                    Text("系统已开启「降低透明度」。指令窗将保持不透明，之前的设定会保留。")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                FooterTextField(model: model)
                LabeledContent("底栏预览") {
                    RecallFooter(text: model.footerText, transparency: reduceTransparency ? 0 : model.panelTransparency)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .background {
                            HStack(spacing: 0) {
                                Color(white: 0.76)
                                Color(white: 0.36)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        .accessibilityHidden(true)
                }
                Toggle("待机漂浮与进退场动画", isOn: $model.motionEnabled)
                    .toggleStyle(.switch)
                    .help("面板在呼出和收起时平滑过渡，待机时轻微漂浮，不跟随鼠标。")
            }
            Section("使用帮助") {
                LabeledContent("撤销上一步", value: "Delete")
                LabeledContent("取消呼出", value: "Esc")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .padding(.horizontal, -18)
        .padding(.top, -14)
    }

    private func editVolume(_ editing: Bool) {
        if editing {
            volumeBeforeEditing = model.soundVolume
        } else {
            defer { volumeBeforeEditing = nil }
            guard let initial = volumeBeforeEditing, model.soundVolume != initial, model.soundVolume > 0 else { return }
            model.sound.play(.input(1))
        }
    }

    private func percentage(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double,
                            zeroLabel: Text? = nil, onEditingChanged: @escaping (Bool) -> Void = { _ in }) -> some View {
        let steppedValue = Binding(get: { value.wrappedValue }, set: { next in
            let rounded = (next / step).rounded() * step
            if rounded != value.wrappedValue { value.wrappedValue = rounded }
        })
        let percentage = Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
        let readout = value.wrappedValue == 0 ? (zeroLabel ?? percentage) : percentage
        return LabeledContent(label) {
            HStack {
                Slider(value: steppedValue, in: range, onEditingChanged: onEditingChanged)
                    .accessibilityLabel(label)
                    .accessibilityValue(readout)
                readout
                    .monospacedDigit().frame(width: 48, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            .frame(width: 314)
        }
    }
}

private struct FooterTextField: View {
    @ObservedObject var model: AppModel
    @FocusState private var editing: Bool
    @State private var draft: String
    @State private var suspended = false

    init(model: AppModel) {
        self.model = model
        _draft = State(initialValue: model.footerText)
    }

    var body: some View {
        LabeledContent("底栏文字") {
            HStack {
                TextField("底栏文字", text: $draft, prompt: Text("留空可隐藏文字"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("底栏文字")
                    .focused($editing)
                    .onSubmit { editing = false }
                    .onChange(of: draft) {
                        // Never truncate a Pinyin composition before the user selects a candidate.
                        if (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true {
                            commit()
                        }
                    }
                Text("\(model.footerText.count) / \(AppModel.footerLimit)")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
            }
            .frame(width: 314)
        }
        // The user can bind any typing or editing key, including Command-V.
        .onChange(of: editing) {
            if editing {
                model.stop()
                suspended = true
            } else {
                resumeShortcut()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            guard editing else { return }
            editing = false
            resumeShortcut()
        }
        .onDisappear { resumeShortcut() }
    }

    private func commit() {
        guard draft != model.footerText else { return }
        model.footerText = draft
        // Reflect the model's length and single-line limits only after it normalizes the draft.
        if draft != model.footerText { draft = model.footerText }
    }

    private func resumeShortcut() {
        guard suspended else { return }
        suspended = false
        commit()
        model.start()
    }
}
