import AppKit

/// A window of only charts: it has no title bar, and the user drags it at any point.
final class ChartWindow: NSPanel {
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
        isMovableByWindowBackground = true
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

    @objc func toggleKeepOnTop(_ sender: Any?) { keepsOnTop.toggle() }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(toggleKeepOnTop) else { return super.validateMenuItem(item) }
        item.state = keepsOnTop ? .on : .off
        return true
    }
}
