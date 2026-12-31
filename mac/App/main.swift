import AppKit

/// Draws the live display, 30 times each second, at the size of the window.
final class TachView: NSView {
    private let model = LiveModel()
    private var timer: Timer?
    private var ticks = 0

    override var isOpaque: Bool { true }

    // The view gives its layer a bitmap, and has no `draw(_:)`. AppKit renders `draw(_:)` with
    // Metal, which used 355 MB of graphics buffers for this small view.
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let pixels = window?.backingScaleFactor ?? 2
        layer?.contentsScale = pixels
        layer?.contents = renderImage(size: bounds.size, pixels: pixels,
                                      space: window?.colorSpace?.cgColorSpace, model.draw)
    }

    func start() {
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        model.sample()  // this only sets the start of the first window
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.003
        RunLoop.main.add(timer, forMode: .common)  // also runs while the user resizes the window
        self.timer = timer
    }

    private func tick() {
        ticks += 1
        // When no one can see the window, keep the history at 10 Hz and do not draw.
        let visible = window?.occlusionState.contains(.visible) ?? false
        guard visible || ticks % 3 == 0 else { return }
        model.sample()
        if visible { needsDisplay = true }
    }

    // VoiceOver reads the numbers.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }
    override func accessibilityLabel() -> String? {
        Row.allCases.map { "\($0.label) \(model.number($0) ?? "no data")" }.joined(separator: ", ")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMenu()
        let view = TachView()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 272),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Tach"
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .black
        window.contentMinSize = NSSize(width: 200, height: 120)
        // A small margin, so that the round corners of the window do not cut the frames.
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 272))
        view.frame = NSRect(x: 0, y: 6, width: 474, height: 266)
        view.autoresizingMask = [.width, .height]
        content.addSubview(view)
        window.contentView = content
        window.center()
        window.setFrameAutosaveName("Tach")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        view.start()

        // App Nap would stop the samples while the window is hidden. The Mac can still sleep.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Live charts")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func makeMenu() -> NSMenu {
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let item = NSMenuItem(), menu = NSMenu(title: title)
            menu.items = items
            item.submenu = menu
            return item
        }
        let main = NSMenu()
        main.items = [
            submenu("Tach", [
                NSMenuItem(title: "About Tach", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""),
                .separator(),
                NSMenuItem(title: "Hide Tach", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
                NSMenuItem(title: "Quit Tach", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
            ]),
            submenu("Window", [
                NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
                NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"),
                NSMenuItem(title: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""),
            ]),
        ]
        return main
    }
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.regular)
NSApplication.shared.run()
