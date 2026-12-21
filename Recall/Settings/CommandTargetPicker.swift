import SwiftUI
import UniformTypeIdentifiers

/// The draft owns the selected image. No file changes until the editor saves.
struct CommandTargetPicker: View {
    let command: Command
    let store: CommandIconStore
    @Binding var icon: AppModel.IconChange
    @Binding var pendingURL: URL?
    @Binding var error: String?
    @Binding var name: String
    let chooseApplication: (() -> Void)?
    let refocus: () -> Void

    @State private var selecting = false
    @State private var preview: NSImage?

    private var importing: Bool { pendingURL != nil }

    private var custom: Bool {
        switch icon {
        case .unchanged: return command.customIconID != nil
        case .useApplication: return false
        case .replace: return true
        }
    }

    private var displayImage: NSImage? {
        if let preview { return preview }
        guard !command.name.isEmpty else { return nil }
        var draft = command
        if !custom { draft.customIconID = nil }
        return applicationIcon(for: draft, store: store)
    }

    var body: some View {
        HStack(spacing: 12) {
            Button { selecting = true } label: {
                Group {
                    if importing {
                        ProgressView().controlSize(.small)
                    } else if let image = displayImage {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else {
                        Image(systemName: "app.dashed").font(.title).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(importing)
            .accessibilityLabel("选择自定义图标")
            .help("选择宽高相等的图片")

            VStack(alignment: .leading, spacing: 5) {
                TextField("指令名称", text: $name)
                    .font(.headline).textFieldStyle(.plain)
                HStack(spacing: 10) {
                    Button(custom ? "更换图标…" : "自定图标…") { selecting = true }
                    if custom {
                        Button("还原默认") {
                            icon = .useApplication
                            preview = nil
                            error = nil
                            refocus()
                        }
                    } else {
                        Text("1 ∶ 1").foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .buttonStyle(.link)
                .disabled(importing)
            }
            Spacer(minLength: 4)
            if let chooseApplication {
                Button(command.action.applicationURL == nil ? "选择应用…" : "更换应用…", action: chooseApplication)
                    .disabled(importing)
            }
        }
        .padding(12)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .fileImporter(isPresented: $selecting, allowedContentTypes: [.image]) { result in
            switch result {
            case .success(let url):
                error = nil
                pendingURL = url
            case .failure(let issue):
                error = issue.localizedDescription
                refocus()
            }
        }
        .task(id: pendingURL) {
            if let pendingURL { await importIcon(from: pendingURL) }
        }
    }

    private func importIcon(from url: URL) async {
        defer {
            pendingURL = nil
            refocus()
        }
        do {
            let png = try await Self.read(url)
            try Task.checkCancellation()
            preview = NSImage(data: png)
            icon = .replace(png)
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }

    // Keep access to the user's selection scoped to the background decode.
    private nonisolated static func read(_ url: URL) async throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try CommandIconStore.importPNG(from: url)
    }
}
