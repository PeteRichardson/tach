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

    @Test func theWindowHasNoTitleBarButStillResizesAndCloses() {
        let window = ChartWindow(defaults: defaults)
        #expect(window.contentRect(forFrameRect: window.frame) == window.frame, "the charts fill the window")
        #expect(window.titleVisibility == .hidden)
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            #expect(window.standardWindowButton(button)?.isHidden ?? true)
        }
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

    /// Records the drags, because a real one waits for the mouse.
    private final class DragRecorder: ChartWindow {
        var drags = 0
        override func performDrag(with event: NSEvent) { drags += 1 }
    }

    @Test("the app moves the window, from the charts and from the hidden title bar",
          arguments: [  // the window is 480 x 272 points; its title bar is the top 28
            (NSPoint(x: 90, y: 150), 1), (NSPoint(x: 90, y: 271), 1),
            (NSPoint(x: 478, y: 150), 0), (NSPoint(x: 472, y: 8), 0),  // an edge and a corner resize it
          ])
    func dragsFromEachPoint(point: NSPoint, drags: Int) throws {
        let window = DragRecorder(defaults: defaults)
        window.alphaValue = 0
        window.orderFrontRegardless()  // a window that is not on the screen gets no mouse events
        defer { window.close() }
        func click(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        // In the title bar, macOS can wait for the next mouse event after the press. Without a
        // mouse, as in CI, that wait has no end.
        NSApplication.shared.postEvent(try click(.leftMouseUp), atStart: false)
        window.sendEvent(try click(.leftMouseDown))
        #expect(window.drags == drags)
        #expect(!window.isMovable)  // the drag of macOS loses the cursor between two monitors
    }
}
