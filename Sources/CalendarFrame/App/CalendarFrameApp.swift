import SwiftUI
import AppKit

@main
struct CalendarFrameApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: TimebarPanel?
    private var calendarSource: CalendarSource?
    private var menuBarController: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // Calendar source is created at app scope (not inside ContentView)
        // so the menu-bar controller can drive its permission flow and
        // refresh actions without going through SwiftUI state.
        let source = CalendarSource()
        self.calendarSource = source

        guard let screen = NSScreen.main else { return }
        let panel = TimebarPanel(screen: screen)

        let root = ContentView(
            calendarSource: source,
            onContentHeightChange: { [weak panel] height in
                panel?.resizeToContentHeight(height)
            },
            onIgnoresMouseChange: { [weak panel] ignore in
                panel?.ignoresMouseEvents = ignore
            }
        )
        let host = FirstMouseHostingView(rootView: root)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.ignoresMouseEvents = true
        panel.makeKeyAndOrderFront(nil)

        self.panel = panel
        self.menuBarController = MenuBarController(panel: panel, calendarSource: source)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
