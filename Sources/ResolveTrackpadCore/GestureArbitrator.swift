import Foundation

public enum GestureSessionOwner: Equatable, Sendable {
    case undecided
    case pinch
    case twist
}

public struct ArbitrationResult: Equatable, Sendable {
    public let allowed: Bool
    /// True on the exact event that transitions ownership from `.undecided` to the winning gesture.
    public let didClaimOwnership: Bool
    /// Effective delta to feed downstream (includes buffered pre-claim movement when `didClaimOwnership` is true).
    public let effectiveDelta: Double
    /// Effective phase to feed downstream (`.began` on initial claim so processors initialize cleanly).
    public let effectivePhase: GesturePhase
    /// Timestamp of the first pre-claim sample (when available) so velocity calculations preserve real duration.
    public let claimStartTimestamp: Double?

    public init(
        allowed: Bool,
        didClaimOwnership: Bool = false,
        effectiveDelta: Double = 0,
        effectivePhase: GesturePhase = .none,
        claimStartTimestamp: Double? = nil
    ) {
        self.allowed = allowed
        self.didClaimOwnership = didClaimOwnership
        self.effectiveDelta = effectiveDelta
        self.effectivePhase = effectivePhase
        self.claimStartTimestamp = claimStartTimestamp
    }
}

/// Arbitrates concurrent two-finger magnify (pinch) and rotate (twist) streams on macOS trackpads:
/// - Buffers initial micro-deltas and start timestamps while `.undecided` and replays them on claim
///   so slow twists lose zero frames and fast flicks preserve real angular velocity.
/// - Once claimed, holds ownership through pauses until a terminal phase or `endGesture`.
/// - Resets cleanly on terminal phases even while `.undecided` so stale deltas never leak.
public struct GestureArbitrator: Sendable {
    private static let pinchClaimThreshold: Double = 0.015
    private static let twistClaimThresholdDegrees: Double = 3.5
    private static let undecidedTimeoutSeconds: Double = 0.30

    public private(set) var owner: GestureSessionOwner = .undecided
    private var cumulativePinchAbs: Double = 0
    private var bufferedPinchSigned: Double = 0
    private var cumulativeTwistAbs: Double = 0
    private var bufferedTwistSigned: Double = 0
    private var firstUndecidedTwistTimestamp: Double?
    private var lastUndecidedTimestamp: Double?

    public init() {}

    public mutating func reset() {
        owner = .undecided
        cumulativePinchAbs = 0
        bufferedPinchSigned = 0
        cumulativeTwistAbs = 0
        bufferedTwistSigned = 0
        firstUndecidedTwistTimestamp = nil
        lastUndecidedTimestamp = nil
    }

    public mutating func evaluatePinch(
        magnification: Double,
        phase: GesturePhase,
        timestamp: Double,
        twistEnabled: Bool
    ) -> ArbitrationResult {
        if !twistEnabled {
            return ArbitrationResult(
                allowed: true,
                didClaimOwnership: false,
                effectiveDelta: magnification,
                effectivePhase: phase
            )
        }

        if owner == .undecided {
            resetUndecidedIfExpired(timestamp: timestamp)
        }

        if phase.isTerminal {
            switch owner {
            case .pinch:
                reset()
                return ArbitrationResult(
                    allowed: true,
                    didClaimOwnership: false,
                    effectiveDelta: magnification,
                    effectivePhase: phase
                )
            case .undecided:
                reset()
                return ArbitrationResult(allowed: false)
            case .twist:
                return ArbitrationResult(allowed: false)
            }
        }

        switch owner {
        case .pinch:
            return ArbitrationResult(
                allowed: true,
                didClaimOwnership: false,
                effectiveDelta: magnification,
                effectivePhase: phase
            )
        case .twist:
            return ArbitrationResult(allowed: false)
        case .undecided:
            lastUndecidedTimestamp = timestamp
            if magnification.isFinite {
                cumulativePinchAbs += abs(magnification)
                bufferedPinchSigned += magnification
            }
            if cumulativePinchAbs >= Self.pinchClaimThreshold {
                let replayedDelta = bufferedPinchSigned
                owner = .pinch
                cumulativePinchAbs = 0
                bufferedPinchSigned = 0
                cumulativeTwistAbs = 0
                bufferedTwistSigned = 0
                firstUndecidedTwistTimestamp = nil
                lastUndecidedTimestamp = nil
                return ArbitrationResult(
                    allowed: true,
                    didClaimOwnership: true,
                    effectiveDelta: replayedDelta,
                    effectivePhase: .began
                )
            }
            return ArbitrationResult(allowed: false)
        }
    }

    public mutating func evaluateTwist(
        rotationDegrees: Double,
        phase: GesturePhase,
        timestamp: Double,
        pinchEnabled: Bool
    ) -> ArbitrationResult {
        if !pinchEnabled {
            return ArbitrationResult(
                allowed: true,
                didClaimOwnership: false,
                effectiveDelta: rotationDegrees,
                effectivePhase: phase
            )
        }

        if owner == .undecided {
            resetUndecidedIfExpired(timestamp: timestamp)
        }

        if phase.isTerminal {
            switch owner {
            case .twist:
                reset()
                return ArbitrationResult(
                    allowed: true,
                    didClaimOwnership: false,
                    effectiveDelta: rotationDegrees,
                    effectivePhase: phase
                )
            case .undecided:
                reset()
                return ArbitrationResult(allowed: false)
            case .pinch:
                return ArbitrationResult(allowed: false)
            }
        }

        switch owner {
        case .twist:
            return ArbitrationResult(
                allowed: true,
                didClaimOwnership: false,
                effectiveDelta: rotationDegrees,
                effectivePhase: phase
            )
        case .pinch:
            return ArbitrationResult(allowed: false)
        case .undecided:
            if firstUndecidedTwistTimestamp == nil {
                firstUndecidedTwistTimestamp = timestamp
            }
            lastUndecidedTimestamp = timestamp
            if rotationDegrees.isFinite {
                cumulativeTwistAbs += abs(rotationDegrees)
                bufferedTwistSigned += rotationDegrees
            }
            if cumulativeTwistAbs >= Self.twistClaimThresholdDegrees {
                let replayedDelta = bufferedTwistSigned
                let startTs = firstUndecidedTwistTimestamp
                owner = .twist
                cumulativePinchAbs = 0
                bufferedPinchSigned = 0
                cumulativeTwistAbs = 0
                bufferedTwistSigned = 0
                firstUndecidedTwistTimestamp = nil
                lastUndecidedTimestamp = nil
                return ArbitrationResult(
                    allowed: true,
                    didClaimOwnership: true,
                    effectiveDelta: replayedDelta,
                    effectivePhase: .began,
                    claimStartTimestamp: startTs
                )
            }
            return ArbitrationResult(allowed: false)
        }
    }

    private mutating func resetUndecidedIfExpired(timestamp: Double) {
        if let prev = lastUndecidedTimestamp, timestamp - prev > Self.undecidedTimeoutSeconds {
            reset()
        }
    }
}
