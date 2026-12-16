import Foundation

public enum ScrubDirection: Equatable, Sendable {
    case forward
    case backward
}

public enum ScrubStepKind: Equatable, Sendable {
    /// Single frame step (Left / Right arrow).
    case singleFrame
    /// Fast-flick jump (Shift + Left / Right arrow, 1 second in Resolve).
    case fastJump
}

public enum HapticKind: Equatable, Sendable {
    case frameTick
    case jumpTick
}

public struct ScrubCommand: Equatable, Sendable {
    public let direction: ScrubDirection
    public let kind: ScrubStepKind
    public let count: Int
    public let haptic: HapticKind?

    public init(direction: ScrubDirection, kind: ScrubStepKind, count: Int, haptic: HapticKind?) {
        self.direction = direction
        self.kind = kind
        self.count = count
        self.haptic = haptic
    }
}

public enum TwistScrubDecision: Equatable, Sendable {
    case passThrough
    case accumulateOnly
    case scrub(ScrubCommand)
}

/// Translates two-finger trackpad rotation gestures into tactile frame-by-frame or fast-flick
/// timeline scrubbing.
///
/// Note: On macOS (`NSEvent.rotation`), positive degrees indicate counter-clockwise rotation
/// and negative degrees indicate clockwise rotation. By default, clockwise scrubs forward.
public struct TwistScrubProcessor: Sendable {
    private static let baseDegreesPerFrame: Double = 5.0
    private static let baseDegreesPerFastJump: Double = 14.0
    private static let fastVelocityThresholdDegPerSec: Double = 175.0
    private static let sessionTimeoutSeconds: Double = 0.35
    private static let maxStepsPerEvent: Int = 3

    private var accumulatedDegrees: Double = 0
    private var smoothedVelocity: Double = 0
    private var lastTimestamp: Double?

    public init() {}

    public mutating func reset() {
        accumulatedDegrees = 0
        smoothedVelocity = 0
        lastTimestamp = nil
    }

    public mutating func process(
        rotationDegrees: Double,
        phase: GesturePhase,
        timestamp: Double,
        priorStartTimestamp: Double? = nil,
        settings: AppSettings
    ) -> TwistScrubDecision {
        guard settings.isEnabled && settings.twistScrubEnabled else {
            reset()
            return .passThrough
        }

        if phase.isTerminal {
            reset()
            return .accumulateOnly
        }

        guard rotationDegrees.isFinite else {
            return .accumulateOnly
        }

        // Clockwise (negative macOS rotation) maps to positive (forward) by default.
        let signedDelta = settings.invertTwistDirection ? rotationDegrees : -rotationDegrees

        if phase == .began {
            reset()
            if let startTs = priorStartTimestamp, timestamp - startTs > 0.0005 {
                // Arbitrated claim spanned an earlier sample -> compute real initial angular velocity.
                let dt = min(max(timestamp - startTs, 0.004), 0.25)
                smoothedVelocity = abs(signedDelta) / dt
            }
            lastTimestamp = timestamp
            if signedDelta == 0 {
                return .accumulateOnly
            }
        } else {
            if let prev = lastTimestamp, timestamp - prev > Self.sessionTimeoutSeconds {
                accumulatedDegrees = 0
                smoothedVelocity = 0
                lastTimestamp = timestamp
            } else if let prev = lastTimestamp {
                let rawDt = timestamp - prev
                if rawDt > 0.0005 {
                    let dt = min(max(rawDt, 0.004), 0.25)
                    let instantVelocity = abs(signedDelta) / dt
                    smoothedVelocity = smoothedVelocity == 0
                        ? instantVelocity
                        : (smoothedVelocity * 0.55 + instantVelocity * 0.45)
                }
                lastTimestamp = timestamp
            } else {
                lastTimestamp = timestamp
            }
        }

        // If direction reverses mid-twist, clear stale opposite-sign residual so reversal feels immediate.
        if (accumulatedDegrees > 0 && signedDelta < 0) || (accumulatedDegrees < 0 && signedDelta > 0) {
            accumulatedDegrees = 0
            smoothedVelocity *= 0.4
        }

        accumulatedDegrees += signedDelta

        let sensitivity = min(max(settings.twistSensitivity, 0.3), 3.0)
        let isFastFlick = settings.twistAccelerationEnabled
            && smoothedVelocity >= Self.fastVelocityThresholdDegPerSec

        let threshold = (isFastFlick ? Self.baseDegreesPerFastJump : Self.baseDegreesPerFrame) / sensitivity
        guard abs(accumulatedDegrees) >= threshold else {
            return .accumulateOnly
        }

        let rawCount = Int((abs(accumulatedDegrees) / threshold).rounded(.towardZero))
        let clampedCount = min(max(rawCount, 1), Self.maxStepsPerEvent)
        let direction: ScrubDirection = accumulatedDegrees > 0 ? .forward : .backward

        // Subtract full raw steps so excess from a huge flick doesn't cause delayed coasting.
        let consumed = Double(rawCount) * threshold
        accumulatedDegrees += (direction == .forward ? -consumed : consumed)

        let kind: ScrubStepKind = isFastFlick ? .fastJump : .singleFrame
        let haptic: HapticKind? = settings.hapticFeedbackEnabled
            ? (isFastFlick ? .jumpTick : .frameTick)
            : nil

        return .scrub(
            ScrubCommand(
                direction: direction,
                kind: kind,
                count: clampedCount,
                haptic: haptic
            )
        )
    }
}
