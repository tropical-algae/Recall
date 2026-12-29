// GUI integration tests with a disposable .app. All key events go straight to our own panel.
import Carbon.HIToolbox
import SwiftUI

private final class SoundRecorder: SoundPlaying {
    var cues: [SoundCue] = []
    var volume = 0.0

    func play(_ cue: SoundCue) { cues.append(cue) }
    func setVolume(_ volume: Double) { self.volume = volume }
    func suspend() {}
}

@main @MainActor
struct FlowChecks {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let suite = "Recall.Flow.\(UUID())"
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let target = Command(name: "Recall Test", sequence: [.up, .down, .right],
            action: .openApplication(bundleIdentifier: "app.recall.test-probe", path: CommandLine.arguments[1]))
        let missing = Command(name: "不存在", sequence: [.up, .down, .left],
            action: .openApplication(bundleIdentifier: "app.recall.invalid-probe", path: "/nonexistent-probe.app"))
        prefs.set(try JSONEncoder().encode([missing, target]), forKey: "commands.v1")
        let testKey = HotKey(keyCode: UInt32(kVK_F19), modifiers: UInt32(shiftKey))
        prefs.set(try JSONEncoder().encode(testKey), forKey: "hotKey")
        let sounds = SoundRecorder()
        let model = AppModel(defaults: prefs, sound: sounds)
        precondition(sounds.volume == 0.3)
        model.soundVolume = 0.71
        precondition(sounds.volume == 0.71)
        model.directionKeys = .both
        model.footerText = "测试底栏"
        model.panelTransparency = 0.42
        model.recentLimit = 1
        let panel = InputPanel()
        let overlay = OverlayController(model: model, panel: panel)
        model.onTrigger = { overlay.toggle() }
        defer { overlay.hide(); model.onTrigger = nil }
        func key(_ code: Int, repeated: Bool = false) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                        context: nil, characters: "", charactersIgnoringModifiers: "",
                                        isARepeat: repeated, keyCode: UInt16(code))!
            panel.sendEvent(event)
        }
        func spin(_ seconds: Double) {
            RunLoop.current.run(until: Date().addingTimeInterval(seconds))
        }
        model.onTrigger?()
        precondition(panel.isKeyWindow && overlay.acceptingInput && panel.isVisible)
        precondition(overlay.stage.isVisible && !overlay.stage.isExiting)
        precondition(overlay.hud?.snapshot.commands == [missing])
        precondition(overlay.hud?.footerText == "测试底栏" && overlay.hud?.transparency == 0.42)
        guard let screen = panel.screen else { fatalError("Missing screen") }
        let cardFrame = panel.frame
        precondition(cardFrame.maxX == screen.visibleFrame.maxX - 32 && cardFrame.width == 282)
        precondition(cardFrame.maxY == screen.visibleFrame.maxY - 32 && cardFrame.height == 176)
        key(kVK_UpArrow)
        key(kVK_UpArrow, repeated: true)
        precondition(overlay.hud?.snapshot.typed == 1 && overlay.hud?.snapshot.phase == .typing)
        key(kVK_RightArrow)
        precondition(overlay.hud?.snapshot.phase == .mistake(.right))
        key(kVK_ANSI_S)
        precondition(overlay.hud?.snapshot.typed == 2)
        key(kVK_Delete)
        precondition(overlay.hud?.snapshot.typed == 1)
        key(kVK_DownArrow)
        key(kVK_Escape)
        precondition(sounds.cues == [.open, .input(1), .mistake, .input(2), .input(2), .close])
        if model.motionEnabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            spin(0.06)
            let stage = app.windows.first { $0.isVisible && $0.frame == screen.frame }
            precondition(stage?.contentView?.subviews.isEmpty != false, "An early cancel flashed a pending card")
        }
        precondition(!panel.isKeyWindow && !panel.isVisible && panel.contentView == nil && overlay.hud == nil)
        spin(0.44)
        precondition(!overlay.stage.isVisible)
        model.onTrigger?()
        if overlay.hud?.animated == true {
            // Inspect only Recall's own layer tree. No external screen capture.
            let scene = app.windows.first { $0.isVisible && $0 !== panel && $0.frame == panel.screen?.frame }
            guard let scene else { fatalError("Missing passive stage") }
            precondition(scene.contentView?.subviews.isEmpty == true)
            // The keyboard is already live before the deferred card is attached.
            key(kVK_UpArrow)
            spin(0.06)
            guard let card = scene.contentView?.subviews.first, let floating = card.subviews.first else {
                fatalError("Missing delayed command card")
            }
            precondition(overlay.hud?.snapshot.typed == 1)
            precondition(!scene.canBecomeKey && scene.ignoresMouseEvents)
            let scrim = scene.contentView!.layer!.sublayers!.first!
            precondition(!(scrim is CAGradientLayer) && scrim.backgroundColor != nil)
            precondition(floating.layer?.animation(forKey: PanelMotion.animationKey) != nil)
            guard let ramp = scrim.animation(forKey: "opacity") as? CABasicAnimation,
                  let entrance = card.layer?.animation(forKey: "opacity") as? CABasicAnimation else {
                fatalError("Missing entrance animation")
            }
            precondition(ramp.duration == 0.46 && entrance.duration == 0.34)
            let alpha = card.layer?.presentation()?.opacity ?? 0
            let shade = scrim.presentation()?.opacity ?? 0
            print("Lead-in shade: \(shade), card: \(alpha)")
            spin(0.4)
            precondition((card.layer?.presentation()?.opacity ?? 0) > 0.90)
            guard let transform = floating.layer?.presentation()?.sublayerTransform else {
                fatalError("Missing presentation during idle drift")
            }
            let distance = hypot(transform.m41, transform.m42)
            print("Motion after 460ms: \(distance) pt")
            precondition(distance > 0.002)
        }
        key(kVK_Escape)
        model.onTrigger?()
        spin(0.4)
        precondition(overlay.acceptingInput && overlay.stage.isVisible, "Interrupted exit hid a newer panel")
        model.onTrigger?()
        precondition(!overlay.acceptingInput && !panel.isVisible)
        print("Rapid first key, repeat, error, undo, Escape and second trigger passed")

        sounds.cues.removeAll()
        model.onTrigger?()
        key(kVK_UpArrow)
        key(kVK_DownArrow)
        key(kVK_LeftArrow)
        spin(0.12)
        guard case .failed = overlay.hud?.snapshot.phase else { fatalError("Missing app needs feedback") }
        precondition(!panel.isKeyWindow && model.commands[0].lastUsed == nil)
        precondition(sounds.cues == [.open, .input(1), .input(2), .match, .mistake])
        sounds.cues.removeAll()
        print("Missing app failed passively without changing history")
        model.onTrigger?()
        spin(0.18)
        key(kVK_UpArrow)
        key(kVK_DownArrow)
        key(kVK_RightArrow)
        precondition(!overlay.acceptingInput && !panel.isKeyWindow)
        if model.motionEnabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(overlay.stage.isExiting && overlay.hud?.snapshot.commands == [target])
        }
        for _ in 0..<60 where model.commands[1].lastUsed == nil { spin(0.05) }
        precondition(model.commands[1].lastUsed != nil, "Real app launch failed")
        precondition(sounds.cues == [.open, .input(1), .input(2), .match, .launched])
        spin(0.44)
        precondition(!panel.isVisible && overlay.hud == nil && !overlay.stage.isVisible)
        print("Launched real test .app beyond the visible list and updated recent history")
        model.commandOrder = .manual
        model.dimStrength = 0
        model.onTrigger?()
        precondition(overlay.hud?.snapshot.commands == [missing], "Manual order lost after launch")
        precondition(!app.windows.contains { $0.isVisible && $0.frame == screen.frame })
        overlay.hide()
        try model.moveCommands(from: [1], to: 0)
        model.onTrigger?()
        precondition(overlay.hud?.snapshot.commands.first?.id == target.id)
        overlay.hide()
        try model.moveCommands(from: [0], to: 2)
        model.commandOrder = .recent
        model.dimStrength = 0.36
        print("Manual, reordered, zero-dim and recent modes passed")
        model.motionEnabled = false
        model.onTrigger?()
        precondition(overlay.hud?.animated == false && overlay.hud?.snapshot.commands.first?.id == target.id)
        let start = ProcessInfo.processInfo.systemUptime
        while overlay.acceptingInput && ProcessInfo.processInfo.systemUptime - start < 6 { spin(0.025) }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print("Timeout elapsed: \(elapsed)s, visible: \(panel.isVisible), input: \(overlay.acceptingInput), cleared: \(panel.contentView == nil)")
        precondition((4.9...5.6).contains(elapsed), "Idle dismissal timing outside tolerance")
        precondition(!overlay.acceptingInput && !panel.isVisible && panel.contentView == nil, "Teardown incomplete")
        print("Timeout, motion disabled, and panel teardown passed")

        model.onTrigger?()
        panel.orderOut(nil)
        spin(0.09)
        precondition(!overlay.acceptingInput && overlay.hud == nil)
        let delayed = AppModel(defaults: prefs, sound: sounds) { _ in
            try await Task.sleep(for: .milliseconds(320))
            throw LaunchIssue.failed
        }
        let slow = OverlayController(model: delayed, panel: panel)
        slow.toggle()
        key(kVK_UpArrow)
        key(kVK_DownArrow)
        key(kVK_RightArrow)
        spin(0.24)
        slow.hide()
        spin(0.2)
        precondition(slow.hud == nil && !panel.isVisible)
        model.remove(missing)
        model.remove(target)
        model.onTrigger?()
        precondition(!overlay.acceptingInput && !panel.isKeyWindow && panel.receive == nil)
        overlay.hide()
        print("Loss of focus, obsolete failure, and empty list passed")

        try model.save(target)
        try checkMenuAndSettings(model, app: app, spin: spin)
    }
}

