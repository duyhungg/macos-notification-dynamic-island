/// Decides when a focus timer may switch Quiet Focus, without overriding what the user chose by hand.
/// Reacts only to the timer starting or stopping, and only undoes a Quiet Focus it switched on itself.
public struct TimerFocusLink: Sendable, Equatable {
    private var wasFocusing = false
    public private(set) var ownsFocus = false

    public init() {}

    /// Returns the Quiet Focus state to apply, or `nil` to leave it alone.
    public mutating func update(isFocusing: Bool, isQuietFocusActive: Bool) -> Bool? {
        guard isFocusing != wasFocusing else { return nil }
        wasFocusing = isFocusing
        if isFocusing {
            ownsFocus = !isQuietFocusActive
            return ownsFocus ? true : nil
        }
        defer { ownsFocus = false }
        return ownsFocus && isQuietFocusActive ? false : nil
    }

    /// The user switched Quiet Focus by hand, so the timer no longer controls it.
    public mutating func userDidToggle() {
        ownsFocus = false
    }
}
