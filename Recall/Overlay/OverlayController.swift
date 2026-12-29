import AppKit

private extension NSScreen {
    var recallDisplayID: NSNumber? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    }
}

@MainActor
final class OverlayController {
    private let model: AppModel
    private let panel: InputPanel
    private let isPressed: (HoldKey) -> Bool
    let stage = OverlayStage()
    private var session = CommandSession(commands: [])
    private var rowLimit = 5
    private var invocation = UUID()
    private var deadline: DispatchWorkItem?
    private var holdWindow = HoldWindow()
    private var holdCheck: Task<Void, Never>?
    private var correction: Task<Void, Never>?
    private(set) var hud: HUDModel?
    private(set) var acceptingInput = false

    init(model: AppModel, panel: InputPanel, isPressed: @escaping (HoldKey) -> Bool = { $0.pressed }) {
        self.isPressed = isPressed
        self.model = model
        self.panel = panel
        panel.lostFocus = { [weak self] in
            guard let self, self.acceptingInput else { return }
            let id = self.invocation
            // Don't change window ordering inside AppKit's resignKey callback.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.invocation == id, self.acceptingInput,
                      !self.panel.isKeyWindow else { return }
                self.cancel()
            }
        }
    }

    func toggle(holding key: HoldKey? = nil) {
        if acceptingInput {
            if let hold = panel.hold {
                updateHold(isPressed(hold))
                return
            }
            // A global unmodified arrow/Delete is delivered as a registered hot key
            // even inside our panel. Route it back to the live sequence.
            let key = model.hotKey
            handle(key.modifiers == 0 ? PanelInput(keyCode: Int(key.keyCode), keys: panel.keys) : .cancel)
            return
        }
        hide()
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else { return }
        session = CommandSession(commands: model.commands, order: model.commandOrder)
        rowLimit = HUDLayout.rowLimit(preference: model.recentLimit, height: screen.visibleFrame.height)
        let animated = model.motionEnabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let initial = HUDSnapshot(session, limit: rowLimit)
        let hud = makeHUD(initial, animated: animated)
        self.hud = hud
        acceptingInput = !session.candidates.isEmpty
        if acceptingInput {
            // The transparent input surface is ready before the first visual frame.
            let card = OverlayStage.cardRect(visibleFrame: screen.visibleFrame, height: initial.height)
            panel.setFrame(card, display: false)
            panel.contentView = NSView(frame: CGRect(origin: .zero, size: card.size))
            panel.hold = key
            panel.holdChanged = { [weak self] in self?.updateHold($0) }
            panel.keys = model.directionKeys
            panel.receive = { [weak self] input in self?.handle(input) }
            panel.orderFrontRegardless()
            panel.makeKey()
            guard panel.isKeyWindow else { hide(); return }
        }
        stage.show(on: screen, hud: hud, dim: acceptingInput ? model.dimStrength : 0)
        if acceptingInput { model.sound.play(.open) }
        if acceptingInput, let key {
            observeHold(key)
        } else {
            setTimeout(.seconds(acceptingInput ? 5 : 2))
        }
    }

    // A registered chord can swallow the primary key-up. Check only the selected
    // key while the panel owns input, including the gap before it became key.
    private func observeHold(_ key: HoldKey) {
        updateHold(isPressed(key))
        holdCheck = Task { [weak self] in
            while !Task.isCancelled {
                let now = ContinuousClock.now
                let check = now + .milliseconds(25)
                let wake = min(check, self?.holdWindow.deadline ?? check)
                do { try await Task.sleep(until: wake, clock: .continuous) } catch { return }
                guard !Task.isCancelled, let self, self.panel.hold == key else { return }
                self.updateHold(self.isPressed(key))
            }
        }
    }

    private func updateHold(_ pressed: Bool) {
        let now = ContinuousClock.now
        guard !holdWindow.expired(at: now) else { cancel(); return }
        holdWindow.update(pressed: pressed, empty: session.input.isEmpty, at: now)
    }

    private func makeHUD(_ snapshot: HUDSnapshot, animated: Bool) -> HUDModel {
        HUDModel(snapshot: snapshot, animated: animated, transparency: model.panelTransparency,
                 footerText: model.footerText, iconStore: model.iconStore)
    }

    private func handle(_ input: PanelInput) {
        guard acceptingInput, let hud else { return }
        guard !holdWindow.expired(at: .now) else { cancel(); return }
        correction?.cancel()
        switch input {
        case .cancel:
            cancel()
            return
        case .undo:
            session.undo()
            refresh()
        case .arrow(let direction):
            switch session.press(direction) {
            case .pending:
                model.sound.play(.input(session.input.count))
                refresh()
            case .invalid:
                model.sound.play(.mistake)
                hud.snapshot.phase = .mistake(direction)
                correction = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(340))
                    if !Task.isCancelled { self?.refresh() }
                }
            case .matched(let command):
                commit(command)
                return
            case .finished: return
            }
        }
        if panel.hold == nil { setTimeout(.seconds(5)) }
    }

    private func refresh() {
        hud?.snapshot = HUDSnapshot(session, limit: rowLimit,
                                    phase: session.input.isEmpty ? .ready : .typing)
    }

    private func commit(_ command: Command) {
        let final = HUDSnapshot(session, limit: rowLimit,
                                phase: .executing, hit: command)
        hud?.snapshot = final
        let token = invocation
        let started = ContinuousClock.now
        let screenID = panel.screen?.recallDisplayID
        releaseInput()
        model.sound.play(.match)
        stage.leave(matched: true) { [weak self] in self?.hud = nil }
        // Never wait for animation completion before starting the action.
        Task { [weak self, model] in
            do {
                try await model.perform(command)
                if self?.invocation == token, started.duration(to: .now) < .seconds(2) { model.sound.play(.launched) }
            } catch {
                guard let self, self.invocation == token else { return }
                model.sound.play(.mistake)
                self.showFailure(error, for: final, on: screenID)
            }
        }
    }

    private func showFailure(_ error: Error, for snapshot: HUDSnapshot, on displayID: NSNumber?) {
        guard let screen = NSScreen.screens.first(where: { $0.recallDisplayID == displayID }) ?? NSScreen.main
        else { return }
        var failed = snapshot
        failed.phase = .failed(error.localizedDescription)
        let card = makeHUD(failed, animated: false)
        hud = card
        stage.show(on: screen, hud: card, dim: 0)
        setTimeout(.seconds(2))
    }

    private func setTimeout(_ duration: DispatchTimeInterval) {
        deadline?.cancel()
        let token = invocation
        let work = DispatchWorkItem { [weak self] in
            guard self?.invocation == token else { return }
            self?.cancel()
        }
        deadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func releaseInput() {
        acceptingInput = false
        holdCheck?.cancel()
        holdCheck = nil
        holdWindow = HoldWindow()
        panel.hold = nil
        panel.holdChanged = nil
        deadline?.cancel()
        deadline = nil
        correction?.cancel()
        correction = nil
        if panel.isVisible { panel.orderOut(nil) }
        panel.receive = nil
        panel.contentView = nil
        session = CommandSession(commands: [])
    }

    private func invalidateInvocation() {
        invocation = UUID()
        releaseInput()
        hud = nil
    }

    private func cancel() {
        if acceptingInput { model.sound.play(.close) }
        invalidateInvocation()
        stage.leave(matched: false) {}
    }

    /// Sleep, display changes, termination and explicit re-entry bypass any pending exit.
    func hide() {
        invalidateInvocation()
        stage.reset()
    }
}
