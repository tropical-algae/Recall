import Carbon.HIToolbox
import SwiftUI

// GUI smoke test. All events stay in this process and target only its own panel.
@main @MainActor
struct SettingsChecks {
    private struct Failure: Error { let reason: String }

    static func main() {
        do { try checkSettings() }
        catch {
            print("Settings smoke test failed: \(error)")
            exit(1)
        }
    }

    private static func checkSettings() throws {
        func check(_ valid: Bool, _ reason: String) throws {
            if !valid { throw Failure(reason: reason) }
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let suite = "Recall.SettingsChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        // Closing the editor normally resumes a global shortcut. This one fails
        // validation locally, so a test never takes ownership of a user's keys.
        let invalid = HotKey(keyCode: UInt32(kVK_Escape), modifiers: 0)
        defaults.set(try JSONEncoder().encode(invalid), forKey: "hotKey")
        defaults.set(!CommandLine.arguments.contains("--no-motion"), forKey: "motionEnabled")
        let action = CommandAction.openApplication(bundleIdentifier: "app.recall.test", path: "/RecallTest.app")
        let first = Command(name: "First", sequence: [.up, .left], action: action)
        let second = Command(name: "Second", sequence: [.up, .down], action: action)
        defaults.set(try JSONEncoder().encode([first, second]), forKey: "commands.v1")
        let model = AppModel(defaults: defaults) { _ in fatalError("Unexpected launch") }

        let bounds = CGRect(x: 0, y: 0, width: 780, height: 540)
        let panel = NSPanel(contentRect: bounds, styleMask: [.titled, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        let host = NSHostingView(rootView: SettingsView(model: model))
        panel.contentView = host
        panel.setContentSize(bounds.size)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.makeKeyAndOrderFront(nil)
        defer {
            panel.orderOut(nil)
            panel.contentView = nil
            model.stop()
        }
        func settle(_ seconds: Double = 0.06) {
            RunLoop.current.run(until: Date().addingTimeInterval(seconds))
            host.layoutSubtreeIfNeeded()
        }
        func findTable(_ view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for child in view.subviews {
                if let table = findTable(child) { return table }
            }
            return nil
        }
        func click(_ point: NSPoint) {
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            }
            // AppKit can consume mouse-up synchronously inside mouseDown tracking.
            let down = mouse(.leftMouseDown)
            panel.postEvent(mouse(.leftMouseUp), atStart: true)
            panel.sendEvent(down)
            if let up = panel.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) {
                if up.window === panel { panel.sendEvent(up) }
            }
            settle(model.motionEnabled ? 0.17 : 0.06)
        }
        func key(_ code: Int, _ chars: String, repeated: Bool = false) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, characters: chars, charactersIgnoringModifiers: chars,
                    isARepeat: repeated && type == .keyDown, keyCode: UInt16(code))!
                panel.sendEvent(event)
            }
            settle(model.motionEnabled ? 0.12 : 0.06)
        }

        settle(0.18)
        guard let table = findTable(host), table.numberOfRows == 2 else { throw Failure(reason: "Missing commands table") }
        try check(panel.isKeyWindow, "Panel failed to acquire keyboard focus")
        // Only check native drag registration. Starting a system drag touches a pasteboard.
        let types = table.registeredDraggedTypes.map(\.rawValue)
        try check(!types.isEmpty, "Native list has no registered drag types")
        print("Native list drag registration: \(types)")
        let row = table.rect(ofRow: 0)
        let edit = table.convert(NSPoint(x: row.minX + 100, y: row.midY), to: nil)
        let add = NSPoint(x: bounds.maxX - 70, y: bounds.maxY - 40)
        let outside = NSPoint(x: 40, y: 60)
        click(edit)
        try check(model.isEditingCommand, "Row click did not open editor")
        key(kVK_RightArrow, "\u{f703}")
        click(NSPoint(x: bounds.midX, y: bounds.maxY - 95))
        try check(model.isEditingCommand, "Empty space on the card dismissed the editor")
        click(add)
        try check(!model.isEditingCommand && model.commands == [first, second],
                  "Backdrop did not cancel edit or let a click reach New Command")
        click(add)
        try check(model.isEditingCommand, "New command button did not open editor")
        click(outside)
        try check(!model.isEditingCommand && model.commands == [first, second], "Backdrop did not cancel creation")
        click(edit)
        try check(model.isEditingCommand, "Row could not reopen after creation")
        key(kVK_Delete, "\u{7f}")
        key(kVK_Escape, "\u{1b}")
        try check(!model.isEditingCommand && model.commands == [first, second], "Escape did not cancel edit")
        click(edit)
        try check(model.isEditingCommand, "Row could not reopen after Escape")
        model.directionKeys = .wasd
        settle()
        key(kVK_Delete, "\u{7f}")
        key(kVK_RightArrow, "\u{f703}")
        key(kVK_ANSI_D, "d")
        key(kVK_ANSI_W, "w", repeated: true)
        key(kVK_Return, "\r")
        var changed = first
        changed.sequence = [.up, .right]
        try check(!model.isEditingCommand && model.commands == [changed, second], "Keyboard edit did not save")
        let saved = try JSONDecoder().decode([Command].self, from: defaults.data(forKey: "commands.v1")!)
        try check(saved == [changed, second], "Saved result did not persist")
        print("Settings editor, backdrop dismissal, cancel, keyboard edit and persistence passed")

        for n in 0..<30 {
            let directions = Direction.allCases
            let keys = [Direction.down, directions[n / 16], directions[(n / 4) % 4], directions[n % 4]]
            try model.save(Command(name: "Row \(n)", sequence: keys, action: action))
        }
        settle(0.25)
        guard let list = findTable(host), let scroll = list.enclosingScrollView else {
            throw Failure(reason: "Missing scrollable command list")
        }
        try check(list.numberOfRows == 32 && scroll.documentVisibleRect.height < list.bounds.height,
                  "Command list should scroll")
        func geometry() -> [CGRect] {
            let viewport = scroll.documentVisibleRect
            let index = list.row(at: NSPoint(x: viewport.midX, y: viewport.midY))
            return [viewport, list.frame, list.convert(list.rect(ofRow: index), to: nil),
                    scroll.convert(scroll.bounds, to: nil)]
        }
        func checkStyle() throws {
            try check(scroll.scrollerStyle == .overlay && scroll.autohidesScrollers, "Visible scrollbar gutter")
            try check(!scroll.drawsBackground && !scroll.contentView.drawsBackground && scroll.borderType == .noBorder,
                      "Unexpected scroll background or border")
        }
        for middle in [false, true] {
            if middle {
                list.scrollRowToVisible(19)
                settle(0.2)
                try check(scroll.documentVisibleRect.minY > 100, "Scroll to middle failed")
            }
            try checkStyle()
            let before = geometry()
            let row = before[2]
            click(NSPoint(x: row.minX + 110, y: row.midY))
            try check(model.isEditingCommand, "Could not open an editor from the long list")
            try checkStyle()
            try check(before == geometry(), "Opening the editor shifted the list: \(before) vs \(geometry())")
            click(outside)
            try check(!model.isEditingCommand, "Backdrop failed to dismiss editor on long list")
            try checkStyle()
            try check(before == geometry(), "Closing the editor shifted the list")
        }
        print("32-row list scroller, viewport, row positions and widths stable at top and mid-scroll")
    }
}
