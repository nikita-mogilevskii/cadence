import Foundation
import Testing
@testable import CadenceKit

@Suite("WidgetSettings")
struct WidgetSettingsTests {

    let size = CGSize(width: 300, height: 400)
    /// One 1920x1080 screen with its origin at zero.
    let oneScreen = [CGRect(x: 0, y: 0, width: 1920, height: 1080)]

    @Test func defaultsAreHiddenAtDesktopLevel() {
        let settings = WidgetSettings()
        #expect(settings.isVisible == false)
        #expect(settings.level == .desktop)
        #expect(settings.origin == nil)
    }

    @Test func roundTripsThroughCodable() throws {
        var settings = WidgetSettings()
        settings.isVisible = true
        settings.level = .floating
        settings.origin = CGPoint(x: 120, y: 340)
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(WidgetSettings.self, from: data) == settings)
    }

    // MARK: clampedOrigin

    @Test func originFullyOnScreenIsUnchanged() {
        let origin = CGPoint(x: 100, y: 100)
        #expect(WidgetSettings.clampedOrigin(origin, size: size,
                                             visibleFrames: oneScreen) == origin)
    }

    @Test func nilOriginStaysNil() {
        // nil means "never positioned"; the controller picks a default.
        #expect(WidgetSettings.clampedOrigin(nil, size: size, visibleFrames: oneScreen) == nil)
    }

    @Test func originOffTheRightEdgeIsPulledBack() {
        let clamped = WidgetSettings.clampedOrigin(CGPoint(x: 1900, y: 100),
                                                   size: size, visibleFrames: oneScreen)
        #expect(clamped == CGPoint(x: 1620, y: 100))   // 1920 - 300
    }

    @Test func originOffTheTopIsPulledBack() {
        let clamped = WidgetSettings.clampedOrigin(CGPoint(x: 100, y: 1000),
                                                   size: size, visibleFrames: oneScreen)
        #expect(clamped == CGPoint(x: 100, y: 680))    // 1080 - 400
    }

    @Test func negativeOriginIsPulledBack() {
        let clamped = WidgetSettings.clampedOrigin(CGPoint(x: -500, y: -500),
                                                   size: size, visibleFrames: oneScreen)
        #expect(clamped == CGPoint(x: 0, y: 0))
    }

    @Test func originOnASecondScreenIsKept() {
        // Unplugging a monitor must not teleport the widget, but leaving it on a
        // screen that is still attached must not move it either.
        let twoScreens = [CGRect(x: 0, y: 0, width: 1920, height: 1080),
                          CGRect(x: 1920, y: 0, width: 1920, height: 1080)]
        let origin = CGPoint(x: 2000, y: 200)
        #expect(WidgetSettings.clampedOrigin(origin, size: size,
                                             visibleFrames: twoScreens) == origin)
    }

    @Test func originOnADisconnectedScreenFallsBackToTheFirst() {
        let origin = CGPoint(x: 2000, y: 200)
        let clamped = WidgetSettings.clampedOrigin(origin, size: size,
                                                   visibleFrames: oneScreen)
        #expect(clamped == CGPoint(x: 1620, y: 200))
    }

    @Test func noScreensLeavesTheOriginAlone() {
        // Nothing sensible to clamp to; do not invent a position.
        let origin = CGPoint(x: 2000, y: 200)
        #expect(WidgetSettings.clampedOrigin(origin, size: size, visibleFrames: []) == origin)
    }

    // MARK: persistence

    func makeStore() -> (WidgetSettingsStore, UserDefaults) {
        let suite = "cadence-widget-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (WidgetSettingsStore(defaults: defaults), defaults)
    }

    @Test func freshStoreUsesDefaults() {
        let (store, _) = makeStore()
        #expect(store.settings == WidgetSettings())
    }

    @Test func settingsPersistAcrossInstances() {
        let (store, defaults) = makeStore()
        store.settings.isVisible = true
        store.settings.level = .floating
        store.settings.origin = CGPoint(x: 42, y: 43)
        #expect(WidgetSettingsStore(defaults: defaults).settings == store.settings)
    }

    @Test func corruptStoredDataFallsBackToDefaults() {
        let (_, defaults) = makeStore()
        defaults.set(Data("not json".utf8), forKey: WidgetSettingsStore.storageKey)
        #expect(WidgetSettingsStore(defaults: defaults).settings == WidgetSettings())
    }
}
