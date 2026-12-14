import AppKit
import GameController

/// Collects keyboard (via a local NSEvent monitor) and gamepad (GameController framework) input.
/// Polled by the host once per fixed tick.
public final class InputManager {
    public let accumulator = InputAccumulator()
    private var monitor: Any?
    private var connectObservers: [NSObjectProtocol] = []
    public private(set) var controllerNames: [String] = []
    /// When true, mapped keys are swallowed so AppKit doesn't beep.
    public var captureKeys = true
    /// Raw key-down hook used for text-style menus (returns true if handled).
    public var onKeyDown: ((NSEvent) -> Bool)?

    public init() {}

    deinit { stop() }

    /// Current keyboard bindings (remappable in Settings).
    public var bindings = KeyBindings.defaults

    /// While set, the next key-down is delivered here instead of to the game (key remapping UI).
    /// Works even inside the Settings sheet. Escape cancels (delivers nil).
    public var captureNextKey: ((UInt16?) -> Void)?

    public static func button(forKeyCode code: UInt16) -> Button? {
        KeyBindings.defaults.button(forKeyCode: code)
    }

    public func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown, let capture = self.captureNextKey {
                if event.modifierFlags.contains(.command) { return event }
                self.captureNextKey = nil
                capture(event.keyCode == 53 ? nil : event.keyCode)
                return nil
            }
            let mapped = self.bindings.button(forKeyCode: event.keyCode)
            // Key-ups always release (even with Command held) so nothing sticks.
            if event.type == .keyUp, let b = mapped { self.accumulator.setKeyboard(b, down: false) }
            // Leave Command shortcuts (Cmd+F, Cmd+Q, Cmd+,) to the menu bar.
            if event.modifierFlags.contains(.command) { return event }
            // Sheets, dialogs, panels and text fields get normal keyboard handling.
            if let w = event.window, w.sheetParent != nil || w is NSPanel || w.isSheet || NSApp.modalWindow != nil { return event }
            if !(event.window?.attachedSheet == nil) { return event }
            if let responder = event.window?.firstResponder, responder is NSTextView { return event }
            if event.type == .keyDown, let hook = self.onKeyDown, hook(event) { return nil }
            if event.type == .keyDown && !event.isARepeat,
               let ch = event.charactersIgnoringModifiers?.uppercased().first,
               ch.isLetter || ch.isNumber || ch == " " || ch == "." {
                self.accumulator.typeCharacter(ch)
            }
            guard let b = mapped else { return event }
            if event.type == .keyDown && !event.isARepeat { self.accumulator.setKeyboard(b, down: true) }
            return self.captureKeys ? nil : event
        }
        let nc = NotificationCenter.default
        connectObservers.append(nc.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
            self?.refreshControllers()
        })
        connectObservers.append(nc.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            self?.refreshControllers()
            self?.accumulator.setPad([])
        })
        // Window lost focus: drop held keys so nothing sticks.
        connectObservers.append(nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.accumulator.releaseAll()
        })
        GCController.startWirelessControllerDiscovery(completionHandler: nil)
        refreshControllers()
    }

    public func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        connectObservers.forEach { NotificationCenter.default.removeObserver($0) }
        connectObservers.removeAll()
    }

    private func refreshControllers() {
        controllerNames = GCController.controllers().map { $0.vendorName ?? "Controller" }
    }

    /// Stick direction with hysteresis: engage above 0.6, hold until below 0.35, and only switch
    /// axis when the other axis clearly dominates. Prevents jitter from generating repeat presses.
    private var stickDir: Button? = nil

    static func resolveStick(x: Float, y: Float, current: Button?) -> Button? {
        let engage: Float = 0.6, release: Float = 0.35, margin: Float = 0.2
        func dir(_ x: Float, _ y: Float) -> Button { abs(x) >= abs(y) ? (x > 0 ? .right : .left) : (y > 0 ? .up : .down) }
        if let cur = current {
            let along: Float
            switch cur {
            case .left: along = -x
            case .right: along = x
            case .up: along = y
            default: along = -y
            }
            if along < release { return max(abs(x), abs(y)) >= engage ? dir(x, y) : nil }
            let cand = dir(x, y)
            if cand != cur {
                let candMag = (cand == .left || cand == .right) ? abs(x) : abs(y)
                if candMag >= engage && candMag > along + margin { return cand }
            }
            return cur
        }
        return max(abs(x), abs(y)) >= engage ? dir(x, y) : nil
    }

    /// Read every connected gamepad into the accumulator. Call once per tick before `nextFrame()`.
    public func pollControllers() {
        var held: Set<Button> = []
        var stickX: Float = 0, stickY: Float = 0
        for c in GCController.controllers() {
            if let g = c.extendedGamepad {
                let dx = g.dpad.xAxis.value, dy = g.dpad.yAxis.value
                let sx = g.leftThumbstick.xAxis.value, sy = g.leftThumbstick.yAxis.value
                let x = abs(dx) > abs(sx) ? dx : sx
                let y = abs(dy) > abs(sy) ? dy : sy
                if abs(x) > abs(stickX) { stickX = x }
                if abs(y) > abs(stickY) { stickY = y }
                if g.buttonA.isPressed { held.insert(.start) }
                if g.buttonB.isPressed { held.insert(.back) }
                if g.buttonX.isPressed { held.insert(.action) }
                if g.buttonY.isPressed { held.insert(.coin) }
                if g.buttonMenu.isPressed { held.insert(.pause) }
                if g.buttonOptions?.isPressed == true { held.insert(.back) }
            } else if let m = c.microGamepad {
                let x = m.dpad.xAxis.value, y = m.dpad.yAxis.value
                if abs(x) > abs(stickX) { stickX = x }
                if abs(y) > abs(stickY) { stickY = y }
                if m.buttonA.isPressed { held.insert(.start) }
                if m.buttonX.isPressed { held.insert(.pause) }
            }
        }
        stickDir = InputManager.resolveStick(x: stickX, y: stickY, current: stickDir)
        if let d = stickDir { held.insert(d) }
        accumulator.setPad(held)
    }

    public func nextFrame() -> InputFrame {
        pollControllers()
        return accumulator.nextFrame()
    }
}
