import Foundation

/// Logical arcade buttons shared by every game.
public enum Button: Int, CaseIterable, Sendable {
    case up, down, left, right
    case start      // Enter / Space / gamepad A
    case action     // secondary (Z, X / gamepad X)
    case pause      // P / Esc / gamepad Menu
    case back       // Q / Delete / gamepad B or Options: leave screens, close the pause menu, initials cursor left
    case coin       // C / 5 / gamepad Y: insert a credit
}

/// One fixed-timestep frame of input: what is held, and what went down since the previous frame.
public struct InputFrame: Sendable, Equatable {
    public var held: Set<Button> = []
    public var pressed: Set<Button> = []
    /// Printable characters typed since the previous frame (used for initials entry).
    public var typed: [Character] = []

    public init(held: Set<Button> = [], pressed: Set<Button> = [], typed: [Character] = []) {
        self.held = held
        self.pressed = pressed
        self.typed = typed
    }

    public func isHeld(_ b: Button) -> Bool { held.contains(b) }
    public func wasPressed(_ b: Button) -> Bool { pressed.contains(b) }

    public static let none = InputFrame()
}

/// Accumulates raw device events between frames, then produces an `InputFrame`.
/// Edge presses are latched so a tap shorter than one frame is never lost.
public final class InputAccumulator {
    private var keyboardHeld: Set<Button> = []
    private var padHeld: Set<Button> = []
    private var latchedPresses: Set<Button> = []
    private var previousHeld: Set<Button> = []
    private var typedChars: [Character] = []

    public init() {}

    public func typeCharacter(_ c: Character) {
        if typedChars.count < 8 { typedChars.append(c) }
    }

    public func setKeyboard(_ b: Button, down: Bool) {
        if down {
            if !keyboardHeld.contains(b) { latchedPresses.insert(b) }
            keyboardHeld.insert(b)
        } else {
            keyboardHeld.remove(b)
        }
    }

    public func setPad(_ held: Set<Button>) {
        for b in held.subtracting(padHeld) { latchedPresses.insert(b) }
        padHeld = held
    }

    /// Forget keyboard state and pending presses (focus lost, screen changed). Gamepad buttons
    /// still physically held stay held but count as already seen, so they don't re-fire as a
    /// fresh press on the next screen.
    public func releaseAll() {
        keyboardHeld.removeAll()
        latchedPresses.removeAll()
        previousHeld = padHeld
        typedChars.removeAll()
    }

    /// Consume the accumulated state into one frame.
    public func nextFrame() -> InputFrame {
        let held = keyboardHeld.union(padHeld)
        let pressed = latchedPresses.union(held.subtracting(previousHeld))
        latchedPresses.removeAll()
        previousHeld = held
        let typed = typedChars
        typedChars.removeAll()
        return InputFrame(held: held, pressed: pressed, typed: typed)
    }
}
