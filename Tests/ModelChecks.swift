import AppKit
import Carbon.HIToolbox

@MainActor
private func checkInputPreferences() {
    let suite = "Recall.InputChecks.\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(defaults: defaults)
    precondition(!model.holdEnabled && model.activeHold() == nil)
    model.holdKey = HoldKey(code: kVK_Space)
    model.holdEnabled = true
    let reloaded = AppModel(defaults: defaults)
    precondition(reloaded.holdEnabled && reloaded.holdKey == model.holdKey)
    reloaded.holdKey = HoldKey(code: kVK_ANSI_W)
    precondition(reloaded.activeHold() == nil)
    precondition(model.directionKeys == .arrowsOnly)
    model.directionKeys = .both
    precondition(AppModel(defaults: defaults).directionKeys == .both)
}

// No windows, hotkey registrations or app launches. Each run has its own preferences domain.
@main
@MainActor
enum ModelChecks {
    static func main() async throws {
        let suite = "Recall.ModelChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try checkLinks()
        try await checkShortcuts()
        let terminalID = "com.apple.Terminal"
        let path = "/System/Applications/Utilities/Terminal.app"
        let installed = CommandAction.openApplication(bundleIdentifier: terminalID, path: path)
        let unknownID = "invalid.recall.\(UUID().uuidString)"
        let absent = CommandAction.openApplication(bundleIdentifier: unknownID, path: "/\(unknownID).app")
        let moved = CommandAction.openApplication(bundleIdentifier: terminalID, path: "/\(unknownID).app")
        let mismatch = CommandAction.openApplication(bundleIdentifier: unknownID, path: path)
        precondition(installed.applicationURL?.path == path)
        precondition(mismatch.applicationURL == nil && absent.applicationURL == nil)
        // Launch Services can be unavailable in a headless build environment.
        precondition(moved.applicationURL == NSWorkspace.shared.urlForApplication(withBundleIdentifier: terminalID))

        var first = Command(name: "Terminal", sequence: [.up, .down], action: installed)
        let missing = Command(name: "Missing", sequence: [.up, .left], action: absent,
                              lastUsed: Date(timeIntervalSince1970: 10))
        for command in [first, missing] {
            let icon = applicationIcon(for: command)
            precondition(icon.isValid && icon.size.width > 0 && icon.size.height > 0)
        }

        func load() -> AppModel {
            AppModel(defaults: UserDefaults(suiteName: suite)!) { action in
                guard action == installed else { throw LaunchIssue.missing }
            }
        }

        try checkIconLifecycle(first, source: path)
        let fresh = load()
        precondition(fresh.commandOrder == .recent)
        precondition(fresh.recentLimit == 5 && fresh.motionEnabled && fresh.hotKey == .defaultValue)
        precondition(fresh.dimStrength == 0.36 && fresh.panelTransparency == 0.22)
        precondition(fresh.soundVolume == 0.3)
        precondition(fresh.footerText == "愿自由与你同在")
        for command in fresh.commands { fresh.remove(command) }
        // Upgrade a profile with an existing dimmer preference and no HUD personalization.
        let custom = HotKey(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(controlKey | shiftKey))
        defaults.set(try JSONEncoder().encode(custom), forKey: "hotKey")
        defaults.set(0.14, forKey: "dimStrength")
        let model = load()
        precondition(model.commands.isEmpty && model.hotKey == custom)
        checkSoundVolume(model, defaults: defaults)
        precondition(model.dimStrength == 0.14 && model.panelTransparency == 0.22)
        precondition(model.footerText == "愿自由与你同在")
        model.panelTransparency = 0.07
        precondition(load().panelTransparency == 0.07 && load().dimStrength == 0.14)
        model.dimStrength = 0.42
        precondition(load().panelTransparency == 0.07 && load().dimStrength == 0.42)
        model.footerText = "愿自由\r\n与你\u{2028}同在\t🚀"
        precondition(model.footerText == "愿自由 与你 同在 🚀" && load().footerText == model.footerText)
        let twelve = "12345678901👨‍👩‍👧‍👦"
        model.footerText = twelve + "更多"
        precondition(model.footerText.count == 12 && model.footerText == twelve && load().footerText == twelve)
        model.footerText = ""
        precondition(load().footerText.isEmpty)
        model.panelTransparency = -0.2
        precondition(model.panelTransparency == 0 && load().panelTransparency == 0)
        model.panelTransparency = 0.95
        precondition(model.panelTransparency == 0.95 && load().panelTransparency == 0.95)
        model.panelTransparency = 1
        precondition(load().panelTransparency == 1 && load().dimStrength == 0.42)
        model.panelTransparency = .nan
        precondition(model.panelTransparency == 0.22 && load().panelTransparency == 0.22)
        model.recentLimit = 1
        model.motionEnabled = false
        try model.save(first)
        try model.save(missing)
        first.name = "终端"
        first.isEnabled = false
        try model.save(first)
        let edited = load()
        precondition(edited.commands == [first, missing] && !edited.motionEnabled && edited.recentLimit == 1)
        precondition(CommandSession(commands: edited.commands).candidates == [missing])

        // Bypass the editor. Disabled bindings reserve both shorter and longer prefixes.
        let snapshot = defaults.data(forKey: "commands.v1")
        for sequence in [[.up], first.sequence, first.sequence + [.right]] {
            do {
                try edited.save(Command(name: "Conflict", sequence: sequence, action: installed))
                preconditionFailure("The model accepted a conflicting sequence")
            } catch LaunchIssue.configuration(let message) {
                precondition(message.contains(first.name))
            }
        }
        precondition(edited.commands == [first, missing] && defaults.data(forKey: "commands.v1") == snapshot)
        first.isEnabled = true
        try edited.save(first)
        var session = CommandSession(commands: edited.commands)
        precondition(Array(session.candidates.prefix(edited.recentLimit)) == [missing])
        precondition(session.press(.up) == .pending && session.press(.down) == .matched(first))

        do {
            try await edited.perform(missing)
            preconditionFailure("Failed execution should propagate to the caller")
        } catch LaunchIssue.missing {
            precondition(edited.commands == [first, missing] && load().commands == edited.commands)
        }
        try await edited.perform(first)
        let restored = load()
        precondition(restored.commands == edited.commands && restored.commands[0].lastUsed != nil)
        precondition(CommandSession(commands: restored.commands).candidates.first?.id == first.id)

        // The completion of an earlier request must not mark a replacement or recreate a deleted entry.
        var replacement = first
        replacement.action = absent
        try restored.save(replacement)
        try await restored.perform(first)
        precondition(load().commands == [replacement, missing])
        restored.remove(replacement)
        try await restored.perform(first)
        precondition(load().commands == [missing])
        restored.remove(missing)
        precondition(load().commands.isEmpty)

        // The stored list is the manual order, regardless of which mode is active.
        let disabled = Command(name: "Disabled", sequence: [.down], action: installed,
                               isEnabled: false, lastUsed: Date(timeIntervalSince1970: 200))
        let last = Command(name: "Last", sequence: [.left], action: installed)
        for command in [first, missing, disabled, last] { try restored.save(command) }
        try restored.moveCommands(from: [1, 3], to: 0)
        let movedCommands = [missing, last, first, disabled]
        precondition(restored.commands == movedCommands && restored.commandOrder == .recent)
        precondition(load().commands == movedCommands)
        restored.commandOrder = .manual
        let manual = load()
        precondition(manual.commandOrder == .manual && manual.commands == movedCommands)
        try await manual.perform(first)
        let used = manual.commands[2]
        precondition(used.id == first.id && used.lastUsed != nil)
        try manual.moveCommands(from: [0, 2], to: 4)
        let reordered = [last, disabled, missing, used]
        precondition(manual.commands == reordered && load().commands == reordered)
        precondition(CommandSession(commands: manual.commands, order: manual.commandOrder).candidates == [last, missing, used])
        manual.commandOrder = .recent
        let ranked = load()
        precondition(ranked.commandOrder == .recent && ranked.commands == reordered)
        precondition(CommandSession(commands: ranked.commands, order: ranked.commandOrder).candidates == [used, missing, last])

        // Stale drag indices and drops back onto the original row must not move anything.
        let savedOrder = defaults.data(forKey: "commands.v1")
        try ranked.moveCommands(from: [], to: 4)
        try ranked.moveCommands(from: [0, 4], to: 2)
        try ranked.moveCommands(from: [0], to: -1)
        try ranked.moveCommands(from: [1], to: 5)
        try ranked.moveCommands(from: [0], to: 1)
        precondition(ranked.commands == reordered && defaults.data(forKey: "commands.v1") == savedOrder)

        // A pre-existing overlapping list still resolves at the first exact hit.
        let short = Command(name: "Short", sequence: [.up], action: installed)
        defaults.set(try JSONEncoder().encode([first, short]), forKey: "commands.v1")
        var legacy = CommandSession(commands: load().commands)
        precondition(legacy.press(.up) == .matched(short) && legacy.press(.down) == .finished)

        // Preserve unreadable data for recovery instead of silently replacing it with samples.
        let damaged = Data("invalid".utf8)
        defaults.set(damaged, forKey: "commands.v1")
        defaults.set(damaged, forKey: "hotKey")
        defaults.set("unknown", forKey: "commandOrder")
        defaults.set(100, forKey: "recentLimit")
        defaults.set(1.5, forKey: "panelTransparency")
        defaults.set(twelve + "\n下一行", forKey: "footerText")
        let recovered = load()
        precondition(recovered.commandOrder == .recent)
        try recovered.moveCommands(from: [0], to: 0)
        precondition(recovered.commands.isEmpty && recovered.hotKey == .defaultValue && recovered.recentLimit == 8)
        precondition(recovered.panelTransparency == 1 && recovered.footerText == twelve)
        precondition(recovered.dimStrength == 0.42)
        defaults.set(-1, forKey: "recentLimit")
        precondition(load().recentLimit == 1)
        precondition(defaults.data(forKey: "commands.v1") == damaged && defaults.data(forKey: "hotKey") == damaged)
        checkInputPreferences()
        print("Recall model, persistence, resolver and simulated execution checks passed")
    }

