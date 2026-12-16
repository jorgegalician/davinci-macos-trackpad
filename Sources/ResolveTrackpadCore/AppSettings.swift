import Foundation

public enum ZoomCenter: String, CaseIterable, Codable, Sendable {
    case mousePointer
    case playhead

    public var displayName: String {
        switch self {
        case .mousePointer: return "Mouse Pointer"
        case .playhead: return "Playhead"
        }
    }

    public var toggled: ZoomCenter {
        self == .mousePointer ? .playhead : .mousePointer
    }
}

public enum ZoomEngine: String, CaseIterable, Codable, Sendable {
    case continuousTrackpad
    case discreteWheel

    public var displayName: String {
        switch self {
        case .continuousTrackpad: return "Smooth Trackpad"
        case .discreteWheel: return "Stepped Wheel"
        }
    }
}

public enum FusionPinchBehavior: String, CaseIterable, Codable, Sendable {
    case smartCommandScroll
    case optionScroll
    case passThroughNative

    public var displayName: String {
        switch self {
        case .smartCommandScroll: return "Command + Scroll (Nodes)"
        case .optionScroll: return "Option + Scroll (Standard)"
        case .passThroughNative: return "Native Pass-Through"
        }
    }
}

public enum AxisLockMode: String, CaseIterable, Codable, Sendable {
    case smart
    case strict
    case off

    public var displayName: String {
        switch self {
        case .smart: return "Smart"
        case .strict: return "Strict"
        case .off: return "Off"
        }
    }

