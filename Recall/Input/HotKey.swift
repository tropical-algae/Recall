import Carbon.HIToolbox
import SwiftUI

struct HotKey: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon modifier bits, not NSEvent.ModifierFlags

    static let defaultValue = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | shiftKey))

    private static let flags: [(NSEvent.ModifierFlags, UInt32, String)] = [
        (.control, UInt32(controlKey), "⌃"), (.option, UInt32(optionKey), "⌥"),
        (.shift, UInt32(shiftKey), "⇧"), (.command, UInt32(cmdKey), "⌘")
    ]

    static func from(_ event: NSEvent) throws -> HotKey {
        let bits = flags.reduce(UInt32(0)) { result, flag in
            event.modifierFlags.contains(flag.0) ? result | flag.1 : result
        }
        let key = HotKey(keyCode: UInt32(event.keyCode), modifiers: bits)
        // macOS synthesizes .function for navigation and function keys. Never
        // silently turn a physical Fn + letter into a global bare letter.
        if event.modifierFlags.contains(.function) && !key.hasImplicitFn {
            throw HotKeyError("Fn 不能单独作为修饰键，请直接按主键或选用其他修饰键。")
        }
        return key
    }

    var display: String {
        let symbols = Self.flags.compactMap { modifiers & $0.1 == 0 ? nil : $0.2 }.joined()
        return symbols + (keyLabel ?? "?")
    }

    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ]
    private static let navigationKeys = [
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
        kVK_Help: "Help", kVK_ForwardDelete: "⌦"
    ]
    private static let otherKeys = [
        kVK_Space: "Space", kVK_Tab: "Tab", kVK_Return: "Return", kVK_Delete: "⌫",
        kVK_ANSI_Keypad0: "Num 0", kVK_ANSI_Keypad1: "Num 1", kVK_ANSI_Keypad2: "Num 2",
        kVK_ANSI_Keypad3: "Num 3", kVK_ANSI_Keypad4: "Num 4", kVK_ANSI_Keypad5: "Num 5",
        kVK_ANSI_Keypad6: "Num 6", kVK_ANSI_Keypad7: "Num 7", kVK_ANSI_Keypad8: "Num 8",
        kVK_ANSI_Keypad9: "Num 9", kVK_ANSI_KeypadDecimal: "Num .", kVK_ANSI_KeypadPlus: "Num +",
        kVK_ANSI_KeypadMinus: "Num −", kVK_ANSI_KeypadMultiply: "Num ×", kVK_ANSI_KeypadDivide: "Num ÷",
        kVK_ANSI_KeypadEquals: "Num =", kVK_ANSI_KeypadEnter: "Num ↵", kVK_ANSI_KeypadClear: "Clear"
    ]

    private var isFunctionKey: Bool { Self.functionKeys.contains(Int(keyCode)) }
    private var hasImplicitFn: Bool { isFunctionKey || Self.navigationKeys[Int(keyCode)] != nil }

    private var keyLabel: String? {
        let code = Int(keyCode)
        if let name = Self.navigationKeys[code] ?? Self.otherKeys[code] { return name }
        if let index = Self.functionKeys.firstIndex(of: code) { return "F\(index + 1)" }
        // Translate the physical key using the active keyboard layout, ignoring the chord.
        guard keyCode <= kVK_ANSI_Grave,
              let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKey: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                    &deadKey, chars.count, &length, &chars)
        guard status == noErr, length > 0 else { return nil }
        let label = String(decoding: chars.prefix(length), as: UTF16.self)
        return label.rangeOfCharacter(from: .controlCharacters) == nil ? label.uppercased() : nil
    }

    var confirmationMessage: String? {
        guard !isFunctionKey else { return nil }
        if modifiers == 0 {
            return "Recall 运行时，单按 \(display) 会呼出指令窗。其他应用可能无法用这个键输入文字或执行原来的操作。"
        }
        if modifiers & UInt32(cmdKey | controlKey) == 0 {
            return "在其他应用中，\(display) 也会呼出指令窗，可能影响字符输入、选取或导航。"
        }
        if modifiers == controlKey || modifiers & UInt32(cmdKey) != 0 {
            return "其他应用可能已将 \(display) 用作快捷键。设为全局快捷键后，原有操作可能失效。"
        }
        return nil
    }

    @MainActor func validate() throws {
        guard modifiers & ~Self.flags.reduce(UInt32(0), { $0 | $1.1 }) == 0, keyLabel != nil else {
            throw HotKeyError("请选择一个主键。支持单键和组合键，Esc 用于取消。")
        }
        let voiceOverKeys = UInt32(controlKey | optionKey)
        if modifiers & voiceOverKeys == voiceOverKeys && NSWorkspace.shared.isVoiceOverEnabled {
            throw HotKeyError("旁白正在使用 ⌃⌥，请选择其他快捷键。")
        }
        let lockOrLogOut = keyCode == kVK_ANSI_Q &&
            [controlKey | cmdKey, shiftKey | cmdKey, shiftKey | cmdKey | optionKey].contains(Int(modifiers))
        let appSwitcher = keyCode == kVK_Tab && modifiers & UInt32(cmdKey) != 0
        if lockOrLogOut || appSwitcher || reservedBySystem {
            throw HotKeyError("\(display) 已由 macOS 使用，请换一个快捷键。")
        }
    }

    func registrationIssue(_ status: OSStatus,
                           system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        if status == eventHotKeyExistsErr {
            return "\(display) 已被占用，请换一个快捷键。"
        }
        // macOS 15.0–15.1 can reject Option / Option-Shift with eventInternalErr.
        // Always try registration first; the restriction depends on the runtime.
        if status == eventInternalErr, system.majorVersion == 15, system.minorVersion < 2,
           modifiers == optionKey || modifiers == (optionKey | shiftKey) {
            return "macOS 15.\(system.minorVersion) 拒绝注册 \(display)（\(status)）。此版本可能限制仅用 ⌥ 或 ⇧⌥ 的组合，请尝试其他快捷键。"
        }
        return "macOS 未允许注册 \(display)（\(status)）。请换一个键或添加修饰键。"
    }

    @MainActor static func systemShortcuts() -> [HotKey]? {
        var shortcuts: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&shortcuts) == noErr,
              let entries = shortcuts?.takeRetainedValue() as? [[String: NSNumber]] else { return nil }
        return entries.compactMap { entry in
            guard entry[kHISymbolicHotKeyEnabled as String]?.boolValue == true,
                  let code = entry[kHISymbolicHotKeyCode as String]?.uint32Value,
                  let bits = entry[kHISymbolicHotKeyModifiers as String]?.uint32Value else { return nil }
            var shortcut = HotKey(keyCode: code, modifiers: bits)
            if shortcut.hasImplicitFn { shortcut.modifiers &= ~UInt32(kEventKeyModifierFnMask) }
            return shortcut
        }
    }

    @MainActor private var reservedBySystem: Bool {
        guard let shortcuts = Self.systemShortcuts() else {
            if keyCode == kVK_Space {
                return [cmdKey, controlKey, controlKey | cmdKey, controlKey | optionKey, cmdKey | optionKey].contains(Int(modifiers))
            }
            return modifiers == (shiftKey | cmdKey) &&
                [kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6].contains(Int(keyCode))
        }
        return shortcuts.contains(self)
    }
}

