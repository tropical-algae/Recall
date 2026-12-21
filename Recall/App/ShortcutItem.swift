import Foundation

struct ShortcutItem: Identifiable, Equatable {
    let id: UUID
    let name: String

    static func parse(_ output: String) throws -> [ShortcutItem] {
        try output.split(whereSeparator: \.isNewline).map { line in
            guard let start = line.lastIndex(of: "("), line.last == ")",
                  let id = UUID(uuidString: String(line[start...].dropFirst().dropLast())) else {
                throw LaunchIssue.configuration("无法识别快捷指令列表，请刷新重试。")
            }
            return ShortcutItem(id: id, name: line[..<start].trimmingCharacters(in: .whitespaces))
        }
    }

    static func invoke(_ arguments: [String], executable: String = "/usr/bin/shortcuts",
                       capture: Bool = false) async throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = capture ? Pipe() : nil
        if let pipe { process.standardOutput = pipe } else { process.standardOutput = FileHandle.nullDevice }
        try Task.checkCancellation()
        try process.run()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let data = pipe?.fileHandleForReading.readDataToEndOfFile() ?? Data()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else {
                        let message = capture ? "无法读取快捷指令，请刷新重试。" : "快捷指令未完成，请检查权限或重新选择。"
                        continuation.resume(throwing: LaunchIssue.configuration(message))
                        return
                    }
                    guard let value = String(data: data, encoding: .utf8) else {
                        continuation.resume(throwing: LaunchIssue.configuration("无法读取快捷指令名称。"))
                        return
                    }
                    continuation.resume(returning: value)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
