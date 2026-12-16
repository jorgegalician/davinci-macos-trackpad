import Foundation

/// Active workspace page inside DaVinci Resolve.
public enum ResolvePage: String, CaseIterable, Codable, Sendable {
    case media = "Media"
    case cut = "Cut"
    case edit = "Edit"
    case fusion = "Fusion"
    case color = "Color"
    case fairlight = "Fairlight"
    case deliver = "Deliver"
    case unknown = "Unknown"

    /// Attempts to match a DaVinci Resolve `Workspace -> Switch to Page` menu item title.
    public static func fromMenuTitle(_ title: String) -> ResolvePage {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "media": return .media
        case "cut": return .cut
        case "edit": return .edit
        case "fusion": return .fusion
        case "color", "colour": return .color
        case "fairlight": return .fairlight
        case "deliver": return .deliver
        default: return .unknown
        }
    }
}