    private static func checkSoundVolume(_ model: AppModel, defaults: UserDefaults) {
        func restored() -> Double { AppModel(defaults: defaults).soundVolume }
        precondition(model.soundVolume == 0.3, "Existing profiles should inherit the default volume")
        for (input, expected) in [(0.67, 0.67), (0, 0), (1.4, 1), (-0.1, 0), (.nan, 0.3), (0.01, 0.01)] {
            model.soundVolume = input
            precondition(model.soundVolume == expected && restored() == expected)
        }
        defaults.set(-2.0, forKey: "soundVolume")
        precondition(restored() == 0)
        defaults.set(1.5, forKey: "soundVolume")
        precondition(restored() == 1)
        defaults.set(Double.infinity, forKey: "soundVolume")
        precondition(restored() == 0.3)
        defaults.set("invalid", forKey: "soundVolume")
        precondition(restored() == 0.3)
        defaults.removeObject(forKey: "soundVolume")
    }

    private static func checkIconLifecycle(_ first: Command, source: String) throws {
        let suite = "Recall.IconLifecycle.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let store = CommandIconStore(directory: folder)
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }
        func load() -> AppModel { AppModel(defaults: defaults, iconStore: store) }
        let legacy = try JSONEncoder().encode([first])
        precondition(String(bytes: legacy, encoding: .utf8)?.contains("customIconID") == false)
        defaults.set(legacy, forKey: "commands.v1")
        let model = load()
        precondition(model.commands.first?.customIconID == nil)
        guard let bundle = Bundle(url: URL(fileURLWithPath: source)),
              let file = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
              let url = bundle.url(forResource: (file as NSString).deletingPathExtension, withExtension: "icns")
        else { fatalError("Missing fixture") }
        let png = try CommandIconStore.importPNG(from: url)
        try model.save(first, icon: .replace(png))
        let icon1 = load().commands[0].customIconID!
        precondition(store.read(id: icon1)?.bytes == png && defaults.data(forKey: "commands.v1")!.count < 1024)
        var edit = model.commands[0]
        let tile = applicationIcon(for: edit, store: store)
        precondition(tile.size == NSSize(width: 48, height: 48))
        edit.isEnabled = false
        try model.save(edit)
        precondition(load().commands[0].customIconID == icon1)
        do {
            try model.save(edit, icon: .replace(Data([0, 1, 2])))
            fatalError("Invalid icon accepted")
        } catch {
            precondition(store.read(id: icon1)?.bytes == png && load().commands == [edit])
        }
        // Encoding can fail after the replacement PNG has already been written.
        let invalid = Command(name: "Invalid", sequence: [.left], action: first.action,
                              lastUsed: Date(timeIntervalSinceReferenceDate: .infinity))
        do {
            try model.save(invalid, icon: .replace(png))
            preconditionFailure("A non-finite usage date must fail JSON encoding")
        } catch is EncodingError {
            let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            precondition(files == [icon1.uuidString + ".png"])
            precondition(model.commands == [edit] && load().commands == [edit])
        }
        try model.save(edit, icon: .replace(png))
        let icon2 = load().commands[0].customIconID!
        precondition(icon2 != icon1 && store.read(id: icon1) == nil && store.read(id: icon2)?.bytes == png)
        try model.save(edit, icon: .useApplication)
        precondition(load().commands[0].customIconID == nil && store.read(id: icon2) == nil)
        try model.save(edit, icon: .replace(png))
        let icon3 = load().commands[0].customIconID!
        store.remove(id: icon3)
        precondition(applicationIcon(for: model.commands[0], store: store).isValid)
        try model.save(edit, icon: .replace(png))
        let icon4 = load().commands[0].customIconID!
        model.remove(edit)
        precondition(load().commands.isEmpty && store.read(id: icon4) == nil)
        try model.save(first, icon: .replace(png))
        let original = defaults.data(forKey: "commands.v1")
        let retainedIcon = model.commands[0].customIconID!
        var replacement = model.commands[0]
        replacement.action = .openURL("https://example.com")
        try model.save(replacement, icon: .useApplication)
        precondition(store.read(id: retainedIcon)?.bytes == png)
        precondition(defaults.data(forKey: "commands.v1") == original && load().commands.first?.customIconID == nil)
        print("Legacy commands, custom icons, failed writes, restoration, fallback and deletion passed")
    }
}

