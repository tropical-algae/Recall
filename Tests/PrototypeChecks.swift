import SwiftUI
import Carbon.HIToolbox

@main
struct PrototypeChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        for (key, direction) in DirectionKeys.letters {
            precondition(PanelInput(keyCode: key) == .cancel)
            precondition(PanelInput(keyCode: key, keys: .wasd) == .arrow(direction))
            precondition(PanelInput(keyCode: key, keys: .both) == .arrow(direction))
        }
        for (key, direction) in DirectionKeys.arrows {
            precondition(PanelInput(keyCode: key, keys: .wasd) == .cancel)
            precondition(PanelInput(keyCode: key, keys: .both) == .arrow(direction))
        }
        let panel = InputPanel()
        precondition(!panel.canBecomeKey && !panel.canBecomeMain && panel.ignoresMouseEvents)
        precondition(panel.styleMask.contains(.nonactivatingPanel))
        var inputs: [PanelInput] = []
        panel.receive = { inputs.append($0) }
        precondition(panel.canBecomeKey)
        for (code, repeatEvent) in [(kVK_UpArrow, false), (kVK_UpArrow, true), (kVK_DownArrow, false),
                                   (kVK_LeftArrow, false), (kVK_RightArrow, false), (kVK_Delete, false), (kVK_Escape, false)] {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                         timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                         characters: "", charactersIgnoringModifiers: "",
                                         isARepeat: repeatEvent, keyCode: UInt16(code))!
            panel.sendEvent(event)
        }
        precondition(inputs == [.arrow(.up), .arrow(.down), .arrow(.left), .arrow(.right), .undo, .cancel])
        panel.receive = nil
        precondition(!panel.canBecomeKey)
        checkIdlePath()
        checkAnimation()
        print("Panel input, closed Bézier path and Core Animation lifecycle checks passed")
    }

    static func checkIdlePath() {
        var destinations = Set<Double>()
        for seed in 0..<32 {
            let drift = Drift(seed: UInt64(seed))
            precondition(drift.offset(at: 0) == .zero && drift.offset(at: Drift.duration) == .zero)
            precondition(drift.offset(at: -1) == .zero && drift.offset(at: .infinity) == .zero)
            var last = CGPoint.zero
            var previousVelocity = CGPoint.zero
            var travel = 0.0
            var peak = 0.0
            for frame in 1...Int(120 * Drift.duration) + 1 {
                let t = Double(frame) / 120
                let p = drift.offset(at: t)
                if t <= 5 { peak = max(peak, hypot(p.x, p.y)) }
                precondition(hypot(p.x, p.y) < 4)
                let dx = p.x - last.x, dy = p.y - last.y
                if t <= 5 { travel += hypot(dx, dy) }
                let v = CGPoint(x: dx * 120, y: dy * 120)
                precondition(hypot(v.x, v.y) < 3)
                // Include all knots and the wrap back to the initial position.
                precondition(hypot(v.x - previousVelocity.x, v.y - previousVelocity.y) < 0.06)
                previousVelocity = v
                last = p
            }
            precondition(peak >= 3.6 && travel > 7, "A five-second session must visibly drift")
            // Check that the compositor's linear interpolation stays within 0.01 pt
            // of the original Bézier curve despite the smaller keyframe array.
            let dt = Drift.duration / Double(Drift.intervals)
            for interval in 0..<Drift.intervals {
                let start = dt * Double(interval)
                let a = drift.offset(at: start), b = drift.offset(at: start + dt)
                let middle = drift.offset(at: start + dt / 2)
                precondition(hypot((a.x + b.x) / 2 - middle.x, (a.y + b.y) / 2 - middle.y) < 0.01)
            }
            let p = drift.offset(at: 5)
            precondition(p == Drift(seed: UInt64(seed)).offset(at: 5))
            precondition(p == drift.offset(at: Drift.duration + 5))
            destinations.insert(p.x)
        }
        precondition(destinations.count == 32)
    }

    @MainActor static func checkAnimation() {
        let motion = PanelMotion()
        let first = NSView(), second = NSView()
        first.wantsLayer = true
        second.wantsLayer = true
        let key = PanelMotion.animationKey
        motion.start(on: first)
        let layer = first.layer!
        guard let animation = layer.animation(forKey: key) as? CAKeyframeAnimation,
              let values = animation.values as? [NSValue] else { preconditionFailure("Missing drift animation") }
        precondition(animation.keyPath == "sublayerTransform")
        precondition(animation.duration == Drift.duration && animation.repeatCount > 1_000)
        precondition(animation.calculationMode == .linear && values.count == Drift.intervals + 1)
        precondition(values.count < 150)
        precondition(CATransform3DIsIdentity(values.first!.caTransform3DValue))
        precondition(CATransform3DIsIdentity(values.last!.caTransform3DValue))
        var peak = 0.0
        for value in values {
            let t = value.caTransform3DValue
            precondition(CATransform3DEqualToTransform(t, CATransform3DMakeTranslation(t.m41, t.m42, 0)))
            peak = max(peak, hypot(t.m41, t.m42))
        }
        precondition(peak >= 3.6 && peak < 4)
        precondition(CATransform3DIsIdentity(layer.sublayerTransform))
        motion.start(on: second)
        precondition(layer.animation(forKey: key) == nil)
        precondition(second.layer?.animation(forKey: key) != nil)
        motion.stop()
        motion.stop()
        precondition(second.layer?.animation(forKey: key) == nil)
        precondition(CATransform3DIsIdentity(second.layer!.sublayerTransform))
    }
}
