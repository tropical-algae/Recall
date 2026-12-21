import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Page
    @State private var draft: Command?
    @State private var pendingRemoval: Command?
    @State private var saveError: String?
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    init(model: AppModel, page: Page = .commands) {
        self.model = model
        _page = State(initialValue: page)
    }

    enum Page: String, CaseIterable {
        case commands = "指令管理"
        case general = "通用设置"

        var symbol: String {
            self == .commands ? "arrowkeys" : "gearshape"
        }
    }

    var body: some View {
        ZStack {
            settings
                .disabled(draft != nil)
                .allowsHitTesting(draft == nil)
                .accessibilityHidden(draft != nil)
            if let draft {
                Color.black.opacity(0.32)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: closeEditor)
                    .accessibilityHidden(true)
                    .transition(.opacity)
                CommandEditor(model: model, command: draft, onClose: closeEditor)
                    .background {
                        // Absorb taps on the card's empty areas as well as on its controls.
                        RoundedRectangle(cornerRadius: 15)
                            .fill(Color(nsColor: .windowBackgroundColor))
                            .contentShape(Rectangle())
                            .onTapGesture {}
                    }
                    .shadow(color: .black.opacity(0.22), radius: 20, y: 8)
                    .id(draft.id)
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            }
        }
        .frame(minWidth: 720, minHeight: 470)
        .onDisappear(perform: closeEditor)
        .alert("删除指令？", isPresented: presenting($pendingRemoval), presenting: pendingRemoval) { command in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { model.remove(command) }
        } message: { command in
            Text("将删除「\(command.name)」的指令。目标本身会保留。")
        }
        .alert("无法更新指令", isPresented: presenting($saveError)) {
            Button("好") {}
        } message: { Text(saveError ?? "") }
    }

    private func presenting<Value>(_ item: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    private func showEditor(_ command: Command) {
        guard draft == nil else { return }
        model.beginCommandEditing()
        withAnimation(reduceMotion || !model.motionEnabled ? nil : .easeOut(duration: 0.12)) {
            draft = command
        }
    }

    private func closeEditor() {
        guard draft != nil else { return }
        withAnimation(reduceMotion || !model.motionEnabled ? nil : .easeOut(duration: 0.08)) {
            draft = nil
        }
        model.endCommandEditing()
    }

    private var settings: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(page.rawValue).font(.system(size: 19, weight: .semibold))
                    Spacer()
                    if page == .commands {
                        addButton
                    }
                }
                .frame(height: 32)
                if page == .commands {
                    if model.unreadableCommands {
                        Text("无法读取已保存的指令。已停止写入，请从备份恢复配置。").foregroundStyle(.red)
                    }
                    CommandList(model: model, edit: showEditor,
                                remove: { pendingRemoval = $0 }, reportError: { saveError = $0 })
                } else {
                    GeneralSettings(model: model)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(nsImage: recallMark(size: 28, color: NSColor(
                    calibratedRed: 1, green: 0.82, blue: 0.18, alpha: 1
                )))
                .frame(width: 36, height: 36)
                .background(Color(white: 0.1), in: RoundedRectangle(cornerRadius: 9))
                Text("Recall").font(.system(size: 20, weight: .bold))
            }
            .padding(.leading, 8)
            .padding(.bottom, 22)

            ForEach(Page.allCases, id: \.self) { item in
                Button {
                    page = item
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.symbol).frame(width: 18)
                        Text(item.rawValue)
                        Spacer()
                        if item == .general, model.hotKeyError != nil {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                    .fontWeight(page == item ? .semibold : .regular)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(.primary.opacity(page == item ? 0.09 : 0),
                                in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }

            Spacer()
            if model.hotKeyError != nil {
                Button("修复呼出快捷键") { page = .general }
                    .frame(maxWidth: .infinity)
            }
            Text(Self.version.map { "版本 \($0)" } ?? "本地构建")
                .font(.callout).monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.leading, 10).padding(.top, 8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 22)
        .frame(width: 166)
        .background(.regularMaterial)
    }

    private var addButton: some View {
        Button {
            showEditor(Command(name: "", sequence: [], action: .openApplication(bundleIdentifier: "", path: "")))
        } label: {
            Label("新建指令", systemImage: "plus")
        }
        .disabled(model.unreadableCommands)
        .keyboardShortcut("n")
        .buttonStyle(.bordered)
    }
}
