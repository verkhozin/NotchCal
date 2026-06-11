import AppKit
import Combine

/// Owns the menu-bar status item and bridges its commands to the overlay
/// panel and the calendar source. With the app running as `.accessory`
/// (no Dock icon), this status item is the only surface the user has to
/// quit, hide the timeline, or recover from a denied calendar permission.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private weak var panel: NSWindow?
    private let calendarSource: CalendarSource
    private let statusItem: NSStatusItem
    private var stateObservation: AnyCancellable?
    private var isPanelVisible: Bool = true

    private let visibilityItem = NSMenuItem(
        title: "Hide Timeline",
        action: nil,
        keyEquivalent: ""
    )

    private let calendarStatusItem: NSMenuItem = {
        let item = NSMenuItem(title: "Calendar: …", action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }()

    private let calendarActionItem = NSMenuItem(
        title: "Request Calendar Access",
        action: nil,
        keyEquivalent: ""
    )

    init(panel: NSWindow, calendarSource: CalendarSource) {
        self.panel = panel
        self.calendarSource = calendarSource
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        configureStatusButton()
        configureMenu()

        // Reflect permission flow transitions in the menu without waiting
        // for the user to re-open it (e.g. the initial Allow/Don't Allow
        // dialog flips us idle → requesting → granted/denied).
        stateObservation = calendarSource.$accessState
            .receive(on: RunLoop.main)
            .sink { [weak self] newState in
                self?.refreshCalendarMenuItems(for: newState)
            }
        refreshCalendarMenuItems(for: calendarSource.accessState)
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.image = NSImage(
            systemSymbolName: "calendar.day.timeline.left",
            accessibilityDescription: "Calendar as Frame"
        )
        button.image?.isTemplate = true
    }

    private func configureMenu() {
        let menu = NSMenu()
        menu.delegate = self

        visibilityItem.target = self
        visibilityItem.action = #selector(toggleVisibility)
        menu.addItem(visibilityItem)
        menu.addItem(.separator())

        menu.addItem(calendarStatusItem)
        calendarActionItem.target = self
        calendarActionItem.action = #selector(handleCalendarAction)
        menu.addItem(calendarActionItem)
        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "Quit Calendar as Frame",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        menu.addItem(quit)

        statusItem.menu = menu
    }

    // MARK: - NSMenuDelegate

    /// EventKit doesn't notify on permission flips, so re-poll the
    /// authorization status each time the menu opens — that's the most
    /// natural "user just came back from System Settings" trigger.
    func menuWillOpen(_ menu: NSMenu) {
        calendarSource.refreshAuthorizationStatus()
        refreshCalendarMenuItems(for: calendarSource.accessState)
    }

    // MARK: - Actions

    @objc private func toggleVisibility() {
        guard let panel = panel else { return }
        if isPanelVisible {
            panel.orderOut(nil)
            isPanelVisible = false
            visibilityItem.title = "Show Timeline"
        } else {
            panel.makeKeyAndOrderFront(nil)
            isPanelVisible = true
            visibilityItem.title = "Hide Timeline"
        }
    }

    @objc private func handleCalendarAction() {
        switch calendarSource.accessState {
        case .idle:
            Task { await calendarSource.requestAccess() }
        case .denied:
            // Once denied, EventKit caches the answer and never re-prompts;
            // the only recovery path is the System Settings pane.
            openCalendarPrivacySettings()
        case .granted:
            Task { await calendarSource.reload() }
        case .requesting:
            break
        }
    }

    // MARK: - Helpers

    private func refreshCalendarMenuItems(for state: CalendarSource.AccessState) {
        switch state {
        case .idle:
            calendarStatusItem.title = "Calendar: not requested"
            calendarActionItem.title = "Request Calendar Access"
            calendarActionItem.isEnabled = true
        case .requesting:
            calendarStatusItem.title = "Calendar: requesting…"
            calendarActionItem.title = "Requesting…"
            calendarActionItem.isEnabled = false
        case .granted:
            calendarStatusItem.title = "Calendar: connected"
            calendarActionItem.title = "Refresh Events Now"
            calendarActionItem.isEnabled = true
        case .denied:
            calendarStatusItem.title = "Calendar: access denied"
            calendarActionItem.title = "Open Privacy Settings…"
            calendarActionItem.isEnabled = true
        }
    }

    private func openCalendarPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }
}
