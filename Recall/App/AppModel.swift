import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    nonisolated static let dimRange = 0.0...0.60
    nonisolated static let volumeRange = 0.0...1.0
    nonisolated static let defaultSoundVolume = 0.3
    nonisolated static let transparencyRange = 0.0...1.0
    nonisolated static let defaultPanelTransparency = 0.22
    nonisolated static let defaultFooterText = "愿自由与你同在"
    nonisolated static let footerLimit = 12

    // These names form the on-disk preferences format across releases.
    private enum Key {
        static let extended = "commands.v2"
        static let commands = "commands.v1"
        static let hold = "holdKey"
        static let holdEnabled = "holdEnabled"
        static let directionKeys = "directionKeys"
        static let hotKey = "hotKey"
        static let commandOrder = "commandOrder"
        static let recentLimit = "recentLimit"
        static let soundVolume = "soundVolume"
        static let motionEnabled = "motionEnabled"
        static let dimStrength = "dimStrength"
        static let panelTransparency = "panelTransparency"
        static let footerText = "footerText"
    }

    let iconStore: CommandIconStore
    let sound: SoundPlaying
    let unreadableCommands: Bool
    var migrated: Bool { defaults.object(forKey: Key.extended) != nil }
    private let defaults: UserDefaults
    private let execute: (CommandAction) async throws -> Void
    private lazy var shortcut = GlobalHotKey { [weak self] in self?.onTrigger?() }

    var onTrigger: (() -> Void)?
    private(set) var isEditingCommand = false
    @Published private(set) var commands: [Command]
    @Published private(set) var hotKey: HotKey
    @Published private(set) var hotKeyError: String?
    @Published var holdKey: HoldKey? {
        didSet { defaults.set(holdKey.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.hold) }
    }
    @Published var holdEnabled: Bool {
        didSet { defaults.set(holdEnabled, forKey: Key.holdEnabled) }
    }

    func activeHold() -> HoldKey? {
        guard holdEnabled, let holdKey, hotKey.members.contains(holdKey) else { return nil }
        let risk = HoldRisk(key: holdKey, chord: hotKey, reserved: HotKey.systemShortcuts())
        return risk.usable(directionKeys) ? holdKey : nil
    }

    @Published var directionKeys: DirectionKeys {
        didSet { defaults.set(directionKeys.rawValue, forKey: Key.directionKeys) }
    }
    @Published var commandOrder: CommandOrder {
        didSet { defaults.set(commandOrder.rawValue, forKey: Key.commandOrder) }
    }
    @Published var recentLimit: Int {
        didSet { defaults.set(recentLimit, forKey: Key.recentLimit) }
    }
    @Published var motionEnabled: Bool {
        didSet { defaults.set(motionEnabled, forKey: Key.motionEnabled) }
    }
    @Published var dimStrength: Double {
        didSet { defaults.set(dimStrength, forKey: Key.dimStrength) }
    }
    // Normalize values before publishing them to the UI and services.
    @Published private var storedVolume: Double
    @Published private var storedTransparency: Double
    @Published private var storedFooter: String

    var soundVolume: Double {
        get { storedVolume }
        set {
            let volume = Self.volume(newValue)
            guard volume != storedVolume else { return }
            storedVolume = volume
            sound.setVolume(volume)
            defaults.set(volume, forKey: Key.soundVolume)
        }
    }

    var panelTransparency: Double {
        get { storedTransparency }
        set {
            storedTransparency = Self.transparency(newValue)
            defaults.set(storedTransparency, forKey: Key.panelTransparency)
        }
    }

    var footerText: String {
        get { storedFooter }
        set {
            storedFooter = Self.singleLine(newValue)
            defaults.set(storedFooter, forKey: Key.footerText)
        }
    }

    private static func volume(_ value: Double) -> Double {
        value.isFinite ? min(volumeRange.upperBound, max(volumeRange.lowerBound, value)) : defaultSoundVolume
    }

    private static func transparency(_ value: Double) -> Double {
        value.isFinite ? min(transparencyRange.upperBound, max(transparencyRange.lowerBound, value)) : defaultPanelTransparency
    }

    private static func singleLine(_ value: String) -> String {
        let parts = value.split { $0.isNewline || $0 == "\t" }
        return String(parts.joined(separator: " ").prefix(footerLimit))
    }

    init(defaults: UserDefaults = .standard, iconStore: CommandIconStore = .shared, sound: SoundPlaying = SoundEffects(),
         execute: @escaping (CommandAction) async throws -> Void = { try await ActionExecutor().execute($0) }) {
        self.execute = execute
        self.defaults = defaults
        self.iconStore = iconStore
        self.sound = sound
        defaults.register(defaults: [
            Key.recentLimit: 5, Key.soundVolume: Self.defaultSoundVolume, Key.motionEnabled: true, Key.dimStrength: 0.36,
            Key.panelTransparency: Self.defaultPanelTransparency, Key.footerText: Self.defaultFooterText
        ])
        let decoder = JSONDecoder()
        func decode<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
            defaults.data(forKey: key).flatMap { try? decoder.decode(type, from: $0) }
        }
        // Only a fresh profile gets active examples. An unreadable saved list stays empty.
        let source = defaults.object(forKey: Key.extended) == nil ? Key.commands : Key.extended
        let saved = decode([Command].self, forKey: source)
        unreadableCommands = defaults.object(forKey: source) != nil && saved == nil
        commands = saved ?? (unreadableCommands ? [] : Command.examples())
        hotKey = decode(HotKey.self, forKey: Key.hotKey) ?? .defaultValue
        holdKey = decode(HoldKey.self, forKey: Key.hold)
        holdEnabled = defaults.bool(forKey: Key.holdEnabled)
        directionKeys = DirectionKeys(rawValue: defaults.string(forKey: Key.directionKeys) ?? "") ?? .arrowsOnly
        commandOrder = defaults.string(forKey: Key.commandOrder).flatMap(CommandOrder.init(rawValue:)) ?? .recent
        recentLimit = min(8, max(1, defaults.integer(forKey: Key.recentLimit)))
        storedVolume = Self.volume(defaults.object(forKey: Key.soundVolume) as? Double ?? Self.defaultSoundVolume)
        motionEnabled = defaults.bool(forKey: Key.motionEnabled)
        dimStrength = min(Self.dimRange.upperBound, max(Self.dimRange.lowerBound, defaults.double(forKey: Key.dimStrength)))
        let transparency = defaults.object(forKey: Key.panelTransparency) as? Double
        storedTransparency = Self.transparency(transparency ?? Self.defaultPanelTransparency)
        storedFooter = Self.singleLine(defaults.string(forKey: Key.footerText) ?? Self.defaultFooterText)
        sound.setVolume(storedVolume)
    }

    func start() {
        guard !isEditingCommand else { return }
        do {
            try shortcut.register(hotKey)
            hotKeyError = nil
        } catch { hotKeyError = error.localizedDescription }
    }

    func stop() { shortcut.unregister() }

    func changeHotKey(_ key: HotKey) throws {
        let data = try JSONEncoder().encode(key)
        try shortcut.register(key)
        hotKey = key
        hotKeyError = nil
        defaults.set(data, forKey: Key.hotKey)
    }

    enum IconChange {
        case unchanged
        case useApplication
        case replace(Data)

        func resolve(previous: UUID?, in store: CommandIconStore) throws -> UUID? {
            switch self {
            case .unchanged: return previous
            case .useApplication: return nil
            case .replace(let png):
                // A new ID gives the thumbnail cache an unambiguous revision.
                let id = UUID()
                try store.write(png, id: id)
                return id
            }
        }
    }

    func save(_ command: Command, icon: IconChange = .unchanged) throws {
        if let issue = CommandValidator.issue(for: command, in: commands) {
            throw LaunchIssue.configuration(issue)
        }
        if case .openURL(let value) = command.action, CommandLink.parse(value) == nil {
            throw LaunchIssue.configuration("请输入有效链接。")
        }
        let index = commands.firstIndex { $0.id == command.id }
        let previous = index.map { commands[$0] }
        var edited = command
        if let previous {
            edited.lastUsed = previous.action == edited.action ? previous.lastUsed : nil
        }
        edited.customIconID = try icon.resolve(previous: previous?.customIconID, in: iconStore)
        do {
            try updateCommands { updated in
                if let index { updated[index] = edited } else { updated.append(edited) }
            }
        } catch {
            discardUnusedIcon(edited.customIconID)
            throw error
        }
        if edited.customIconID != previous?.customIconID {
            discardUnusedIcon(previous?.customIconID)
        }
    }

    func remove(_ command: Command) {
        guard let index = commands.firstIndex(where: { $0.id == command.id }) else { return }
        let iconID = commands[index].customIconID
        try? updateCommands { $0.remove(at: index) }
        discardUnusedIcon(iconID)
    }

    private func discardUnusedIcon(_ id: UUID?) {
        guard let id, !commands.contains(where: { $0.customIconID == id }) else { return }
        if migrated, let original = defaults.data(forKey: Key.commands) {
            guard let saved = try? JSONDecoder().decode([Command].self, from: original),
                  !saved.contains(where: { $0.customIconID == id }) else { return }
        }
        iconStore.remove(id: id)
        forgetCustomIcon(id)
    }

    /// Offsets refer to the full saved list, including disabled commands.
    func moveCommands(from offsets: IndexSet, to destination: Int) throws {
        guard !offsets.isEmpty, offsets.isSubset(of: IndexSet(integersIn: commands.indices)),
              (0...commands.count).contains(destination) else { return }
        try updateCommands(skipUnchanged: true) { $0.move(fromOffsets: offsets, toOffset: destination) }
    }

    // Publish a single snapshot only after the complete edit can be persisted.
    private func updateCommands(skipUnchanged: Bool = false, _ edit: (inout [Command]) -> Void) throws {
        guard !unreadableCommands else { throw LaunchIssue.configuration("无法读取已有指令，已停止写入。") }
        var updated = commands
        edit(&updated)
        if skipUnchanged && updated == commands { return }
        let data = try JSONEncoder().encode(updated)
        let extended = migrated || updated.contains {
            if case .openApplication = $0.action { return false }
            return true
        }
        let key = extended ? Key.extended : Key.commands
        defaults.set(data, forKey: key)
        guard defaults.data(forKey: key) == data else { throw LaunchIssue.configuration("无法保存指令。") }
        commands = updated
    }

    func perform(_ command: Command) async throws {
        let invoked = Date()
        try await execute(command.action)
        guard let index = commands.firstIndex(where: { $0.id == command.id && $0.action == command.action }),
              commands[index].lastUsed ?? .distantPast < invoked else { return }
        try? updateCommands { $0[index].lastUsed = invoked }
    }

    func beginCommandEditing() {
        guard !isEditingCommand else { return }
        isEditingCommand = true
        stop()
    }

    func endCommandEditing() {
        guard isEditingCommand else { return }
        isEditingCommand = false
        start()
    }
}
