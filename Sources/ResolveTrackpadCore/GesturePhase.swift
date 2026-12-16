import Foundation

/// Semantic representation of trackpad gesture and scroll phases.
///
/// Important: `NSEvent.Phase`, `CGScrollPhase`, and `CGMomentumScrollPhase` all use
/// different integer encodings in macOS SDK headers. Always convert explicitly via the
/// helpers below rather than sharing raw integer values across AppKit and CoreGraphics.
public enum GesturePhase: Equatable, Sendable {
    case none
    case mayBegin
    case began
    case stationary
    case changed
    case ended
    case cancelled

    public var isTerminal: Bool {
        self == .ended || self == .cancelled
    }

    public var isActive: Bool {
        self == .began || self == .changed || self == .stationary
    }

    // MARK: - CoreGraphics CGScrollPhase (CGEventTypes.h)
    // none = 0, began = 1, changed = 2, ended = 4, cancelled = 8, mayBegin = 128

    public static func fromCGScrollPhase(_ rawValue: Int64) -> GesturePhase {
        switch rawValue {
        case 1: return .began
        case 2: return .changed
        case 4: return .ended
        case 8: return .cancelled
        case 128: return .mayBegin
        default: return .none
        }
    }

    public var cgScrollPhaseRawValue: Int64 {
        switch self {
        case .none: return 0
        case .began: return 1
        case .changed, .stationary: return 2
        case .ended: return 4
        case .cancelled: return 8
        case .mayBegin: return 128
        }
    }

    // MARK: - CoreGraphics CGMomentumScrollPhase (CGEventTypes.h)
    // none = 0, begin = 1, continuous = 2, end = 3

    public static func fromCGMomentumPhase(_ rawValue: Int64) -> GesturePhase {
        switch rawValue {
        case 1: return .began
        case 2: return .changed
        case 3: return .ended
        default: return .none
        }
    }

    // MARK: - AppKit NSEvent.Phase bitmask
    // began = 1, stationary = 2, changed = 4, ended = 8, cancelled = 16, mayBegin = 32

    public static func fromNSEventPhaseBits(_ rawBits: UInt) -> GesturePhase {
        if rawBits & 1 != 0 { return .began }
        if rawBits & 4 != 0 { return .changed }
        if rawBits & 8 != 0 { return .ended }
        if rawBits & 16 != 0 { return .cancelled }
        if rawBits & 2 != 0 { return .stationary }
        if rawBits & 32 != 0 { return .mayBegin }
        return .none
    }
}
