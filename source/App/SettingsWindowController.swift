import AppKit

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private(set) var window: NSWindow?

    func updateTitle() { window?.title = localized("Telegram Focus — Settings") }

    func show(makeContent: () -> NSViewController) {
        if window == nil {
            let created = NSWindow(contentViewController: makeContent())
            created.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            created.setContentSize(NSSize(width: 1060, height: 790))
            created.minSize = NSSize(width: 960, height: 680)
            created.isReleasedWhenClosed = false
            created.center()
            window = created
            updateTitle()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}
