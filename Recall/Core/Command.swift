import Foundation

enum Direction: String, Codable, CaseIterable {
    case up, down, left, right

    var glyph: String {
        switch self {
        case .up: return "↑"
        case .down: return "↓"
        case .left: return "←"
        case .right: return "→"
        }
    }
}

enum CommandAction: Codable, Equatable {
    case runShortcut(id: UUID, name: String)
    case openURL(String)
    case openApplication(bundleIdentifier: String, path: String)
}

enum CommandLink {
    static func parse(_ input: String) -> URL? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.rangeOfCharacter(from: .controlCharacters) == nil,
              value.range(of: "%(?![0-9a-fA-F]{2})", options: .regularExpression) == nil else { return nil }
        // Foundation treats the hostname in example.com:8080 as a scheme.
        let authority = value.prefix { !"/?#".contains($0) }
        let parts = authority.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 2, parts[0].contains("."), !parts[1].isEmpty, parts[1].allSatisfy({ $0.isASCII && $0.isNumber }) {
            guard UInt16(parts[1]) != nil else { return nil }
            value = "https://" + value
        } else if URLComponents(string: value)?.scheme == nil {
            guard authority.contains(".") else { return nil }
            value = "https://" + value
        }
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              !["javascript", "data", "file"].contains(scheme),
              !value.dropFirst(scheme.count + 1).allSatisfy({ "/?#".contains($0) }) else { return nil }
        if scheme == "http" || scheme == "https" {
            guard let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        }
        return url
    }
}

struct Command: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var sequence: [Direction]
    var action: CommandAction
    var isEnabled: Bool
    var lastUsed: Date?
    // Absent in existing commands.v1 profiles. Images live outside UserDefaults.
    var customIconID: UUID?

    init(
        id: UUID = UUID(),
        name: String,
        sequence: [Direction],
        action: CommandAction,
        isEnabled: Bool = true,
        lastUsed: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.sequence = sequence
        self.action = action
        self.isEnabled = isEnabled
        self.lastUsed = lastUsed
    }
}

enum CommandValidator {
    static let maxLength = 8

    static func issue(for candidate: Command, in commands: [Command]) -> String? {
        let keys = candidate.sequence
        guard !keys.isEmpty else { return "请至少输入一个方向键。" }
        guard keys.count <= maxLength else { return "指令最多包含 \(maxLength) 个方向键。" }

        // Disabled commands reserve their sequences so re-enabling is always safe.
        for other in commands where other.id != candidate.id {
            if keys == other.sequence {
                return "与「\(other.name)」的指令重复。"
            }
            if keys.starts(with: other.sequence) {
                return "指令开头会先触发「\(other.name)」，请更换按键。"
            }
            if other.sequence.starts(with: keys) {
                return "这组按键是「\(other.name)」的开头，请继续输入或更换按键。"
            }
        }
        return nil
    }
}
