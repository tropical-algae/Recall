import SwiftUI

struct ShortcutPicker: View {
    @Binding var selection: ShortcutItem?
    let refocus: () -> Void
    @State private var items: [ShortcutItem]?
    @State private var query = ""
    @State private var refresh = UUID()
    @State private var error: String?

    var body: some View {
        HStack {
            TextField("搜索快捷指令", text: $query)
            Menu(selection?.name ?? "选择快捷指令") {
                let matches = (items ?? []).filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
                if matches.isEmpty { Text("没有匹配的快捷指令") }
                let counts = Dictionary(grouping: matches, by: \.name)
                ForEach(matches) { item in
                    let duplicate = (counts[item.name]?.count ?? 0) > 1
                    Button(duplicate ? "\(item.name) · \(item.id.uuidString.prefix(6))" : item.name) {
                        selection = item
                        query = ""
                        refocus()
                    }
                }
            }
            .frame(width: 174)
            .disabled(items?.isEmpty != false)
            Button { refresh = UUID() } label: { Image(systemName: "arrow.clockwise") }
                .accessibilityLabel("刷新快捷指令")
            Button("打开") {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") {
                    NSWorkspace.shared.open(url)
                }
            }
            .help("打开快捷指令 App")
        }
        .task(id: refresh) {
            items = nil
            error = nil
            do {
                let output = try await ShortcutItem.invoke(["list", "--show-identifiers"], capture: true)
                try Task.checkCancellation()
                let list = try ShortcutItem.parse(output)
                items = list
                if let id = selection?.id {
                    selection = list.first { $0.id == id }
                    if selection == nil { error = "原快捷指令已不存在，请重新选择。" }
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        if let error {
            Text(error).foregroundStyle(.orange)
        } else if let items {
            if items.isEmpty { Text("尚无快捷指令，请先创建并刷新。").foregroundStyle(.secondary) }
        } else {
            Text("正在读取快捷指令…").foregroundStyle(.secondary)
        }
    }
}
