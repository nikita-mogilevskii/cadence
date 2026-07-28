import Foundation
import CoreGraphics
import Combine

/// Where the desktop widget sits in the window stack.
public enum WidgetLevel: String, Codable, Sendable, CaseIterable {
    /// Above the wallpaper, below application windows. The glance placement.
    case desktop
    /// Above everything. A HUD, for when the widget is being actively watched.
    case floating

    public var label: String {
        switch self {
        case .desktop: return "Behind windows"
        case .floating: return "Always on top"
        }
    }
}

/// Per-machine window chrome for the desktop widget.
///
/// Deliberately NOT in board.json: this is local UI state, and the CLI has no
/// business reading or writing it. Dragging the panel would otherwise wake the
/// file watcher on every frame.
public struct WidgetSettings: Codable, Equatable, Sendable {
    public var isVisible: Bool
    public var level: WidgetLevel
    public var origin: CGPoint?     // nil = never positioned

    public init(isVisible: Bool = false,
                level: WidgetLevel = .desktop,
                origin: CGPoint? = nil) {
        self.isVisible = isVisible
        self.level = level
        self.origin = origin
    }

    /// Keeps a saved origin usable after the display layout changes.
    ///
    /// An origin still fully inside some attached screen is returned untouched,
    /// so a multi-monitor setup does not shuffle the widget on every launch.
    /// Otherwise it is clamped into the first screen. With no screens at all
    /// the origin is returned as-is rather than invented.
    public static func clampedOrigin(_ origin: CGPoint?,
                                     size: CGSize,
                                     visibleFrames: [CGRect]) -> CGPoint? {
        guard let origin else { return nil }
        guard let first = visibleFrames.first else { return origin }
        let fits = visibleFrames.contains { frame in
            frame.contains(CGRect(origin: origin, size: size))
        }
        if fits { return origin }
        let maxX = max(first.minX, first.maxX - size.width)
        let maxY = max(first.minY, first.maxY - size.height)
        return CGPoint(x: min(max(origin.x, first.minX), maxX),
                       y: min(max(origin.y, first.minY), maxY))
    }
}

/// Persists `WidgetSettings` in UserDefaults, mirroring CycleStore's approach.
public final class WidgetSettingsStore: ObservableObject {

    public static let storageKey = "widgetSettings.v1"

    @Published public var settings: WidgetSettings {
        didSet { persist() }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(WidgetSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = WidgetSettings()
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
