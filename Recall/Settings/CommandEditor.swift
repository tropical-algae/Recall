import SwiftUI
import UniformTypeIdentifiers

struct CommandEditor: View {
    @ObservedObject var model: AppModel
    @State private var command: Command
    @State private var error: String?
    @State private var iconChange = AppModel.IconChange.unchanged
    @State private var pendingIconURL: URL?
    @FocusState private var recording: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let onClose: (() -> Void)?

    init(model: AppModel, command: Command, onClose: (() -> Void)? = nil) {
        self.model = model
        _command = State(initialValue: command)
        self.onClose = onClose
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private var hasApplication: Bool { !command.name.isEmpty }
    private var isNew: Bool { !model.commands.contains { $0.id == command.id } }
    private var full: Bool { command.sequence.count >= CommandValidator.maxLength }

    var body: some View {
        let issue = CommandValidator.issue(for: command, in: model.commands)
        VStack(alignment: .leading, spacing: 18) {
            Text(isNew ? "新建指令" : "编辑指令")
                .font(.title2.bold())

            CommandTargetPicker(command: command, store: model.iconStore, icon: $iconChange,
                                pendingURL: $pendingIconURL, error: $error,
                                chooseApplication: chooseApplication, refocus: { recording = true })

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("方向指令").font(.headline)
                    Spacer()
                    Text("\(command.sequence.count) / \(CommandValidator.maxLength)")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                sequenceDisplay
                controls
                feedback(for: issue)
            }
            Divider()
            HStack {
                Spacer()
                Button("取消", action: close)
                    .keyboardShortcut(.cancelAction)
                Button("保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!hasApplication || issue != nil || pendingIconURL != nil)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 484)
        .onAppear { recording = true }
        .onKeyPress(phases: [.down, .repeat], action: handleKey)
    }

    private func save() {
        do {
            try model.save(command, icon: iconChange)
            close()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func handleKey(_ key: KeyPress) -> KeyPress.Result {
        guard key.modifiers.isDisjoint(with: [.control, .command, .option, .shift]) else { return .ignored }
        let action: () -> Void
        switch key.key {
        case .upArrow where model.directionKeys != .wasd: action = { append(.up) }
        case .downArrow where model.directionKeys != .wasd: action = { append(.down) }
        case .leftArrow where model.directionKeys != .wasd: action = { append(.left) }
        case .rightArrow where model.directionKeys != .wasd: action = { append(.right) }
        case .escape: action = close
        case .delete, .deleteForward, "\u{7F}": action = undo
        default:
            guard model.directionKeys != .arrowsOnly else { return .ignored }
            let direction: Direction?
            if let event = NSApp.currentEvent, event.type == .keyDown {
                direction = DirectionKeys.letters[Int(event.keyCode)]
            } else {
                direction = ["w": .up, "a": .left, "s": .down, "d": .right][key.characters.lowercased()]
            }
            guard let direction else { return .ignored }
            action = { append(direction) }
        }
        // Consume repeats so holding an arrow neither records nor moves focus again.
        if key.phase == .down { action() }
        return .handled
    }

    private var sequenceDisplay: some View {
        HStack(spacing: 8) {
            ForEach(0..<CommandValidator.maxLength, id: \.self) { index in
                let selected = command.sequence.indices.contains(index)
                let next = index == command.sequence.count
                RoundedRectangle(cornerRadius: 7)
                    .fill(selected ? Color(red: 1, green: 0.82, blue: 0.18) : .white.opacity(0.08))
                    .frame(width: 42, height: 42)
                    .overlay {
                        if selected {
                            let direction = command.sequence[index]
                            Image(systemName: "arrow.\(direction.rawValue)")
                                .font(.system(size: 20, weight: .heavy))
                                .foregroundStyle(Color(white: 0.1))
                                .transition(.scale(scale: 0.8).combined(with: .opacity))
                        } else if next {
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }
                    }
            }
        }
        .animation(reduceMotion || !model.motionEnabled ? nil : .easeOut(duration: 0.1),
                   value: command.sequence)
        .frame(maxWidth: .infinity).padding(.vertical, 18)
        .background(Color(white: 0.105), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle()).onTapGesture { recording = true }
        .focusable().focused($recording).focusEffectDisabled()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("方向指令")
        .accessibilityValue(command.sequence.map(\.glyph).joined(separator: " "))
    }

    private var controls: some View {
        HStack {
            ForEach(Direction.allCases, id: \.self) { direction in
                Button {
                    append(direction)
                } label: {
                    Image(systemName: "arrow.\(direction.rawValue)")
                        .fontWeight(.semibold).frame(width: 22, height: 18)
                }
                .accessibilityLabel(direction.glyph)
                .disabled(full)
            }
            Spacer()
            Button(action: undo) {
                Label("撤销", systemImage: "delete.backward")
            }
            .disabled(command.sequence.isEmpty)
            Button("清空") {
                editSequence { $0.removeAll() }
            }
            .disabled(command.sequence.isEmpty)
        }
    }

    private func feedback(for issue: String?) -> some View {
        Group {
            if let error {
                Text(error).foregroundStyle(.red)
            } else if !command.sequence.isEmpty, let issue {
                // A partial sequence is normal during recording. Reserve red for conflicts
                // that can't be fixed by entering another direction.
                let canContinue = !full && !model.commands.contains { other in
                    other.id != command.id && command.sequence.starts(with: other.sequence)
                }
                Text(issue).foregroundStyle(canContinue ? Color.secondary : Color.red)
            } else if full {
                Text("已达长度上限，按 Delete 可撤销最后一步。").foregroundStyle(.secondary)
            } else {
                Text("使用\(model.directionKeys.label)录入，也可点击按钮。Delete 撤销。").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .lineLimit(2)
        .truncationMode(.middle)
        .frame(minHeight: 30, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func append(_ direction: Direction) {
        guard !full else { return }
        editSequence { $0.append(direction) }
    }

    private func undo() {
        editSequence { _ = $0.popLast() }
    }

    private func editSequence(_ change: (inout [Direction]) -> Void) {
        change(&command.sequence)
        error = nil
        recording = true
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "选择应用"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        defer { recording = true }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let identifier = Bundle(url: url)?.bundleIdentifier, !identifier.isEmpty else {
            error = "无法读取此应用的标识符，请选择其他应用。"
            return
        }
        let displayName = FileManager.default.displayName(atPath: url.path)
        command.name = displayName.hasSuffix(".app") ? String(displayName.dropLast(4)) : displayName
        command.action = .openApplication(bundleIdentifier: identifier, path: url.path)
        error = nil
    }
}
