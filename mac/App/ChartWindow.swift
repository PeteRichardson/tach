import AppKit

/// A window of only charts: it has no title bar, and the user drags it at any point.
class ChartWindow: NSPanel {
    private static let keepOnTopKey = "KeepOnTop"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init(contentRect: NSRect(x: 0, y: 0, width: 480, height: 272),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "Tach"  // for Mission Control and VoiceOver
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        // `.titled` stays: it gives the round corners, the shadow and the resize edges, which a
        // `.borderless` window does not have.
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        for button in [ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        isMovable = false  // `sendEvent` moves it
        applyKeepOnTop()
    }

    /// The window stays above the windows of other apps, on every Space and over full-screen
    /// apps. The app saves the setting.
    var keepsOnTop: Bool {
        get { defaults.bool(forKey: Self.keepOnTopKey) }
        set {
            defaults.set(newValue, forKey: Self.keepOnTopKey)
            applyKeepOnTop()
        }
    }

    private func applyKeepOnTop() {
        level = keepsOnTop ? .floating : .normal
        collectionBehavior = keepsOnTop ? [.canJoinAllSpaces, .fullScreenAuxiliary] : []
        // Only a non-activating panel shows over the full-screen window of a different app.
        if keepsOnTop {
            styleMask.insert(.nonactivatingPanel)
        } else {
            styleMask.remove(.nonactivatingPanel)
        }
    }

    /// A click on a non-activating panel does not activate the app, and then its menu bar does not
    /// show. The user needs that menu to turn Keep on Top off.
    override func becomeKey() {
        super.becomeKey()
        NSApp.activate()
    }

    /// Moves the window from any point. The built-in ways do not work here: the hidden title bar
    /// still takes the drags at the top of the charts, and such a drag loses the cursor when it goes
    /// to a different monitor. `mouseDown` is too late: it does not get the press that activates
    /// the app.
    override func sendEvent(_ event: NSEvent) {
        // Look before `super`, which can resize the window: the point is for the size at the press.
        let drags = event.type == .leftMouseDown && !isResizeArea(event.locationInWindow)
        super.sendEvent(event)
        if drags { performDrag(with: event) }
    }

    /// The points that must not start a drag, because macOS resizes the window from them: 3 points
    /// at the sides and the bottom, and 10 at each corner, measured on macOS 27. The top edge is not
    /// here: it resizes only when `performDrag` gets the press.
    private func isResizeArea(_ point: NSPoint) -> Bool {
        let x = min(point.x, frame.width - point.x), y = min(point.y, frame.height - point.y)
        return min(x, point.y) < 3.5 || max(x, y) < 10.5
    }

    @objc func toggleKeepOnTop(_ sender: Any?) { keepsOnTop.toggle() }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(toggleKeepOnTop) else { return super.validateMenuItem(item) }
        item.state = keepsOnTop ? .on : .off
        return true
    }
}
