import SwiftUI
import Combine

@MainActor
final class RecallDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let model: AppModel
    private var statusItem: NSStatusItem!
    private var overlay: OverlayController?
    private var settings: NSWindow?
    private var hotKeyStatus: AnyCancellable?

    init(model: AppModel) { self.model = model }

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureEditingShortcuts()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        let mark = recallMark(size: 18, color: .black)
        mark.isTemplate = true
        item.button?.image = mark
        item.button?.setAccessibilityLabel("Recall")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        model.onTrigger = { [weak self] in self?.togglePanel(fromKeyboard: true) }
        hotKeyStatus = model.$hotKey.combineLatest(model.$hotKeyError).sink { [weak item] key, error in
            item?.button?.toolTip = error ?? "Recall  ·  \(key.display)"
            item?.button?.appearsDisabled = error != nil
        }
        model.start()
        menuNeedsUpdate(menu)
        // Close sessions on lock, sleep, or a workspace switch. Nothing polls in the background.
        let notifications = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            notifications.addObserver(self, selector: #selector(endSession), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(endSession),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    // An accessory app has no default Edit menu. Route key equivalents through
    // the native responder chain while the settings text field has focus.
    private func configureEditingShortcuts() {
        let main = NSMenu()
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = main
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
        model.sound.suspend()
        overlay?.hide()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, _ symbol: String, key: String = "") {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            entry.target = self
            menu.addItem(entry)
        }
        if model.hotKeyError != nil {
            add("快捷键不可用，请打开设置", #selector(showSettings), "exclamationmark.triangle")
        }
        if model.holdEnabled && model.activeHold() == nil {
            add("保持键不可用，暂用点按", #selector(showSettings), "exclamationmark.triangle")
        }
        let hint = model.hotKeyError == nil ? "     " + model.hotKey.display : ""
        add("呼出指令" + hint, #selector(showPanelFromMenu), "arrowkeys")
        add("设置…", #selector(showSettings), "gearshape", key: ",")
        menu.addItem(.separator())
        add("退出 Recall", #selector(quit), "power", key: "q")
    }

    @objc private func showPanelFromMenu() {
        // Wait for the menu to relinquish its own keyboard focus.
        DispatchQueue.main.async { [weak self] in self?.togglePanel() }
    }

    private func togglePanel(fromKeyboard: Bool = false) {
        guard !model.isEditingCommand, NSApp.modalWindow == nil, settings?.attachedSheet == nil else { return }
        if overlay == nil { overlay = OverlayController(model: model, panel: InputPanel()) }
        overlay?.toggle(holding: fromKeyboard ? model.activeHold() : nil)
    }

    @objc private func endSession(_ notification: Notification) {
        overlay?.hide()
        if notification.name == NSWorkspace.sessionDidResignActiveNotification ||
            notification.name == NSWorkspace.willSleepNotification ||
            notification.name == NSWorkspace.screensDidSleepNotification {
            model.sound.suspend()
        }
    }

    @objc private func showSettings() {
        overlay?.hide()
        if settings == nil {
            let rect = NSRect(x: 0, y: 0, width: 780, height: 540)
            let window = NSWindow(contentRect: rect,
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "Recall 设置"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentMinSize = NSSize(width: 720, height: 470)
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.setContentSize(rect.size)
            window.center()
            window.setFrameAutosaveName("RecallSettings")
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settings else { return }
        // Drop SwiftUI's subscriptions and controls when the menu extra is idle.
        model.endCommandEditing()
        settings = nil
        window.contentView = nil
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
