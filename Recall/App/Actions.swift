import AppKit

extension CommandAction {
    var targetLabel: String {
        switch self {
        case .openApplication: return "应用"
        case .openURL: return "链接"
        case .runShortcut: return "快捷指令"
        }
    }

    // Prefer the particular copy chosen by the user. If it moved, ask Launch Services.
    var applicationURL: URL? {
        switch self {
        case .runShortcut:
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts")
        case .openURL(let value):
            return CommandLink.parse(value).flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
        case .openApplication(let bundleIdentifier, let path):
            let saved = URL(fileURLWithPath: path, isDirectory: true)
            if !path.isEmpty, saved.pathExtension == "app",
               FileManager.default.fileExists(atPath: path),
               Bundle(url: saved)?.bundleIdentifier == bundleIdentifier {
                return saved
            }
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
        }
    }
}

enum LaunchIssue: LocalizedError {
    case missing, failed, configuration(String)
    var errorDescription: String? {
        switch self {
        case .missing: return "找不到应用，请在设置中重新选择。"
        case .failed: return "无法打开应用，请检查应用是否可用。"
        case .configuration(let message): return message
        }
    }
}

@MainActor
struct ActionExecutor {
    func execute(_ action: CommandAction) async throws {
        switch action {
        case .runShortcut(let id, _):
            _ = try await ShortcutItem.invoke(["run", id.uuidString])
        case .openURL(let value):
            guard let url = CommandLink.parse(value) else { throw LaunchIssue.configuration("链接无效，请重新编辑。") }
            let options = NSWorkspace.OpenConfiguration()
            options.addsToRecentItems = false
            do {
                _ = try await NSWorkspace.shared.open(url, configuration: options)
            } catch {
                throw LaunchIssue.configuration("无法打开链接，请检查地址及对应应用。")
            }
        case .openApplication:
            guard let url = action.applicationURL else { throw LaunchIssue.missing }
            let options = NSWorkspace.OpenConfiguration()
            options.activates = true
            options.createsNewApplicationInstance = false
            options.addsToRecentItems = false
            try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
                NSWorkspace.shared.openApplication(at: url, configuration: options) { app, _ in
                    if app != nil { result.resume() }
                    else { result.resume(throwing: LaunchIssue.failed) }
                }
            }
        }
    }
}

extension Command {
    static func examples() -> [Command] {
        let examples: [(String, String, [Direction])] = [
            ("com.apple.Terminal", "/System/Applications/Utilities/Terminal.app", [.up, .down, .right]),
            ("com.apple.dt.Xcode", "/Applications/Xcode.app", [.up, .down, .left]),
            ("com.apple.Safari", "/Applications/Safari.app", [.down, .right, .up]),
            ("com.apple.Notes", "/System/Applications/Notes.app", [.left, .left, .down, .up]),
            ("com.apple.Music", "/System/Applications/Music.app", [.up, .right, .down, .down]),
            ("com.apple.calculator", "/System/Applications/Calculator.app", [.right, .up, .right])
        ]
        return examples.compactMap { id, path, keys in
            guard let url = CommandAction.openApplication(bundleIdentifier: id, path: path).applicationURL else { return nil }
            let name = (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
            return Command(name: name, sequence: keys,
                           action: .openApplication(bundleIdentifier: id, path: url.path))
        }
    }
}
