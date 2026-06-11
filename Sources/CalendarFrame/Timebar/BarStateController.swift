import SwiftUI
import AppKit

/// Drives the bar's visibility/zoom state based on global mouse position
/// and clicks on menu-bar status items. Owns three `NSEvent` monitors:
///
/// - `.mouseMoved` global  — re-evaluates state on every move outside the app
/// - `.mouseMoved` local   — same, but for events inside the app's process
/// - `.leftMouseDown` global — detects clicks on status items so we can
///                             temporarily suppress the overlay while a
///                             system menu is open
///
/// The view subscribes to the published `state` and animates its layout in
/// response — the controller itself runs `withAnimation(.easeInOut)` on the
/// state change so the spring is consistent regardless of which monitor
/// triggered it.
@MainActor
final class BarStateController: ObservableObject {
    @Published private(set) var state: ContentView.BarState = .compact

    /// True once the user has clicked something in the menu-bar "ears"
    /// (a system status item like Control Center, the clock, etc.). While
    /// set, the bar stays hidden no matter where the cursor is. Released
    /// either by returning the cursor to the notch zone, or by the next
    /// click anywhere (which dismisses whatever menu was open).
    private var isSuppressed: Bool = false
    /// True between the suppressing click and the next click. The next
    /// click is the one that dismisses the open menu (either by selecting
    /// an item or clicking outside) — so we schedule the un-suppress on it.
    private var isAwaitingDismissClick: Bool = false
    private var unsuppressWork: DispatchWorkItem?

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var menubarClickMonitor: Any?

    /// Height (from the screen's top edge) that still counts as "inside the
    /// expanded bar" — when the cursor moves past this, the bar collapses.
    /// Set by `start`; remembered so the monitors don't need to reach back
    /// into the view for layout constants.
    private var expandedTotalHeight: CGFloat = 0

    /// Install monitors and seed `state` from the current mouse location.
    /// Idempotent — calling twice does not register the monitors twice.
    func start(expandedTotalHeight: CGFloat) {
        self.expandedTotalHeight = expandedTotalHeight
        recomputeState()
        installMonitors()
    }

    /// Tear down monitors and any pending work. Safe to call multiple times.
    func stop() {
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseMonitor = nil
        }
        if let monitor = menubarClickMonitor {
            NSEvent.removeMonitor(monitor)
            menubarClickMonitor = nil
        }
        unsuppressWork?.cancel()
        unsuppressWork = nil
    }

    private func installMonitors() {
        // Re-install would leak — guard against double-start.
        guard globalMouseMonitor == nil else { return }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor in self?.recomputeState() }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            Task { @MainActor in self?.recomputeState() }
            return event
        }
        menubarClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.handleMouseDown() }
        }
    }

    /// Recompute state from the current global mouse location.
    /// Called both proactively (when monitors fire) and on start.
    private func recomputeState() {
        guard let scr = NSScreen.main else { return }
        let p = NSEvent.mouseLocation

        let menubarBottom = scr.visibleFrame.maxY
        let inMenubarBand = p.y > menubarBottom

        let inNotchHorizontally: Bool = {
            if let left = scr.auxiliaryTopLeftArea, let right = scr.auxiliaryTopRightArea {
                return p.x > left.maxX && p.x < right.minX
            }
            return false
        }()

        // Suppression released only by an explicit return to the notch.
        if isSuppressed {
            if inMenubarBand && inNotchHorizontally {
                isSuppressed = false
            } else {
                if state != .hidden {
                    withAnimation(.easeInOut(duration: 0.20)) {
                        state = .hidden
                    }
                }
                return
            }
        }

        let expandedBottom = scr.frame.maxY - expandedTotalHeight
        let inExpandedZone = p.y > expandedBottom

        let newState: ContentView.BarState
        if inMenubarBand {
            newState = inNotchHorizontally ? .expanded : .hidden
        } else if state == .expanded && inExpandedZone {
            newState = .expanded
        } else {
            newState = .compact
        }

        if newState != state {
            withAnimation(.easeInOut(duration: 0.20)) {
                state = newState
            }
        }
    }

    /// Called from the global `.leftMouseDown` monitor on every click.
    ///
    /// - If we are currently waiting for a dismiss click (i.e. a previous
    ///   click already suppressed us because it opened a menu), this click
    ///   is the one that dismisses the menu — schedule un-suppression after
    ///   a short delay so the menu has time to actually disappear.
    /// - Otherwise, if this click is in the menu bar but outside the notch,
    ///   it's a click on a system status item / menu — suppress our overlay
    ///   and start awaiting the dismiss click.
    private func handleMouseDown() {
        if isAwaitingDismissClick {
            isAwaitingDismissClick = false
            scheduleUnsuppression()
            return
        }

        guard let scr = NSScreen.main else { return }
        let p = NSEvent.mouseLocation
        let inMenubarBand = p.y > scr.visibleFrame.maxY
        guard inMenubarBand else { return }

        let inNotchHorizontally: Bool = {
            if let left = scr.auxiliaryTopLeftArea, let right = scr.auxiliaryTopRightArea {
                return p.x > left.maxX && p.x < right.minX
            }
            return false
        }()
        guard !inNotchHorizontally else { return }

        isSuppressed = true
        isAwaitingDismissClick = true
        unsuppressWork?.cancel()
        unsuppressWork = nil
        if state != .hidden {
            withAnimation(.easeInOut(duration: 0.20)) {
                state = .hidden
            }
        }
    }

    private func scheduleUnsuppression() {
        unsuppressWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isSuppressed = false
            self.recomputeState()
        }
        unsuppressWork = work
        // Give the system menu enough time to actually finish dismissing
        // before we let the bar reappear, otherwise it would briefly overlap
        // the closing animation.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }
}
