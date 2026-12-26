import Foundation

/// Orders the virtual modifier key around synthetic zoom scrolls.
///
/// Resolve zooms on the flag carried by the scroll event, but only anchors the zoom at the mouse
/// pointer while it has seen the Option *key* go down. macOS also derives its global modifier state
/// from the flags of every posted event, so a flagged scroll posted after the key-up leaves the
/// modifier stuck "down".
///
/// That global state must never decide whether to press the key: our own scrolls pollute it and it
/// lags behind posted events, so a quick second pinch reads Option as "already held", skips the
/// key-down, and Resolve stops zooming around the pointer from then on. Every pinch therefore
/// presses and releases its own key, even if the user happens to be holding Option too.
public struct ZoomModifierHold: Sendable {
    public enum Step: Equatable, Sendable {
        case press(ZoomModifier)
        case scroll
        case release(ZoomModifier)
    }

    /// The modifier whose system-wide state we changed and therefore must clear.
    public private(set) var owned: ZoomModifier?

    public init() {}

    /// - Parameter pressesKey: Whether to post a real key-down in addition to flagging the scroll.
    public mutating func steps(
        for modifier: ZoomModifier,
        isTerminal: Bool,
        pressesKey: Bool
    ) -> [Step] {
        var steps: [Step] = []
        if owned != modifier {
            if let stale = release() {
                steps.append(.release(stale))
            }
            // Shift zooms only happen while the user holds Shift, so it is never ours to release.
            if modifier != .shift {
                owned = modifier
                if pressesKey {
                    steps.append(.press(modifier))
                }
            }
        }
        steps.append(.scroll)
        if isTerminal, let finished = release() {
            steps.append(.release(finished))
        }
        return steps
    }

    /// Gives up ownership, returning the modifier the caller must post a key-up for.
    public mutating func release() -> ZoomModifier? {
        defer { owned = nil }
        return owned
    }
}
