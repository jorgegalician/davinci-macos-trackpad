import Foundation
import Testing
@testable import ResolveTrackpadCore

@Suite("GesturePhase & Codec")
struct GesturePhaseTests {
    @Test("CoreGraphics scroll phase and momentum phase encodings match macOS SDK headers")
    func coreGraphicsPhaseMappings() {
        #expect(GesturePhase.fromCGScrollPhase(0) == .none)
        #expect(GesturePhase.fromCGScrollPhase(1) == .began)
        #expect(GesturePhase.fromCGScrollPhase(2) == .changed)
        #expect(GesturePhase.fromCGScrollPhase(4) == .ended)
        #expect(GesturePhase.fromCGScrollPhase(8) == .cancelled)
        #expect(GesturePhase.fromCGScrollPhase(128) == .mayBegin)

        #expect(GesturePhase.began.cgScrollPhaseRawValue == 1)
        #expect(GesturePhase.changed.cgScrollPhaseRawValue == 2)
        #expect(GesturePhase.ended.cgScrollPhaseRawValue == 4)
        #expect(GesturePhase.cancelled.cgScrollPhaseRawValue == 8)

        #expect(GesturePhase.fromCGMomentumPhase(0) == .none)
        #expect(GesturePhase.fromCGMomentumPhase(1) == .began)
        #expect(GesturePhase.fromCGMomentumPhase(2) == .changed)
        #expect(GesturePhase.fromCGMomentumPhase(3) == .ended)

        #expect(GesturePhase.fromNSEventPhaseBits(1) == .began)
        #expect(GesturePhase.fromNSEventPhaseBits(4) == .changed)
        #expect(GesturePhase.fromNSEventPhaseBits(8) == .ended)
        #expect(GesturePhase.fromNSEventPhaseBits(16) == .cancelled)
    }
}

@Suite("PinchZoomProcessor")
struct PinchZoomProcessorTests {
    @Test("Continuous trackpad pinch emits began, changed, ended and respects invert")
    func continuousPinchLifecycle() {
        var processor = PinchZoomProcessor()
        var settings = AppSettings.default

        let d1 = processor.process(
            magnification: 0.002,
            phase: .began,
            isShiftHeld: false,
            activePage: .edit,
            settings: settings
        )
        #expect(d1 == .accumulateOnly)

        let d2 = processor.process(
            magnification: 0.004,
            phase: .changed,
            isShiftHeld: false,
            activePage: .edit,
            settings: settings
        )
        #expect(d2 == .emit(SyntheticZoomScroll(deltaY: 1, isContinuous: true, phase: .began, modifier: .option)))

        let d3 = processor.process(
            magnification: 0.05,
            phase: .changed,
            isShiftHeld: false,
            activePage: .edit,
            settings: settings
        )
        if case let .emit(cmd) = d3 {
            #expect(cmd.deltaY > 5)
            #expect(cmd.phase == .changed)
            #expect(cmd.modifier == .option)
            #expect(cmd.isContinuous)
        } else {
            Issue.record("Expected emit decision, got \(d3)")
        }

        let d4 = processor.process(
            magnification: 0,
            phase: .ended,
            isShiftHeld: false,
            activePage: .edit,
            settings: settings
        )
        #expect(d4 == .emit(SyntheticZoomScroll(deltaY: 0, isContinuous: true, phase: .ended, modifier: .option)))

        settings.invertPinchDirection = true
        let inverted = processor.process(
            magnification: 0.05,
            phase: .began,
            isShiftHeld: false,
            activePage: .edit,
            settings: settings
        )
        if case let .emit(cmd) = inverted {
            #expect(cmd.deltaY < 0)
        } else {
            Issue.record("Expected negative deltaY when inverted")
        }
    }

    @Test("Shift + Pinch zooms track height using Shift modifier")
    func shiftPinchTrackHeight() {
        var processor = PinchZoomProcessor()
        let settings = AppSettings.default

        let decision = processor.process(
            magnification: 0.05,
            phase: .began,
            isShiftHeld: true,
            activePage: .edit,
            settings: settings
        )
        if case let .emit(cmd) = decision {
            #expect(cmd.modifier == .shift)
            #expect(cmd.deltaY > 0)
        } else {
            Issue.record("Expected shift zoom command, got \(decision)")
        }
    }

