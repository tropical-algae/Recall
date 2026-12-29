import SwiftUI

struct CommandList: View {
    @ObservedObject var model: AppModel
    @StateObject private var scrollStyle = SettingsScrollStyle.Policy()
    let edit: (Command) -> Void
    let remove: (Command) -> Void
    let reportError: (String) -> Void

    private enum Layout {
        static let gap: CGFloat = 12
        static let handle: CGFloat = 14
        static let directions: CGFloat = 184
        static let toggle: CGFloat = 42
        static let menu: CGFloat = 24
        static let inset: CGFloat = 10
        static let rowHeight: CGFloat = 58
    }

    var body: some View {
        if model.commands.isEmpty {
            ContentUnavailableView("还没有指令", systemImage: "arrowkeys",
                                   description: Text("点击「新建指令」，为应用、链接或快捷指令录制方向序列。"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                header
                List {
                    ForEach(model.commands) { command in
                        row(command)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .background {
                                // A single anchor inside the native list reaches its scroll view.
                                if command.id == model.commands.first?.id {
                                    SettingsScrollStyle(policy: scrollStyle).allowsHitTesting(false)
                                }
                            }
                    }
                    .onMove(perform: move)
                }
                .listStyle(.plain)
                .contentMargins(.all, 0, for: .scrollContent)
                .scrollContentBackground(.hidden)

                Text("已启用 \(model.commands.lazy.filter(\.isEnabled).count) / \(model.commands.count)")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    .padding(.top, 12)
            }
        }
    }

    private var header: some View {
        HStack(spacing: Layout.gap) {
            Text("目标")
                .padding(.leading, Layout.handle + Layout.gap)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("方向指令").frame(width: Layout.directions, alignment: .leading)
            Text("启用").frame(width: Layout.toggle)
            Color.clear.frame(width: Layout.menu, height: 1)
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(.secondary)
        // The macOS plain list keeps a 9 pt inset on both sides of the row.
        .padding(.horizontal, Layout.inset + 9)
        .frame(height: 30)
        .overlay(alignment: .bottom) { Divider().opacity(0.65) }
    }

    private func row(_ command: Command) -> some View {
        HStack(spacing: Layout.gap) {
            DragHandle()
                .fill(.secondary.opacity(0.7))
                .frame(width: 8, height: 13)
                .frame(width: Layout.handle)
                .accessibilityHidden(true)
                .help("拖动调整手动排序")

            HStack(spacing: Layout.gap) {
                Image(nsImage: applicationIcon(for: command, store: model.iconStore))
                    .resizable().interpolation(.high).frame(width: 34, height: 34)
                Text(command.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(command.name + " · " + command.action.targetLabel)
                HStack(spacing: 2) {
                    ForEach(command.sequence.indices, id: \.self) { index in
                        Image(systemName: "arrow.\(command.sequence[index].rawValue)")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 21)
                    }
                }
                .frame(width: Layout.directions, alignment: .leading)
            }
            .opacity(command.isEnabled ? 1 : 0.5)
            .frame(height: Layout.rowHeight)
            .contentShape(Rectangle())
            .onTapGesture { edit(command) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("编辑 \(command.name) \(command.sequence.map(\.glyph).joined(separator: " "))")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { edit(command) }

            Toggle("启用 \(command.name)", isOn: enabledBinding(for: command))
                .toggleStyle(.switch).controlSize(.small).labelsHidden()
                .frame(width: Layout.toggle)

            Menu {
                Button("编辑指令…") { edit(command) }
                Button("上移") { shift(command, down: false) }
                    .disabled(command.id == model.commands.first?.id)
                Button("下移") { shift(command, down: true) }
                    .disabled(command.id == model.commands.last?.id)
                Divider()
                Button("删除指令…", role: .destructive) { remove(command) }
            } label: {
                Image(systemName: "ellipsis").frame(width: Layout.menu, height: 24)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .frame(width: Layout.menu)
            .accessibilityLabel("\(command.name) 的更多操作")
        }
        .padding(.horizontal, Layout.inset)
        .modifier(RowHover())
        .overlay(alignment: .bottom) {
            if command.id != model.commands.last?.id {
                Divider().opacity(0.4)
                    .padding(.leading, Layout.inset + Layout.handle + Layout.gap)
                    .padding(.trailing, Layout.inset)
            }
        }
    }

    private func enabledBinding(for command: Command) -> Binding<Bool> {
        Binding(get: { command.isEnabled }, set: { enabled in
            updateList {
                var updated = command
                updated.isEnabled = enabled
                try model.save(updated)
            }
        })
    }

    private func shift(_ command: Command, down: Bool) {
        guard let index = model.commands.firstIndex(where: { $0.id == command.id }) else { return }
        move([index], to: down ? index + 2 : index - 1)
    }

    private func move(_ source: IndexSet, to destination: Int) {
        updateList { try model.moveCommands(from: source, to: destination) }
    }

    private func updateList(_ change: () throws -> Void) {
        guard !model.isEditingCommand else { return }
        do { try change() }
        catch { reportError(error.localizedDescription) }
    }
}

private struct DragHandle: Shape {
    func path(in rect: CGRect) -> Path {
        var dots = Path()
        for y in [rect.minY, rect.midY - 1.5, rect.maxY - 3] {
            for x in [rect.minX, rect.maxX - 3] {
                dots.addEllipse(in: CGRect(x: x, y: y, width: 3, height: 3))
            }
        }
        return dots
    }
}

private struct RowHover: ViewModifier {
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(.primary.opacity(hovering ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 8))
            .onHover { hovering = $0 }
    }
}
