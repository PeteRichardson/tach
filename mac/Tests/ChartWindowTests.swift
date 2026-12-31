import AppKit
import Testing

@MainActor @Suite final class ChartWindowTests {
    private let suite = "TachTests-\(UUID().uuidString)"
    private let defaults: UserDefaults

    init() throws { defaults = try #require(UserDefaults(suiteName: suite)) }
    deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

    @Test func keepOnTopFloatsAboveOtherAppsOnEverySpace() {
        let window = ChartWindow(defaults: defaults)
        #expect(window.level == .normal)
        #expect(!window.collectionBehavior.contains(.canJoinAllSpaces))

        window.keepsOnTop = true
        #expect(window.level == .floating)
        #expect(window.collectionBehavior.contains(.canJoinAllSpaces))

        window.keepsOnTop = false
        #expect(window.level == .normal)
        #expect(!window.collectionBehavior.contains(.canJoinAllSpaces))
    }

    @Test func keepOnTopStaysAfterARestart() {
        ChartWindow(defaults: defaults).keepsOnTop = true
        let next = ChartWindow(defaults: defaults)
        #expect(next.keepsOnTop)
        #expect(next.level == .floating)
    }

    @Test func theWindowHasNoTitleBarButStillMovesResizesAndCloses() {
        let window = ChartWindow(defaults: defaults)
        #expect(window.contentRect(forFrameRect: window.frame) == window.frame, "the charts fill the window")
        #expect(window.titleVisibility == .hidden)
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            #expect(window.standardWindowButton(button)?.isHidden ?? true)
        }
        #expect(window.isMovableByWindowBackground)
        #expect(window.styleMask.isSuperset(of: [.resizable, .closable, .miniaturizable]))
        #expect(window.canBecomeKey)
    }

    /// macOS shows only a non-activating panel over the full-screen window of a different app.
    @Test func keepOnTopAlsoShowsOverFullScreenApps() {
        let window = ChartWindow(defaults: defaults)
        #expect(!window.hidesOnDeactivate, "the window stays when a different app is in front")
        #expect(!window.styleMask.contains(.nonactivatingPanel))

        window.keepsOnTop = true
        #expect(window.styleMask.contains(.nonactivatingPanel))
        #expect(window.collectionBehavior.contains(.fullScreenAuxiliary))

        window.keepsOnTop = false
        #expect(!window.styleMask.contains(.nonactivatingPanel))
    }
}
