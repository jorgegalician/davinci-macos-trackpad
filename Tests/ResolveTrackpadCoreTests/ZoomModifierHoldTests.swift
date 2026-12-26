import Testing
@testable import ResolveTrackpadCore

/// Models what was measured against macOS 15 and DaVinci Resolve 21.1.1:
/// - every posted event overwrites the system modifier state with its own flags, scrolls included;
/// - Resolve anchors a zoom at the pointer only between an Option key-down and key-up.
private struct SystemModel {
    var systemDown: Set<ZoomModifier> = []
    var resolveSeesKey: Set<ZoomModifier> = []
    var scrollsAtPointer: [Bool] = []
    var hold = ZoomModifierHold()

    mutating func emit(_ command: SyntheticZoomScroll, pressesKey: Bool = true) {
        let steps = hold.steps(
            for: command.modifier,
            isTerminal: command.phase.isTerminal,
            pressesKey: pressesKey
        )
        for step in steps {
            switch step {
            case let .press(modifier):
                systemDown.insert(modifier)
                resolveSeesKey.insert(modifier)
            case .scroll:
                systemDown.insert(command.modifier)
                scrollsAtPointer.append(resolveSeesKey.contains(command.modifier))
            case let .release(modifier):
                systemDown.remove(modifier)
                resolveSeesKey.remove(modifier)
            }
        }
    }

    /// The watchdog, or a gesture/focus reset.
    mutating func releaseHeldModifier() {
        if let modifier = hold.release() {
            systemDown.remove(modifier)
            resolveSeesKey.remove(modifier)
        }
    }

    mutating func pinch(
        engine: ZoomEngine = .continuousTrackpad,
        page: ResolvePage = .edit,
        pressesKey: Bool = true,
        restBeforeLift: Bool = false
    ) {
        var settings = AppSettings()
        settings.zoomEngine = engine
        var processor = PinchZoomProcessor()
        for phase in [GesturePhase.began, .changed, .changed, .ended] {
            if phase == .ended && restBeforeLift { releaseHeldModifier() }
            let decision = processor.process(
                magnification: phase == .ended ? 0 : 0.05,
                phase: phase,
                isShiftHeld: false,
                activePage: page,
                settings: settings
            )
            if case let .emit(command) = decision {
                emit(command, pressesKey: pressesKey)
            }
        }
        releaseHeldModifier()
    }
}

@Suite("Zoom modifier hold")
struct ZoomModifierHoldTests {
    @Test("Every pinch zooms around the pointer, not only the first", arguments: ZoomEngine.allCases)
    func consecutivePinchesStayAnchored(engine: ZoomEngine) {
        var system = SystemModel()
        for _ in 0..<3 {
            system.pinch(engine: engine)
            #expect(system.systemDown.isEmpty, "Option must not stay stuck down after a pinch")
        }
        #expect(system.scrollsAtPointer.count >= 9)
        #expect(system.scrollsAtPointer.allSatisfy { $0 })
    }

    @Test("Resting the fingers until the watchdog fires does not break the next pinch")
    func restBeforeLiftStaysAnchored() {
        var system = SystemModel()
        system.pinch(restBeforeLift: true)
        #expect(system.systemDown.isEmpty)
        system.pinch()
        #expect(system.scrollsAtPointer.allSatisfy { $0 })
    }

    @Test("The key-up is posted after the terminal scroll")
    func terminalOrdering() {
        var hold = ZoomModifierHold()
        #expect(hold.steps(for: .option, isTerminal: false, pressesKey: true) == [.press(.option), .scroll])
        #expect(hold.steps(for: .option, isTerminal: false, pressesKey: true) == [.scroll])
        #expect(hold.steps(for: .option, isTerminal: true, pressesKey: true) == [.scroll, .release(.option)])
        #expect(hold.owned == nil)
    }

    @Test("A lone terminal scroll after the watchdog fired is still bracketed by the key")
    func loneTerminalIsBracketed() {
        var hold = ZoomModifierHold()
        #expect(hold.steps(for: .option, isTerminal: true, pressesKey: true)
            == [.press(.option), .scroll, .release(.option)])
    }

    @Test("A stale Option in the system state neither blocks the key-down nor survives the pinch")
    func staleSystemStateRecovers() {
        var system = SystemModel()
        system.systemDown = [.option]
        system.pinch()
        #expect(system.scrollsAtPointer.allSatisfy { $0 })
        #expect(system.systemDown.isEmpty)
    }

    @Test("The user's own Shift is never pressed or released")
    func physicalShiftIsPreserved() {
        var hold = ZoomModifierHold()
        #expect(hold.steps(for: .shift, isTerminal: false, pressesKey: false) == [.scroll])
        #expect(hold.steps(for: .shift, isTerminal: true, pressesKey: false) == [.scroll])
        #expect(hold.release() == nil)
    }

    @Test("Flag-only scrolls (Fusion Command, or Option sync off) do not leave the modifier stuck")
    func flagOnlyScrollsAreCleared() {
        var system = SystemModel()
        system.pinch(page: .fusion, pressesKey: false)
        #expect(system.systemDown.isEmpty)
        system.pinch(pressesKey: false)
        #expect(system.systemDown.isEmpty)
    }
}
