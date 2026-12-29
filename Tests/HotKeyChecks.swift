import Carbon.HIToolbox
import SwiftUI

// Construct local event values only. No application, event posting or shortcut registration.
@main @MainActor
enum HotKeyChecks {
    private static func key(_ code: Int, _ flags: NSEvent.ModifierFlags = [], repeated: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                         isARepeat: repeated, keyCode: UInt16(code))!
    }

    static func checkHold() {
        let chord = HotKey.defaultValue
        let space = HoldKey(code: kVK_Space)
        let control = HoldKey(code: kVK_Control)
        let arrow = HotKey(keyCode: UInt32(kVK_UpArrow), modifiers: UInt32(controlKey))
        let w = HotKey(keyCode: UInt32(kVK_ANSI_W), modifiers: UInt32(controlKey))
        precondition(chord.members.first == space && chord.members.contains(control))
        let plain = HotKey(keyCode: UInt32(kVK_LeftArrow), modifiers: 0)
        let defaults = HoldRisk(key: space, chord: chord, reserved: [plain, arrow])
        precondition(defaults.compatible(.arrowsOnly) && defaults.transient(.both) != nil)
        precondition(defaults.transient(.wasd) == nil)
        let combo = HotKey(keyCode: UInt32(kVK_UpArrow), modifiers: UInt32(controlKey | shiftKey))
        precondition(HoldRisk(key: space, chord: chord, reserved: [combo]).transient(.arrowsOnly) != nil)
        for reserved in [[], [arrow], [w], [arrow, w]] {
            let risk = HoldRisk(key: control, chord: chord, reserved: reserved)
            precondition(risk.usable(.arrowsOnly) == !reserved.contains(arrow))
            precondition(risk.usable(.wasd) == !reserved.contains(w))
            precondition(risk.usable(.both) == (reserved.count < 2))
            precondition(HoldRisk(key: space, chord: chord, reserved: reserved).usable(.both))
        }
        precondition(!HoldRisk(key: HoldKey(code: kVK_ANSI_W), chord: w, reserved: []).usable(.wasd))
        let start = ContinuousClock.now
        var hold = HoldWindow()
        hold.update(pressed: false, empty: true, at: start)
        precondition(!hold.expired(at: start + .milliseconds(79)))
        precondition(hold.expired(at: start + .milliseconds(80)))
        hold = HoldWindow()
        hold.update(pressed: false, empty: false, at: start)
        hold.update(pressed: false, empty: false, at: start + .milliseconds(100))
        precondition(hold.expired(at: start + .milliseconds(180)))
        hold.update(pressed: true, empty: false, at: start + .milliseconds(179))
        precondition(!hold.expired(at: start + .seconds(12)))
    }

    static func main() throws {
        checkHold()
        let cases: [(NSEvent.ModifierFlags, Int)] = [
            ([], 0), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey), (.control, controlKey),
            ([.shift, .option], shiftKey | optionKey),
            ([.control, .command, .option, .shift], controlKey | cmdKey | optionKey | shiftKey)
        ]
        for (flags, bits) in cases {
            let shortcut = try HotKey.from(key(kVK_ANSI_K, flags))
            precondition(shortcut.modifiers == UInt32(bits))
            let decoded = try JSONDecoder().decode(HotKey.self, from: JSONEncoder().encode(shortcut))
            precondition(decoded == shortcut && !shortcut.display.isEmpty)
        }
        let keys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                    kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (index, code) in keys.enumerated() {
            let fn = try HotKey.from(key(code, .function))
            precondition(fn.display == "F\(index + 1)" && fn.modifiers == 0 && fn.confirmationMessage == nil)
        }
        for code in [kVK_ANSI_Semicolon, kVK_ANSI_Minus, kVK_ANSI_Slash, kVK_ANSI_Grave, kVK_ANSI_Keypad8,
                     kVK_Space, kVK_Delete, kVK_ForwardDelete, kVK_Return, kVK_Tab,
                     kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_UpArrow, kVK_DownArrow, kVK_LeftArrow, kVK_RightArrow] {
            let plain = try HotKey.from(key(code))
            precondition(!plain.display.isEmpty && plain.confirmationMessage != nil)
        }
        let arrow = try HotKey.from(key(kVK_UpArrow, [.numericPad, .function, .option]))
        precondition(arrow.display == "⌥↑")
        precondition((try? HotKey.from(key(kVK_ANSI_A, .function))) == nil)
        for flags: NSEvent.ModifierFlags in [.option, [.shift, .option]] {
            let option = try HotKey.from(key(kVK_ANSI_G, flags))
            for minor in 0...2 {
                let version = OperatingSystemVersion(majorVersion: 15, minorVersion: minor, patchVersion: 0)
                let message = option.registrationIssue(OSStatus(eventInternalErr), system: version)
                precondition(message.contains("仅用 ⌥") == (minor < 2) && message.contains("-9868"))
            }
            precondition(option.registrationIssue(OSStatus(eventHotKeyExistsErr)).contains("已被占用"))
        }
        for (code, bits) in [(kVK_Escape, 0), (kVK_Option, 0), (kVK_ANSI_Q, cmdKey | controlKey),
                             (kVK_Tab, cmdKey), (kVK_ANSI_A, 1 << 29)] {
            let invalid = HotKey(keyCode: UInt32(code), modifiers: UInt32(bits))
            precondition((try? invalid.validate()) == nil)
        }

        let recorder = HotKeyCapture()
        var saved: [HotKey] = []
        func save(_ candidate: HotKey) { saved.append(candidate) }
        recorder.receive(key(kVK_Escape), onChange: save)
        recorder.receive(key(kVK_ANSI_G, repeated: true), onChange: save)
        precondition(saved.isEmpty && recorder.pending == nil)
        for event in [key(kVK_ANSI_G), key(kVK_ANSI_G, .shift), key(kVK_ANSI_G, .option),
                      key(kVK_ANSI_G, [.option, .shift]), key(kVK_ANSI_C, .command)] {
            recorder.receive(event, onChange: save)
            let expected = try HotKey.from(event)
            precondition(recorder.pending == expected && recorder.issue == nil && saved.isEmpty)
            recorder.dismissConfirmation()
            precondition(saved.isEmpty && recorder.pending == nil)
        }
        recorder.receive(key(kVK_ANSI_G), onChange: save)
        recorder.confirm(recorder.pending!, onChange: save)
        precondition(saved.count == 1 && saved[0].modifiers == 0 && recorder.pending == nil)
        recorder.receive(key(kVK_F19, .function), onChange: save)
        precondition(saved.count == 2 && saved.last?.display == "F19")
        recorder.receive(key(kVK_F19, .function)) { _ in
            throw NSError(domain: "Recall.HotKeyChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: "已被占用"])
        }
        precondition(saved.count == 2 && recorder.issue == "已被占用")
        print("Recall shortcut parsing, warnings, cancellation, confirmation and registration failure checks passed")
    }
}
