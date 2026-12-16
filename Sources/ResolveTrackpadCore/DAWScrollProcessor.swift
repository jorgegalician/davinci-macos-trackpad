import Foundation

public enum ScrollAxisLock: String, Equatable, Sendable {
    case undecided
    case horizontal
    case vertical
    case free
}

public struct DAWScrollModification: Equatable, Sendable {
    public let deltaX: Double
    public let deltaY: Double
    public let overrideModifiers: ShortcutModifiers?
    public let axisLock: ScrollAxisLock
    public let isAbletonZoomRemap: Bool

    public init(
        deltaX: Double,
        deltaY: Double,
        overrideModifiers: ShortcutModifiers? = nil,
        axisLock: ScrollAxisLock,
        isAbletonZoomRemap: Bool = false
    ) {
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.overrideModifiers = overrideModifiers
        self.axisLock = axisLock
        self.isAbletonZoomRemap = isAbletonZoomRemap
    }
}

public enum DAWScrollDecision: Equatable, Sendable {
    case passThrough
    case suppress
    case modify(DAWScrollModification)
}

/// Shapes continuous two-finger trackpad scrolling so DaVinci Resolve's timeline feels as direct
/// and steady as Ableton Live:
/// - Smart/strict axis locking prevents vertical track jitter while swiping horizontally across time.
/// - Preserves axis lock cleanly across finger-lift (`phase == .ended`) into macOS momentum coasting.
/// - Applies independent horizontal/vertical speed multipliers and inversion with sub-pixel residuals.
/// - Optionally remaps Ableton-style Command+Scroll to Resolve's Option+Scroll horizontal zoom.
public struct DAWScrollProcessor: Sendable {
    private static let lockDecisionDistance: Double = 5.0
    private static let smartDominanceRatio: Double = 1.65
    private static let smartBreakoutDistance: Double = 18.0
    private static let smartBreakoutRatio: Double = 2.2

    public private(set) var currentLock: ScrollAxisLock = .undecided
    private var initialTravelX: Double = 0
    private var initialTravelY: Double = 0
    private var crossAxisTravel: Double = 0
    private var residualX: Double = 0
    private var residualY: Double = 0
    private var awaitingMomentum: Bool = false

    public init() {}

    public mutating func reset() {
        currentLock = .undecided
        initialTravelX = 0
        initialTravelY = 0
        crossAxisTravel = 0
        residualX = 0
        residualY = 0
        awaitingMomentum = false
    }