private extension FlowChecks {
    static func checkMenuAndSettings(_ model: AppModel, app: NSApplication, spin: (Double) -> Void) throws {
        let delegate = RecallDelegate(model: model)
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        precondition(model.hotKeyError == nil)
        let menu = NSMenu()
        delegate.menuNeedsUpdate(menu)
        precondition(menu.items.contains { $0.title == "设置…" })
        precondition(!delegate.applicationShouldTerminateAfterLastWindowClosed(app))
        // Deliver Carbon messages to this test process only, never to another app.
        func hotKey(_ kind: Int) {
            var ref: EventRef?
            var id = EventHotKeyID(signature: 0x52434C4C, id: 1)
            precondition(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), GetCurrentEventTime(),
                                     0, &ref) == noErr)
            defer { ReleaseEvent(ref) }
            precondition(SetEventParameter(ref, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id) == noErr)
            precondition(SendEventToEventTarget(ref, GetApplicationEventTarget()) == noErr)
        }
        hotKey(kEventHotKeyPressed)
        hotKey(kEventHotKeyPressed)
        spin(0.1)
        precondition(app.windows.contains { $0 is InputPanel && $0.isKeyWindow })
        hotKey(kEventHotKeyReleased)
        hotKey(kEventHotKeyPressed)
        hotKey(kEventHotKeyReleased)
        spin(0.08)
        precondition(!app.windows.contains { $0 is InputPanel && $0.isVisible })
        print("Menu lifecycle, registered hotkey handler, hold and second press passed")
        try checkEditor(model, spin: spin)
        try checkHolding(spin: spin)
    }

    static func checkHolding(spin: (Double) -> Void) throws {
        let domain = "Recall.HoldChecks.\(UUID())"
        let prefs = UserDefaults(suiteName: domain)!
        defer { prefs.removePersistentDomain(forName: domain) }
        prefs.set(Data("[]".utf8), forKey: "commands.v1")
        var count = 0
        let model = AppModel(defaults: prefs, sound: SoundRecorder()) { _ in count += 1 }
        try model.save(Command(name: "Test", sequence: [.up, .down], action: .openApplication(bundleIdentifier: "app.recall.test", path: "")))
        model.directionKeys = .both
        let panel = InputPanel()
        var pressed = true
        let controller = OverlayController(model: model, panel: panel, isPressed: { _ in pressed })
        defer { controller.hide() }
        let space = HoldKey(code: kVK_Space)
        func send(_ code: Int, type: NSEvent.EventType = .keyDown) {
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                         context: nil, characters: "", charactersIgnoringModifiers: "",
                                         isARepeat: false, keyCode: UInt16(code))!
            panel.sendEvent(event)
        }
        controller.toggle(holding: space)
        spin(5.15)
        precondition(controller.acceptingInput)
        send(kVK_UpArrow)
        pressed = false
        send(kVK_Space, type: .keyUp)
        pressed = true
        send(kVK_Space)
        spin(0.23)
        precondition(controller.hud?.snapshot.typed == 1)
        pressed = false
        send(kVK_Space, type: .keyUp)
        send(kVK_ANSI_S)
        spin(0.1)
        precondition(!controller.acceptingInput && count == 1)
        controller.toggle(holding: space)
        spin(0.16)
        precondition(!controller.acceptingInput && panel.hold == nil && count == 1)
        pressed = true
        controller.toggle(holding: space)
        send(kVK_ANSI_W)
        pressed = false
        spin(0.28)
        precondition(!controller.acceptingInput && count == 1)
        print("Hold beyond five seconds, re-grip, grace match, empty and partial timeout passed")
    }

    static func checkEditor(_ model: AppModel, spin: (Double) -> Void) throws {
        let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 780, height: 540),
                             styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: SettingsView(model: model, page: .general))
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.setContentSize(NSSize(width: 780, height: 540))
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        spin(0.2)
        func textField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for child in view.subviews {
                if let field = textField(in: child) { return field }
            }
            return nil
        }
        guard let field = textField(in: host), window.makeFirstResponder(field) else {
            fatalError("Cannot focus footer editor")
        }
        if let scroll = field.enclosingScrollView {
            print("General form scrollbar: overlay=\(scroll.scrollerStyle == .overlay), background=\(scroll.drawsBackground)")
            precondition(scroll.scrollerStyle == .overlay && !scroll.drawsBackground)
        } else {
            print("General form is using a SwiftUI scroll container")
        }
        spin(0.1)
        guard let editor = field.currentEditor() as? NSTextView else { fatalError("No field editor") }
        // Registration should be free during editing, even for a modified global key.
        let other = GlobalHotKey {}
        try other.register(model.hotKey)
        other.unregister()
        let selectAll = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                         timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                         characters: "a", charactersIgnoringModifiers: "a",
                                         isARepeat: false, keyCode: UInt16(kVK_ANSI_A))!
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        precondition(NSApp.mainMenu?.performKeyEquivalent(with: selectAll) == true)
        precondition(editor.selectedRange().length == editor.string.utf16.count)
        let expected = "12345678901👨‍👩‍👧‍👦"
        editor.insertText(expected + "多出的字符", replacementRange: editor.selectedRange())
        spin(0.15)
        precondition(model.footerText == expected && editor.string == expected)
        window.orderOut(nil)
        spin(0.12)
        precondition(model.hotKeyError == nil)
        precondition((try? other.register(model.hotKey)) == nil,
                     "Global shortcut was not restored on loss of focus")
        print("Settings focus, Select All, Unicode input limit and global shortcut restoration passed")
    }
}