private struct HotKeyError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

@MainActor
final class GlobalHotKey {
    // A shortcut only becomes current once Carbon accepts the replacement.
    private struct Registration {
        let key: HotKey
        let id: UInt32
        let reference: EventHotKeyRef
    }

    private static let signature: OSType = 0x52434C4C // RCLL
    private static var nextID: UInt32 = 0
    private var handler: EventHandlerRef?
    private var registration: Registration?
    private var held = false
    private let onPress: () -> Void

    init(onPress: @escaping () -> Void) {
        self.onPress = onPress
    }

    func register(_ hotKey: HotKey) throws {
        guard registration?.key != hotKey else { return }
        try hotKey.validate()
        if handler == nil { try installHandler() }

        // Keep the old registration alive until the replacement succeeds.
        Self.nextID &+= 1
        let id = EventHotKeyID(signature: Self.signature, id: Self.nextID)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(hotKey.keyCode, hotKey.modifiers, id, GetApplicationEventTarget(),
                                         OptionBits(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else {
            let retained = registration == nil ? "" : "原快捷键仍然有效。"
            throw HotKeyError(hotKey.registrationIssue(status) + retained)
        }
        if let previous = registration, UnregisterEventHotKey(previous.reference) != noErr {
            UnregisterEventHotKey(ref)
            throw HotKeyError("无法替换原快捷键，请稍后再试。")
        }
        registration = Registration(key: hotKey, id: id.id, reference: ref)
        held = false
    }

    private func installHandler() throws {
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue()
            return MainActor.assumeIsolated { owner.handle(event) }
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { throw HotKeyError("无法启用全局快捷键，请重新打开应用。") }
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                       EventParamType(typeEventHotKeyID), nil,
                                       MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard status == noErr, id.signature == Self.signature, id.id == registration?.id
        else { return OSStatus(eventNotHandledErr) }
        if GetEventKind(event) == kEventHotKeyReleased {
            held = false
        } else if !held {
            held = true
            // Recording the existing shortcut should not toggle the overlay.
            if let recorder = HotKeyCapture.active { recorder.stop() }
            else { onPress() }
        }
        return noErr
    }

    func unregister() {
        if let registration { UnregisterEventHotKey(registration.reference) }
        if let handler { RemoveEventHandler(handler) }
        registration = nil
        handler = nil
        held = false
    }

    deinit {
        if let registration { UnregisterEventHotKey(registration.reference) }
        if let handler { RemoveEventHandler(handler) }
    }
}

// This short-lived monitor only sees events destined for Recall's own settings window.
@MainActor
final class HotKeyCapture: ObservableObject {
    static weak var active: HotKeyCapture?
    @Published private(set) var recording = false
    @Published private(set) var issue: String?
    @Published private(set) var pending: HotKey?
    private var monitor: Any?

    func start(onChange: @escaping (HotKey) throws -> Void) {
        guard let window = NSApp.keyWindow else { return }
        Self.active?.stop()
        Self.active = self
        recording = true
        issue = nil
        pending = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) {
            [weak self, weak window] event in
            guard let self else { return event }
            guard event.type == .keyDown, let window, window.isKeyWindow, event.window === window else {
                self.stop()
                return event
            }
            self.receive(event, onChange: onChange)
            return nil
        }
    }

    func receive(_ event: NSEvent, onChange: (HotKey) throws -> Void) {
        guard !event.isARepeat else { return }
        stop()
        issue = nil
        pending = nil
        guard event.keyCode != kVK_Escape else { return }
        do {
            let candidate = try HotKey.from(event)
            try candidate.validate()
            if candidate.confirmationMessage != nil {
                pending = candidate
            } else {
                try onChange(candidate)
            }
        } catch {
            issue = error.localizedDescription
        }
    }

    func dismissConfirmation() { pending = nil }

    func confirm(_ candidate: HotKey, onChange: (HotKey) throws -> Void) {
        pending = nil
        do { try onChange(candidate) }
        catch { issue = error.localizedDescription }
    }

    func stop() {
        guard recording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        Self.active = nil
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}

@MainActor
struct HotKeyRecorder: View {
    let value: HotKey
    let onChange: (HotKey) throws -> Void
    @StateObject private var capture = HotKeyCapture()

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            Button {
                capture.start(onChange: onChange)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: capture.recording ? "keyboard" : "keyboard.badge.ellipsis")
                    Text(capture.recording ? "按单键或组合键 · Esc 取消" : value.display)
                        .font(.system(size: 13, weight: .medium))
                }
                .frame(minWidth: 110)
            }
            .controlSize(.large)
            .accessibilityLabel("录制呼出快捷键")
            .accessibilityValue(capture.recording ? "正在录制" : value.display)
            .help("点击后按下一个键，可搭配 ⌘、⌥、⌃、⇧。按 Esc 取消。")
            if let issue = capture.issue {
                Text(issue)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 220, alignment: .trailing)
            } else if capture.recording || (value.modifiers == 0 && value.confirmationMessage != nil) {
                Text("全局单键可能影响其他应用的正常输入。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .alert("将 \(capture.pending?.display ?? "") 设为全局快捷键？", isPresented: Binding(
            get: { capture.pending != nil },
            set: { if !$0 { capture.dismissConfirmation() } }
        ), presenting: capture.pending) { candidate in
            Button("取消", role: .cancel) { capture.dismissConfirmation() }
            Button("仍要使用", role: .destructive) { capture.confirm(candidate, onChange: onChange) }
        } message: { candidate in
            Text(candidate.confirmationMessage ?? "")
        }
        .onDisappear {
            capture.stop()
            capture.dismissConfirmation()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            capture.stop()
        }
    }
}