    public mutating func process(
        deltaX: Double,
        deltaY: Double,
        isContinuous: Bool,
        phase: GesturePhase,
        momentumPhase: GesturePhase,
        modifiers: ShortcutModifiers,
        settings: AppSettings
    ) -> DAWScrollDecision {
        guard settings.isEnabled && settings.dawScrollEnabled else {
            reset()
            return .passThrough
        }

        // Only shape continuous trackpad scrolling; preserve physical discrete mouse wheels.
        guard isContinuous else {
            return .passThrough
        }

        // Optional Ableton-style Cmd + Trackpad Scroll -> Resolve Option + Scroll horizontal zoom.
        if settings.abletonCommandScrollZoom && modifiers == [.command] {
            if phase == .mayBegin {
                residualY = 0
                return .passThrough
            }
            if phase == .began {
                residualY = 0
            }
            if (phase.isTerminal && momentumPhase == .none) || momentumPhase.isTerminal {
                reset()
                return .modify(
                    DAWScrollModification(
                        deltaX: 0,
                        deltaY: 0,
                        overrideModifiers: [.option],
                        axisLock: .vertical,
                        isAbletonZoomRemap: true
                    )
                )
            }
            let sensitivity = min(max(settings.zoomSensitivity, 0.2), 3.0)
            residualY += deltaY * sensitivity
            let zoomDelta = residualY.rounded(.towardZero)
            residualY -= zoomDelta
            if zoomDelta == 0 && phase != .began && momentumPhase != .began {
                return .suppress
            }
            return .modify(
                DAWScrollModification(
                    deltaX: 0,
                    deltaY: zoomDelta,
                    overrideModifiers: [.option],
                    axisLock: .vertical,
                    isAbletonZoomRemap: true
                )
            )
        }

        // Preserve native Resolve modifier scrolls (Option+Scroll zoom, Shift+Scroll track height, Cmd+Scroll pan).
        guard modifiers.isEmpty else {
            return .passThrough
        }

        // Pass through pre-touch markers without mutating them.
        if phase == .mayBegin {
            reset()
            return .passThrough
        }

        // Start of a new direct touch gesture always resets any previous lock.
        if phase == .began {
            reset()
        }

        // Cancellation or momentum completion ends the entire gesture cleanly.
        if phase == .cancelled || momentumPhase.isTerminal {
            reset()
            return .passThrough
        }

        // On macOS, lifting fingers sends (phase: .ended, momentumPhase: .none) right BEFORE
        // (phase: .none, momentumPhase: .began). Preserve currentLock across that handoff!
        if phase == .ended && momentumPhase == .none {
            residualX = 0
            residualY = 0
            awaitingMomentum = true
            return .passThrough
        }

        let isMomentum = momentumPhase.isActive
        if isMomentum {
            awaitingMomentum = false
        } else if awaitingMomentum {
            // A fresh non-momentum event arrived without momentum starting; clear stale lock.
            reset()
        }

        // Zero-delta phase markers (e.g., stationary/began without movement) pass through untouched.
        if deltaX == 0 && deltaY == 0 {
            return .passThrough
        }

        var outX = deltaX
        var outY = deltaY

        if settings.axisLockMode != .off {
            updateAxisLock(
                deltaX: deltaX,
                deltaY: deltaY,
                isMomentum: isMomentum,
                mode: settings.axisLockMode
            )

            switch currentLock {
            case .horizontal:
                outY = 0
            case .vertical:
                outX = 0
            case .undecided:
                // In strict mode, provisionally zero the weaker axis during the first few pixels
                // so there is zero initial cross-axis jitter before the 5px commit threshold.
                if settings.axisLockMode == .strict {
                    if abs(deltaX) >= abs(deltaY) {
                        outY = 0
                    } else {
                        outX = 0
                    }
                }
            case .free:
                break
            }
        } else {
            currentLock = .free
        }

        let hMult = min(max(settings.horizontalScrollSpeed, 0.5), 3.0) * (settings.invertHorizontalScroll ? -1.0 : 1.0)
        let vMult = min(max(settings.verticalScrollSpeed, 0.5), 3.0) * (settings.invertVerticalScroll ? -1.0 : 1.0)

        let scaledX = outX * hMult
        let scaledY = outY * vMult

        let isPhaseBoundary = (phase == .began || momentumPhase == .began)

        if abs(scaledX) < 1e-6 && abs(scaledY) < 1e-6 {
            // Never drop a .began phase boundary — emit zeroed deltas so Resolve sees the gesture start.
            if isPhaseBoundary {
                return .modify(
                    DAWScrollModification(
                        deltaX: 0,
                        deltaY: 0,
                        overrideModifiers: nil,
                        axisLock: currentLock,
                        isAbletonZoomRemap: false
                    )
                )
            }
            return .suppress
        }

        residualX += scaledX
        residualY += scaledY

        let emitX = residualX.rounded(.towardZero)
        let emitY = residualY.rounded(.towardZero)
        residualX -= emitX
        residualY -= emitY

        if emitX == 0 && emitY == 0 {
            if isPhaseBoundary {
                return .modify(
                    DAWScrollModification(
                        deltaX: 0,
                        deltaY: 0,
                        overrideModifiers: nil,
                        axisLock: currentLock,
                        isAbletonZoomRemap: false
                    )
                )
            }
            return .suppress
        }

        return .modify(
            DAWScrollModification(
                deltaX: emitX,
                deltaY: emitY,
                overrideModifiers: nil,
                axisLock: currentLock,
                isAbletonZoomRemap: false
            )
        )
    }

    private mutating func updateAxisLock(
        deltaX: Double,
        deltaY: Double,
        isMomentum: Bool,
        mode: AxisLockMode
    ) {
        let absX = abs(deltaX)
        let absY = abs(deltaY)

        switch currentLock {
        case .undecided:
            initialTravelX += absX
            initialTravelY += absY
            let distance = hypot(initialTravelX, initialTravelY)
            guard distance >= Self.lockDecisionDistance else { return }

            switch mode {
            case .smart:
                if initialTravelX >= initialTravelY * Self.smartDominanceRatio {
                    currentLock = .horizontal
                } else if initialTravelY >= initialTravelX * Self.smartDominanceRatio {
                    currentLock = .vertical
                } else {
                    currentLock = .free
                }
            case .strict:
                currentLock = initialTravelX >= initialTravelY ? .horizontal : .vertical
            case .off:
                currentLock = .free
            }

        case .horizontal:
            guard mode == .smart && !isMomentum else { return }
            if absY >= 4.0 && absY > absX * Self.smartBreakoutRatio {
                crossAxisTravel += absY
                if crossAxisTravel >= Self.smartBreakoutDistance {
                    currentLock = .free
                }
            } else {
                crossAxisTravel = max(0, crossAxisTravel - absX * 0.5)
            }

        case .vertical:
            guard mode == .smart && !isMomentum else { return }
            if absX >= 4.0 && absX > absY * Self.smartBreakoutRatio {
                crossAxisTravel += absX
                if crossAxisTravel >= Self.smartBreakoutDistance {
                    currentLock = .free
                }
            } else {
                crossAxisTravel = max(0, crossAxisTravel - absY * 0.5)
            }

        case .free:
            break
        }
    }
}
