import AppKit
import Carbon.HIToolbox

enum PanelInput: Equatable {
    case arrow(Direction), undo, cancel

    init(keyCode: Int, keys: DirectionKeys = .arrowsOnly) {
        if let direction = keys.direction(keyCode) {
            self = .arrow(direction)
        } else {
            self = keyCode == kVK_Delete || keyCode == kVK_ForwardDelete ? .undo : .cancel
        }
    }
}

/// The app stays inactive. Only this temporary key window gets the arrow events.
final class InputPanel: NSPanel {
    var hold: HoldKey?
    var holdChanged: ((Bool) -> Void)?
    var keys = DirectionKeys.arrowsOnly
    var receive: ((PanelInput) -> Void)?
    var lostFocus: (() -> Void)?
    private let shortcutFlags: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
    private var rollingModifiers: NSEvent.ModifierFlags = []
    override var canBecomeKey: Bool { receive != nil }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless],
                   backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        isMovable = false
        ignoresMouseEvents = true
        level = .floating
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .transient, .ignoresCycle]
    }

    override func becomeKey() {
        super.becomeKey()
        // Fast typists may press the first arrow before releasing the summon chord.
        rollingModifiers = NSEvent.modifierFlags.intersection(shortcutFlags)
    }

    override func resignKey() {
        super.resignKey()
        lostFocus?()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged || event.type == .keyDown {
            rollingModifiers.formIntersection(event.modifierFlags)
        }
        if let hold {
            if let flag = hold.flag, event.type == .flagsChanged || event.type == .keyDown {
                let pressed = event.modifierFlags.contains(flag)
                if pressed { rollingModifiers.insert(flag) }
                holdChanged?(pressed)
            } else if hold.flag == nil, event.type == .keyUp || event.type == .keyDown,
                      Int(event.keyCode) == hold.code {
                if !event.isARepeat { holdChanged?(event.type == .keyDown) }
                return
            }
        }
        guard event.type == .keyDown, let receive else {
            super.sendEvent(event)
            return
        }
        guard !event.isARepeat else { return }
        guard event.modifierFlags.intersection(shortcutFlags).isSubset(of: rollingModifiers) else {
            receive(.cancel)
            return
        }
        receive(PanelInput(keyCode: Int(event.keyCode), keys: keys))
    }
}