extension ModelChecks {
    private static func checkShortcuts() async throws {
        let first = UUID()
        let second = UUID()
        let name = "工作 (1) & test"
        let list = try ShortcutItem.parse("\(name) (\(first))\n\(name) (\(second))\n")
        precondition(list.map(\.id) == [first, second] && list.allSatisfy { $0.name == name })
        precondition((try? ShortcutItem.parse("bad output")) == nil)
        let action = CommandAction.runShortcut(id: first, name: name)
        let restored = try JSONDecoder().decode(CommandAction.self, from: JSONEncoder().encode(action))
        precondition(restored == action)
        let output = try await ShortcutItem.invoke(["run", first.uuidString], executable: "/bin/echo", capture: true)
        precondition(output == "run \(first)\n")
        let failed = try? await ShortcutItem.invoke([], executable: "/usr/bin/false")
        precondition(failed == nil)
    }

    private static func checkLinks() throws {
        precondition(CommandLink.parse(" example.com/a%20b?q=1#top ")?.absoluteString == "https://example.com/a%20b?q=1#top")
        precondition(CommandLink.parse("steam://open/library")?.scheme == "steam")
        precondition(CommandLink.parse("mailto:test@example.com") != nil)
        for invalid in ["", "abc", "https://", "https://x/%xx", "https://user:x@host", "file:///tmp/a",
                        "javascript:alert(1)", "data:,hello", "x://", "a\nb.com"] {
            precondition(CommandLink.parse(invalid) == nil, invalid)
        }
        for address in ["example.com:8080/docs", "example.com:443", "sub.example.org:3000?q=1#top",
                        "127.0.0.1:8080/a%20b", "example.org:9000#section"] {
            precondition(CommandLink.parse(address)?.absoluteString == "https://" + address, address)
        }
        for address in ["http://example.com:8080/docs", "com.example.app://open:42", "tel:12345", "com.example.app:item"] {
            precondition(CommandLink.parse(address)?.absoluteString == address, address)
        }
        precondition(CommandLink.parse("example.com:65536") == nil)
        let suite = "Recall.LinkChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = Data("[]".utf8)
        defaults.set(old, forKey: "commands.v1")
        let model = AppModel(defaults: defaults)
        let link = Command(name: "Web", sequence: [.up], action: .openURL("https://example.com"))
        try model.save(link)
        precondition(defaults.data(forKey: "commands.v1") == old)
        precondition(AppModel(defaults: defaults).commands == [link])
        model.remove(link)
        precondition(AppModel(defaults: defaults).commands.isEmpty)
        defaults.set(Data(), forKey: "commands.v2")
        precondition((try? AppModel(defaults: defaults).save(link)) == nil)
        precondition(defaults.data(forKey: "commands.v2") == Data())
    }
}
