import AppKit
import Carbon.HIToolbox

struct HoldKey: Codable, Hashable {
    let code: Int

    static let modifiers: [(code: Int, carbon: Int, flag: NSEvent.ModifierFlags, name: String)] = [
        (kVK_Control, controlKey, .control, "⌃ Control"), (kVK_Option, optionKey, .option, "⌥ Option"),
        (kVK_Shift, shiftKey, .shift, "⇧ Shift"), (kVK_Command, cmdKey, .command, "⌘ Command")
    ]

    private var modifier: (code: Int, carbon: Int, flag: NSEvent.ModifierFlags, name: String)? {
        Self.modifiers.first { $0.code == code }
    }

    var flag: NSEvent.ModifierFlags? { modifier?.flag }
    var bits: UInt32 { UInt32(modifier?.carbon ?? 0) }
    var label: String { modifier?.name ?? HotKey(keyCode: UInt32(code), modifiers: 0).display }

    var pressed: Bool {
        if let flag { return NSEvent.modifierFlags.contains(flag) }
        return CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(code))
    }
}

extension HotKey {
    var members: [HoldKey] {
        [HoldKey(code: Int(keyCode))] + HoldKey.modifiers.compactMap {
            modifiers & UInt32($0.carbon) != 0 ? HoldKey(code: $0.code) : nil
        }
    }
}

struct HoldRisk {
    let key: HoldKey
    let arrows: String?
    let letters: String?
    private let arrowHint: String?
    private let letterHint: String?
    let incomplete: Bool

    init(key: HoldKey, chord: HotKey, reserved: [HotKey]?) {
        self.key = key
        incomplete = reserved == nil
        func issue(_ codes: [Int: Direction], bits: UInt32) -> String? {
            for code in codes.keys.sorted() {
                let shortcut = HotKey(keyCode: UInt32(code), modifiers: bits)
                if bits == key.bits && code == key.code { return "按住 \(key.label) 时无法重复输入该键" }
                // Symbolic shortcuts also include context-specific bare arrows with
                // only the implicit Fn bit. They are not global modifier chords.
                if shortcut == chord || (bits != 0 && reserved?.contains(shortcut) == true) ||
                    (bits == cmdKey && [kVK_ANSI_A, kVK_ANSI_W, kVK_ANSI_S].contains(code)) ||
                    (reserved == nil && bits == controlKey && DirectionKeys.arrows[code] != nil) {
                    return "\(shortcut.display) 可能被截获"
                }
            }
            return nil
        }
        arrows = issue(DirectionKeys.arrows, bits: key.bits)
        letters = issue(DirectionKeys.letters, bits: key.bits)
        let extra = chord.modifiers & ~key.bits
        func hint(_ codes: [Int: Direction]) -> String? {
            // Other chord members can be released in any order.
            var remaining = extra
            while remaining != 0 {
                if let problem = issue(codes, bits: remaining | key.bits) {
                    let modifier = HoldKey.modifiers.first { UInt32($0.carbon) & remaining != 0 }
                    return problem + "，请先松开 " + (modifier?.name ?? "其他修饰键")
                }
                remaining = (remaining - 1) & extra
            }
            return nil
        }
        arrowHint = hint(DirectionKeys.arrows)
        letterHint = hint(DirectionKeys.letters)
    }

    func transient(_ keys: DirectionKeys) -> String? {
        if keys != .wasd, let arrowHint { return arrowHint }
        return keys == .arrowsOnly ? nil : letterHint
    }

    func usable(_ keys: DirectionKeys) -> Bool {
        (keys != .wasd && arrows == nil) || (keys != .arrowsOnly && letters == nil)
    }

    func compatible(_ keys: DirectionKeys) -> Bool {
        (keys == .wasd || arrows == nil) && (keys == .arrowsOnly || letters == nil)
    }

    var warning: String? {
        if arrows != nil && letters != nil { return "两组输入均可能冲突，不可用" }
        if arrows != nil { return "仅 WASD 可完整使用，方向键可能冲突" }
        if letters != nil { return "仅方向键可完整使用，WASD 可能冲突" }
        return nil
    }
}

struct HoldWindow {
    private(set) var deadline: ContinuousClock.Instant?

    mutating func update(pressed: Bool, empty: Bool, at now: ContinuousClock.Instant) {
        if pressed {
            deadline = nil
        } else if deadline == nil {
            deadline = now + .milliseconds(empty ? 80 : 180)
        }
    }

    func expired(at now: ContinuousClock.Instant) -> Bool {
        if let deadline { return now >= deadline }
        return false
    }
}