    @Test("Fusion page respects smartCommandScroll and passThroughNative modes")
    func fusionPageBehavior() {
        var processor = PinchZoomProcessor()
        var settings = AppSettings.default
        settings.fusionPinchBehavior = .smartCommandScroll

        let cmdDecision = processor.process(
            magnification: 0.05,
            phase: .began,
            isShiftHeld: false,
            activePage: .fusion,
            settings: settings
        )
        if case let .emit(cmd) = cmdDecision {
            #expect(cmd.modifier == .command)
        } else {
            Issue.record("Expected command modifier in Fusion, got \(cmdDecision)")
        }

        settings.fusionPinchBehavior = .passThroughNative
        let passDecision = processor.process(
            magnification: 0.05,
            phase: .began,
            isShiftHeld: false,
            activePage: .fusion,
            settings: settings
        )
        #expect(passDecision == .passThrough)
    }

    @Test("Discrete wheel engine emits non-continuous stepped notches")
    func discreteWheelEngine() {
        var processor = PinchZoomProcessor()
        var settings = AppSettings.default
        settings.zoomEngine = .discreteWheel

        let d1 = processor.process(
            magnification: 0.02,
            phase: .began,
            isShiftHeld: false,
            activePage: .edit,
            settings: settings
        )
        #expect(d1 == .accumulateOnly)

        let d2 = processor.process(
            magnification: 0.02,
            phase: .changed,
            isShiftHeld: false,
            activePage: .edit,
            settings: settings
        )
        #expect(d2 == .emit(SyntheticZoomScroll(deltaY: 1, isContinuous: false, phase: .none, modifier: .option)))
    }
}

@Suite("TwistScrubProcessor & Arbitration")
struct TwistScrubProcessorTests {
    @Test("Slow clockwise twist scrubs forward one frame at a time and non-zero began does not false-trigger fastJump")
    func slowClockwiseAndNonZeroBegan() {
        var processor = TwistScrubProcessor()
        let settings = AppSettings.default

        // Non-zero rotation on .began must NOT compute zero-dt velocity spike
        let d0 = processor.process(rotationDegrees: -2.0, phase: .began, timestamp: 1.0, settings: settings)
        #expect(d0 == .accumulateOnly)

        let d1 = processor.process(rotationDegrees: -3.5, phase: .changed, timestamp: 1.08, settings: settings)
        #expect(d1 == .scrub(ScrubCommand(direction: .forward, kind: .singleFrame, count: 1, haptic: .frameTick)))
    }

    @Test("Counter-clockwise twist scrubs backward and respects invert setting")
    func counterClockwiseAndInvert() {
        var processor = TwistScrubProcessor()
        var settings = AppSettings.default

        _ = processor.process(rotationDegrees: 0, phase: .began, timestamp: 1.0, settings: settings)
        let d1 = processor.process(rotationDegrees: 6.0, phase: .changed, timestamp: 1.1, settings: settings)
        #expect(d1 == .scrub(ScrubCommand(direction: .backward, kind: .singleFrame, count: 1, haptic: .frameTick)))

        settings.invertTwistDirection = true
        _ = processor.process(rotationDegrees: 0, phase: .began, timestamp: 2.0, settings: settings)
        let d2 = processor.process(rotationDegrees: 6.0, phase: .changed, timestamp: 2.1, settings: settings)
        #expect(d2 == .scrub(ScrubCommand(direction: .forward, kind: .singleFrame, count: 1, haptic: .frameTick)))
    }

    @Test("Fast flick triggers fastJump acceleration")
    func fastFlickAcceleration() {
        var processor = TwistScrubProcessor()
        let settings = AppSettings.default

        _ = processor.process(rotationDegrees: 0, phase: .began, timestamp: 1.00, settings: settings)
        _ = processor.process(rotationDegrees: -6.0, phase: .changed, timestamp: 1.02, settings: settings)
        let d = processor.process(rotationDegrees: -12.0, phase: .changed, timestamp: 1.04, settings: settings)
        if case let .scrub(cmd) = d {
            #expect(cmd.direction == .forward)
            #expect(cmd.kind == .fastJump)
            #expect(cmd.haptic == .jumpTick)
        } else {
            Issue.record("Expected fastJump scrub command, got \(d)")
        }
    }

