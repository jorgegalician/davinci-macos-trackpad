import Foundation

public enum ZoomModifier: Equatable, Sendable {
    case option
    case command
    case shift
}

public struct SyntheticZoomScroll: Equatable, Sendable {
    public let deltaY: Int32
    public let isContinuous: Bool
    public let phase: GesturePhase
    public let modifier: ZoomModifier

    public init(deltaY: Int32, isContinuous: Bool, phase: GesturePhase, modifier: ZoomModifier) {
        self.deltaY = deltaY
        self.isContinuous = isContinuous
        self.phase = phase
        self.modifier = modifier
    }
}

public enum PinchZoomDecision: Equatable, Sendable {
    /// Do not translate this pinch event (e.g., disabled or Fusion native pass-through).
    case passThrough
    /// Track this micro-step in the accumulator without emitting a synthetic scroll yet.
    case accumulateOnly
    /// Emit a synthetic modifier + scroll event corresponding to the observed pinch delta.
    case emit(SyntheticZoomScroll)
}

/// Translates passively observed macOS trackpad magnification gestures into smooth
/// DaVinci Resolve modifier + scroll zoom events.
public struct PinchZoomProcessor: Sendable {
    private static let basePixelsPerMagnification: Double = 220.0
    private static let maxPixelsPerEvent: Double = 45.0
    private static let discreteThresholdAtUnity: Double = 0.032
    private static let maxDiscreteStepsPerEvent: Int32 = 3

    private var accumulator: Double = 0
    private var hasEmittedBegan: Bool = false
    private var activeModifier: ZoomModifier = .option

    public init() {}

    public mutating func reset() {
        accumulator = 0
        hasEmittedBegan = false
    }

    public mutating func process(
        magnification: Double,
        phase: GesturePhase,
        isShiftHeld: Bool,
        activePage: ResolvePage,
        settings: AppSettings
    ) -> PinchZoomDecision {
        guard settings.isEnabled && settings.pinchZoomEnabled else {
            reset()
            return .passThrough
        }

        guard let modifier = resolvedModifier(
            isShiftHeld: isShiftHeld,
            activePage: activePage,
            settings: settings
        ) else {
            reset()
            return .passThrough
        }

        if phase.isTerminal {
            let shouldEndContinuous = settings.zoomEngine == .continuousTrackpad && hasEmittedBegan
            let endingModifier = activeModifier
            let terminalPhase: GesturePhase = (phase == .cancelled) ? .cancelled : .ended
            reset()
            if shouldEndContinuous {
                return .emit(
                    SyntheticZoomScroll(
                        deltaY: 0,
                        isContinuous: true,
                        phase: terminalPhase,
                        modifier: endingModifier
                    )
                )
            }
            return .accumulateOnly
        }

        if phase == .began {
            accumulator = 0
            hasEmittedBegan = false
            activeModifier = modifier
        } else if !hasEmittedBegan {
            activeModifier = modifier
        }

        guard magnification.isFinite else {
            return .accumulateOnly
        }

        let direction: Double = settings.invertPinchDirection ? -1.0 : 1.0
        let sensitivity = min(max(settings.zoomSensitivity, 0.2), 3.0)

        switch settings.zoomEngine {
        case .continuousTrackpad:
            let rawPixels = magnification * direction * sensitivity * Self.basePixelsPerMagnification
            let clampedPixels = min(max(rawPixels, -Self.maxPixelsPerEvent), Self.maxPixelsPerEvent)
            accumulator += clampedPixels

            let emitInt = Int32(accumulator.rounded(.towardZero))
            guard emitInt != 0 else {
                return .accumulateOnly
            }

            accumulator -= Double(emitInt)
            let emitPhase: GesturePhase = hasEmittedBegan ? .changed : .began
            hasEmittedBegan = true
            return .emit(
                SyntheticZoomScroll(
                    deltaY: emitInt,
                    isContinuous: true,
                    phase: emitPhase,
                    modifier: activeModifier
                )
            )

        case .discreteWheel:
            let threshold = Self.discreteThresholdAtUnity / sensitivity
            accumulator += magnification * direction

            guard abs(accumulator) >= threshold else {
                return .accumulateOnly
            }

            let rawSteps = Int32((accumulator / threshold).rounded(.towardZero))
            let clampedSteps = min(max(rawSteps, -Self.maxDiscreteStepsPerEvent), Self.maxDiscreteStepsPerEvent)
            accumulator -= Double(rawSteps) * threshold

            guard clampedSteps != 0 else {
                return .accumulateOnly
            }

            hasEmittedBegan = true
            return .emit(
                SyntheticZoomScroll(
                    deltaY: clampedSteps,
                    isContinuous: false,
                    phase: .none,
                    modifier: activeModifier
                )
            )
        }
    }

    private func resolvedModifier(
        isShiftHeld: Bool,
        activePage: ResolvePage,
        settings: AppSettings
    ) -> ZoomModifier? {
        if settings.shiftPinchTrackHeight && isShiftHeld {
            return .shift
        }

        if activePage == .fusion {
            switch settings.fusionPinchBehavior {
            case .passThroughNative:
                return nil
            case .smartCommandScroll:
                return .command
            case .optionScroll:
                return .option
            }
        }

        return .option
    }
}