    public var descriptionText: String {
        switch self {
        case .smart:
            return "Locks horizontal or vertical glides like Ableton, while allowing deliberate diagonal panning."
        case .strict:
            return "Strictly locks each two-finger swipe and its momentum coast to a single axis."
        case .off:
            return "Leaves Resolve's native 2D scrolling axes unmodified."
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    // Master toggle
    public var isEnabled: Bool = true

    // Pinch-to-Zoom
    public var pinchZoomEnabled: Bool = true
    public var zoomCenter: ZoomCenter = .mousePointer
    public var autoSyncResolveZoomCenter: Bool = true
    public var zoomSensitivity: Double = 1.0
    public var invertPinchDirection: Bool = false
    public var shiftPinchTrackHeight: Bool = true
    public var zoomEngine: ZoomEngine = .continuousTrackpad
    public var syncVirtualOptionKey: Bool = true
    public var fusionPinchBehavior: FusionPinchBehavior = .smartCommandScroll
    public var zoomCenterShortcut: KeyShortcut? = .defaultZoomCenterToggle

    // DAW Scrolling (Ableton-like navigation)
    public var dawScrollEnabled: Bool = true
    public var axisLockMode: AxisLockMode = .smart
    public var horizontalScrollSpeed: Double = 1.35
    public var verticalScrollSpeed: Double = 1.0
    public var invertHorizontalScroll: Bool = false
    public var invertVerticalScroll: Bool = false
    public var abletonCommandScrollZoom: Bool = false

    // Twist to Scrub
    public var twistScrubEnabled: Bool = true
    public var twistSensitivity: Double = 1.0
    public var twistAccelerationEnabled: Bool = true
    public var invertTwistDirection: Bool = false
    public var hapticFeedbackEnabled: Bool = true

    // Double-Tap to Fit
    public var doubleTapFitEnabled: Bool = true
    public var doubleTapHapticEnabled: Bool = true

    // General
    public var showHudNotifications: Bool = true
    public var launchAtLogin: Bool = false

    public init() {}

    public static let `default` = AppSettings()

    enum CodingKeys: String, CodingKey {
        case isEnabled
        case pinchZoomEnabled
        case zoomCenter
        case autoSyncResolveZoomCenter
        case zoomSensitivity
        case invertPinchDirection
        case shiftPinchTrackHeight
        case zoomEngine
        case syncVirtualOptionKey
        case fusionPinchBehavior
        case zoomCenterShortcut
        case dawScrollEnabled
        case axisLockMode
        case horizontalScrollSpeed
        case verticalScrollSpeed
        case invertHorizontalScroll
        case invertVerticalScroll
        case abletonCommandScrollZoom
        case twistScrubEnabled
        case twistSensitivity
        case twistAccelerationEnabled
        case invertTwistDirection
        case hapticFeedbackEnabled
        case doubleTapFitEnabled
        case doubleTapHapticEnabled
        case showHudNotifications
        case launchAtLogin
    }

    /// Forward- and backward-compatible decoding so adding or removing keys in future versions
    /// never wipes the user's saved settings.
    public init(from decoder: any Decoder) throws {
        let defaults = AppSettings.default
        let c = try decoder.container(keyedBy: CodingKeys.self)

        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
        pinchZoomEnabled = try c.decodeIfPresent(Bool.self, forKey: .pinchZoomEnabled) ?? defaults.pinchZoomEnabled
        zoomCenter = try c.decodeIfPresent(ZoomCenter.self, forKey: .zoomCenter) ?? defaults.zoomCenter
        autoSyncResolveZoomCenter = try c.decodeIfPresent(Bool.self, forKey: .autoSyncResolveZoomCenter) ?? defaults.autoSyncResolveZoomCenter
        zoomSensitivity = try c.decodeIfPresent(Double.self, forKey: .zoomSensitivity) ?? defaults.zoomSensitivity
        invertPinchDirection = try c.decodeIfPresent(Bool.self, forKey: .invertPinchDirection) ?? defaults.invertPinchDirection
        shiftPinchTrackHeight = try c.decodeIfPresent(Bool.self, forKey: .shiftPinchTrackHeight) ?? defaults.shiftPinchTrackHeight
        zoomEngine = try c.decodeIfPresent(ZoomEngine.self, forKey: .zoomEngine) ?? defaults.zoomEngine
        syncVirtualOptionKey = try c.decodeIfPresent(Bool.self, forKey: .syncVirtualOptionKey) ?? defaults.syncVirtualOptionKey
        fusionPinchBehavior = try c.decodeIfPresent(FusionPinchBehavior.self, forKey: .fusionPinchBehavior) ?? defaults.fusionPinchBehavior
        if c.contains(.zoomCenterShortcut) {
            zoomCenterShortcut = try c.decodeIfPresent(KeyShortcut.self, forKey: .zoomCenterShortcut)
        } else {
            zoomCenterShortcut = defaults.zoomCenterShortcut
        }

        dawScrollEnabled = try c.decodeIfPresent(Bool.self, forKey: .dawScrollEnabled) ?? defaults.dawScrollEnabled
        axisLockMode = try c.decodeIfPresent(AxisLockMode.self, forKey: .axisLockMode) ?? defaults.axisLockMode
        horizontalScrollSpeed = try c.decodeIfPresent(Double.self, forKey: .horizontalScrollSpeed) ?? defaults.horizontalScrollSpeed
        verticalScrollSpeed = try c.decodeIfPresent(Double.self, forKey: .verticalScrollSpeed) ?? defaults.verticalScrollSpeed
        invertHorizontalScroll = try c.decodeIfPresent(Bool.self, forKey: .invertHorizontalScroll) ?? defaults.invertHorizontalScroll
        invertVerticalScroll = try c.decodeIfPresent(Bool.self, forKey: .invertVerticalScroll) ?? defaults.invertVerticalScroll
        abletonCommandScrollZoom = try c.decodeIfPresent(Bool.self, forKey: .abletonCommandScrollZoom) ?? defaults.abletonCommandScrollZoom

        twistScrubEnabled = try c.decodeIfPresent(Bool.self, forKey: .twistScrubEnabled) ?? defaults.twistScrubEnabled
        twistSensitivity = try c.decodeIfPresent(Double.self, forKey: .twistSensitivity) ?? defaults.twistSensitivity
        twistAccelerationEnabled = try c.decodeIfPresent(Bool.self, forKey: .twistAccelerationEnabled) ?? defaults.twistAccelerationEnabled
        invertTwistDirection = try c.decodeIfPresent(Bool.self, forKey: .invertTwistDirection) ?? defaults.invertTwistDirection
        hapticFeedbackEnabled = try c.decodeIfPresent(Bool.self, forKey: .hapticFeedbackEnabled) ?? defaults.hapticFeedbackEnabled

        doubleTapFitEnabled = try c.decodeIfPresent(Bool.self, forKey: .doubleTapFitEnabled) ?? defaults.doubleTapFitEnabled
        doubleTapHapticEnabled = try c.decodeIfPresent(Bool.self, forKey: .doubleTapHapticEnabled) ?? defaults.doubleTapHapticEnabled

        showHudNotifications = try c.decodeIfPresent(Bool.self, forKey: .showHudNotifications) ?? defaults.showHudNotifications
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin

        clampRanges()
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(isEnabled, forKey: .isEnabled)
        try c.encode(pinchZoomEnabled, forKey: .pinchZoomEnabled)
        try c.encode(zoomCenter, forKey: .zoomCenter)
        try c.encode(autoSyncResolveZoomCenter, forKey: .autoSyncResolveZoomCenter)
        try c.encode(zoomSensitivity, forKey: .zoomSensitivity)
        try c.encode(invertPinchDirection, forKey: .invertPinchDirection)
        try c.encode(shiftPinchTrackHeight, forKey: .shiftPinchTrackHeight)
        try c.encode(zoomEngine, forKey: .zoomEngine)
        try c.encode(syncVirtualOptionKey, forKey: .syncVirtualOptionKey)
        try c.encode(fusionPinchBehavior, forKey: .fusionPinchBehavior)
        // Encode explicit JSON null when unassigned so relaunch preserves the cleared state,
        // while legacy JSON missing the key still decodes to .defaultZoomCenterToggle.
        try c.encode(zoomCenterShortcut, forKey: .zoomCenterShortcut)
        try c.encode(dawScrollEnabled, forKey: .dawScrollEnabled)
        try c.encode(axisLockMode, forKey: .axisLockMode)
        try c.encode(horizontalScrollSpeed, forKey: .horizontalScrollSpeed)
        try c.encode(verticalScrollSpeed, forKey: .verticalScrollSpeed)
        try c.encode(invertHorizontalScroll, forKey: .invertHorizontalScroll)
        try c.encode(invertVerticalScroll, forKey: .invertVerticalScroll)
        try c.encode(abletonCommandScrollZoom, forKey: .abletonCommandScrollZoom)
        try c.encode(twistScrubEnabled, forKey: .twistScrubEnabled)
        try c.encode(twistSensitivity, forKey: .twistSensitivity)
        try c.encode(twistAccelerationEnabled, forKey: .twistAccelerationEnabled)
        try c.encode(invertTwistDirection, forKey: .invertTwistDirection)
        try c.encode(hapticFeedbackEnabled, forKey: .hapticFeedbackEnabled)
        try c.encode(doubleTapFitEnabled, forKey: .doubleTapFitEnabled)
        try c.encode(doubleTapHapticEnabled, forKey: .doubleTapHapticEnabled)
        try c.encode(showHudNotifications, forKey: .showHudNotifications)
        try c.encode(launchAtLogin, forKey: .launchAtLogin)
    }

    public mutating func clampRanges() {
        zoomSensitivity = min(max(zoomSensitivity, 0.2), 3.0)
        horizontalScrollSpeed = min(max(horizontalScrollSpeed, 0.5), 3.0)
        verticalScrollSpeed = min(max(verticalScrollSpeed, 0.5), 3.0)
        twistSensitivity = min(max(twistSensitivity, 0.3), 3.0)
        if let shortcut = zoomCenterShortcut, !shortcut.isValidGlobalShortcut {
            zoomCenterShortcut = .defaultZoomCenterToggle
        }
    }
}