    @Test("GestureArbitrator replays buffered pre-claim deltas and holds ownership across pauses")
    func arbitratorReplaysDeltasAndHoldsAcrossPauses() {
        var arbitrator = GestureArbitrator()
        var twist = TwistScrubProcessor()
        let settings = AppSettings.default

        // Slow twist (-2.0 then -3.5) crosses claim on packet 2 and replays the full -5.5 deg into TwistScrubProcessor
        let r1 = arbitrator.evaluateTwist(rotationDegrees: -2.0, phase: .began, timestamp: 1.00, pinchEnabled: true)
        #expect(!r1.allowed)
        let r2 = arbitrator.evaluateTwist(rotationDegrees: -3.5, phase: .changed, timestamp: 1.08, pinchEnabled: true)
        #expect(r2.allowed)
        #expect(r2.didClaimOwnership)
        #expect(r2.effectiveDelta == -5.5)
        let scrub = twist.process(rotationDegrees: r2.effectiveDelta, phase: r2.effectivePhase, timestamp: 1.08, settings: settings)
        #expect(scrub == .scrub(ScrubCommand(direction: .forward, kind: .singleFrame, count: 1, haptic: .frameTick)))

        // Ending twist releases arbitration
        _ = arbitrator.evaluateTwist(rotationDegrees: 0, phase: .ended, timestamp: 1.15, pinchEnabled: true)
        #expect(arbitrator.owner == .undecided)

        // Claim pinch, pause 0.50s mid-pinch, verify pinch STILL owns the session and incidental twist is blocked
        _ = arbitrator.evaluatePinch(magnification: 0.03, phase: .began, timestamp: 2.00, twistEnabled: true)
        #expect(arbitrator.owner == .pinch)
        let blockedTwist = arbitrator.evaluateTwist(rotationDegrees: -12.0, phase: .changed, timestamp: 2.50, pinchEnabled: true)
        #expect(!blockedTwist.allowed)
        let pinchEnd = arbitrator.evaluatePinch(magnification: 0, phase: .ended, timestamp: 2.55, twistEnabled: true)
        #expect(pinchEnd.allowed)
        #expect(pinchEnd.effectivePhase == .ended)
        #expect(arbitrator.owner == .undecided)

        // Fast-flick twist through the full arbitrator pipeline preserves pre-claim timing and triggers fastJump
        var fastTwist = TwistScrubProcessor()
        let f0 = arbitrator.evaluateTwist(rotationDegrees: 0, phase: .began, timestamp: 3.00, pinchEnabled: true)
        #expect(!f0.allowed)
        let f1 = arbitrator.evaluateTwist(rotationDegrees: -6.0, phase: .changed, timestamp: 3.02, pinchEnabled: true)
        #expect(f1.allowed && f1.didClaimOwnership && f1.claimStartTimestamp == 3.00)
        _ = fastTwist.process(
            rotationDegrees: f1.effectiveDelta,
            phase: f1.effectivePhase,
            timestamp: 3.02,
            priorStartTimestamp: f1.claimStartTimestamp,
            settings: settings
        )
        let f2 = arbitrator.evaluateTwist(rotationDegrees: -12.0, phase: .changed, timestamp: 3.04, pinchEnabled: true)
        let fastScrub = fastTwist.process(
            rotationDegrees: f2.effectiveDelta,
            phase: f2.effectivePhase,
            timestamp: 3.04,
            settings: settings
        )
        if case let .scrub(cmd) = fastScrub {
            #expect(cmd.direction == .forward)
            #expect(cmd.kind == .fastJump)
        } else {
            Issue.record("Expected fastJump through arbitrator pipeline, got \(fastScrub)")
        }
    }
}

@Suite("DAWScrollProcessor")
struct DAWScrollProcessorTests {
    @Test("Real macOS flick sequence preserves horizontal axis lock across finger-lift into momentum")
    func realFlickSequencePreservesMomentumLock() {
        var processor = DAWScrollProcessor()
        var settings = AppSettings.default
        settings.horizontalScrollSpeed = 1.5
        settings.verticalScrollSpeed = 1.0
        settings.axisLockMode = .smart

        // 1. Direct touch begins and moves horizontally with slight accidental vertical drift
        let d1 = processor.process(
            deltaX: 10, deltaY: 2,
            isContinuous: true,
            phase: .began,
            momentumPhase: .none,
            modifiers: [],
            settings: settings
        )
        if case let .modify(mod) = d1 {
            #expect(mod.axisLock == .horizontal)
            #expect(mod.deltaX == 15)
            #expect(mod.deltaY == 0)
        } else {
            Issue.record("Expected horizontal locked modification, got \(d1)")
        }

        // 2. Finger lifts off trackpad BEFORE momentum begins
        let lift = processor.process(
            deltaX: 0, deltaY: 0,
            isContinuous: true,
            phase: .ended,
            momentumPhase: .none,
            modifiers: [],
            settings: settings
        )
        #expect(lift == .passThrough)
        #expect(processor.currentLock == .horizontal)

        // 3. Momentum starts with slight vertical drift — horizontal lock MUST still hold
        let m1 = processor.process(
            deltaX: 6, deltaY: 2,
            isContinuous: true,
            phase: .none,
            momentumPhase: .began,
            modifiers: [],
            settings: settings
        )
        if case let .modify(mod) = m1 {
            #expect(mod.axisLock == .horizontal)
            #expect(mod.deltaX == 9)
            #expect(mod.deltaY == 0)
        } else {
            Issue.record("Expected momentum horizontal lock, got \(m1)")
        }

        // 4. Momentum ends and resets cleanly
        let mEnd = processor.process(
            deltaX: 0, deltaY: 0,
            isContinuous: true,
            phase: .none,
            momentumPhase: .ended,
            modifiers: [],
            settings: settings
        )
        #expect(mEnd == .passThrough)
        #expect(processor.currentLock == .undecided)
    }

    @Test("Strict provisional lock zeroes non-trivial cross-axis jitter and preserves .began at 0.5x")
    func beganPreservedAndStrictProvisionalLock() {
        var processor = DAWScrollProcessor()
        var settings = AppSettings.default
        settings.horizontalScrollSpeed = 1.0
        settings.verticalScrollSpeed = 1.0
        settings.axisLockMode = .strict

        // Under 5px total distance, 3px horizontal + 2px vertical would leak deltaY=2 without strict provisional lock
        let strictFirst = processor.process(
            deltaX: 3, deltaY: 2,
            isContinuous: true,
            phase: .began,
            momentumPhase: .none,
            modifiers: [],
            settings: settings
        )
        if case let .modify(mod) = strictFirst {
            #expect(mod.deltaX == 3)
            #expect(mod.deltaY == 0)
        } else {
            Issue.record("Expected strict provisional horizontal lock, got \(strictFirst)")
        }

        // At 0.5x speed, a 1px .began must emit .modify (never .suppress)
        settings.horizontalScrollSpeed = 0.5
        let slowBegan = processor.process(
            deltaX: 1, deltaY: 0,
            isContinuous: true,
            phase: .began,
            momentumPhase: .none,
            modifiers: [],
            settings: settings
        )
        if case let .modify(mod) = slowBegan {
            #expect(mod.deltaX == 0)
        } else {
            Issue.record("Expected .began phase boundary to be preserved, got \(slowBegan)")
        }
    }

    @Test("Smart axis lock breaks out to free panning on deliberate cross-axis move")
    func smartAxisBreakout() {
        var processor = DAWScrollProcessor()
        var settings = AppSettings.default
        settings.horizontalScrollSpeed = 1.0
        settings.verticalScrollSpeed = 1.0
        settings.axisLockMode = .smart

        _ = processor.process(deltaX: 10, deltaY: 1, isContinuous: true, phase: .began, momentumPhase: .none, modifiers: [], settings: settings)
        #expect(processor.currentLock == .horizontal)

        _ = processor.process(deltaX: 0, deltaY: 10, isContinuous: true, phase: .changed, momentumPhase: .none, modifiers: [], settings: settings)
        let d3 = processor.process(deltaX: 0, deltaY: 10, isContinuous: true, phase: .changed, momentumPhase: .none, modifiers: [], settings: settings)
        if case let .modify(mod) = d3 {
            #expect(mod.axisLock == .free)
            #expect(mod.deltaY == 10)
        } else {
            Issue.record("Expected breakout to free lock, got \(d3)")
        }
    }

    @Test("Ableton Cmd+Scroll remaps continuous trackpad scroll and preserves discrete mouse wheels")
    func abletonCommandScrollZoom() {
        var processor = DAWScrollProcessor()
        var settings = AppSettings.default
        settings.abletonCommandScrollZoom = true
        settings.zoomSensitivity = 1.5

        let continuous = processor.process(
            deltaX: 3, deltaY: 8,
            isContinuous: true,
            phase: .changed,
            momentumPhase: .none,
            modifiers: [.command],
            settings: settings
        )
        #expect(continuous == .modify(DAWScrollModification(deltaX: 0, deltaY: 12, overrideModifiers: [.option], axisLock: .vertical, isAbletonZoomRemap: true)))

        let discreteMouse = processor.process(
            deltaX: 0, deltaY: 1,
            isContinuous: false,
            phase: .none,
            momentumPhase: .none,
            modifiers: [.command],
            settings: settings
        )
        #expect(discreteMouse == .passThrough)
    }

    @Test("AppSettings decodes partial legacy JSON and persists cleared nil shortcut across relaunch")
    func forwardCompatibleSettingsDecodingAndNilShortcutRoundTrip() throws {
        let partialJSON = Data(#"{"zoomSensitivity": 2.2, "invertPinchDirection": true}"#.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: partialJSON)
        #expect(decoded.zoomSensitivity == 2.2)
        #expect(decoded.invertPinchDirection == true)
        #expect(decoded.axisLockMode == AppSettings.default.axisLockMode)
        #expect(decoded.zoomCenterShortcut == .defaultZoomCenterToggle)

        var cleared = AppSettings.default
        cleared.zoomCenterShortcut = nil
        let encoded = try JSONEncoder().encode(cleared)
        let reloaded = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(reloaded.zoomCenterShortcut == nil)
    }
}
