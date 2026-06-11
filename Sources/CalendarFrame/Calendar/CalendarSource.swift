import Foundation
import SwiftUI
import EventKit

/// Live source of the user's calendar events for today. Wraps `EKEventStore`,
/// owns the permission request, and republishes events as `TimebarEvent`s.
///
/// Lifecycle: created once by the app delegate at launch (app scope, so the
/// menu-bar controller can drive it without going through SwiftUI state),
/// kicks off the access prompt on init, listens for `EKEventStoreChanged` so
/// edits made elsewhere (Calendar.app, iCloud sync, etc.) refresh the bar
/// without a restart, and re-fetches at the next midnight so the bar rolls
/// over to the new day on its own.
@MainActor
final class CalendarSource: ObservableObject {
    enum AccessState {
        case idle
        case requesting
        case granted
        case denied
    }

    @Published private(set) var todayEvents: [TimebarEvent] = []
    @Published private(set) var accessState: AccessState = .idle

    private let store = EKEventStore()
    private var changeObserver: NSObjectProtocol?
    private var midnightWork: DispatchWorkItem?

    init() {
        // In mock mode the bar renders SampleEvents only, so don't touch
        // EventKit at all — no permission prompt during demo recordings.
        guard !AppConfig.forceMockEvents else { return }
        observeStoreChanges()
        Task { await requestAccess() }
    }

    deinit {
        if let observer = changeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        midnightWork?.cancel()
    }

    private func observeStoreChanges() {
        changeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: store,
            queue: .main
        ) { [weak self] _ in
            Task { [weak self] in await self?.reload() }
        }
    }

    /// Trigger the system permission flow. On a fresh install this surfaces
    /// the native consent dialog; if the user has previously chosen, EventKit
    /// short-circuits and returns the cached answer without re-prompting — so
    /// the menu controller takes the user to System Settings in the denied
    /// case rather than calling this again.
    func requestAccess() async {
        accessState = .requesting
        do {
            let granted: Bool
            if #available(macOS 14, *) {
                granted = try await store.requestFullAccessToEvents()
            } else {
                granted = try await store.requestAccess(to: .event)
            }
            accessState = granted ? .granted : .denied
            if granted {
                await reload()
            }
        } catch {
            accessState = .denied
        }
    }

    /// Re-read EventKit's current authorization status and sync `accessState`
    /// to match. EventKit emits no notification when the user flips the
    /// permission in System Settings, so the menu controller polls this each
    /// time its menu opens — the most natural "user just came back" trigger.
    func refreshAuthorizationStatus() {
        let status = EKEventStore.authorizationStatus(for: .event)
        let newState: AccessState
        switch status {
        case .notDetermined:
            newState = .idle
        case .fullAccess:
            newState = .granted
        case .denied, .restricted, .writeOnly:
            // Write-only doesn't let us read events, so for our purposes it's
            // indistinguishable from denied.
            newState = .denied
        @unknown default:
            newState = .denied
        }
        guard newState != accessState else { return }
        accessState = newState
        if newState == .granted {
            Task { await reload() }
        }
    }

    /// Refetch today's events. Safe to call from any context; runs on main.
    func reload() async {
        guard accessState == .granted else { return }
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: Date())
        guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { return }

        let predicate = store.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: nil)
        let raw = store.events(matching: predicate)
        let mapped = raw.compactMap { TimebarEvent(from: $0, on: dayStart) }
        todayEvents = mapped.sorted { $0.startHour < $1.startHour }
        scheduleMidnightRefresh()
    }

    /// Schedule a single fire at the next midnight so the bar rolls over.
    /// Each `reload()` reschedules so we never accumulate stale work items.
    private func scheduleMidnightRefresh() {
        midnightWork?.cancel()
        let cal = Calendar.current
        guard let nextMidnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) else {
            return
        }
        let interval = nextMidnight.timeIntervalSinceNow
        guard interval > 0 else { return }

        let work = DispatchWorkItem { [weak self] in
            Task { [weak self] in await self?.reload() }
        }
        midnightWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: work)
    }
}

extension TimebarEvent {
    /// Convert an `EKEvent` to a bar segment for the day starting at
    /// `dayStart`. Returns nil for events that don't intersect the day,
    /// for all-day events (V1 has no all-day visualization yet), and for
    /// degenerate zero-duration events.
    init?(from ekEvent: EKEvent, on dayStart: Date) {
        guard !ekEvent.isAllDay else { return nil }
        let cal = Calendar.current
        guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { return nil }
        let clampedStart = max(ekEvent.startDate, dayStart)
        let clampedEnd = min(ekEvent.endDate, dayEnd)
        guard clampedEnd > clampedStart else { return nil }

        let startHour = clampedStart.timeIntervalSince(dayStart) / 3600.0
        let endHour = clampedEnd.timeIntervalSince(dayStart) / 3600.0

        let color: Color
        if let cg = ekEvent.calendar?.cgColor {
            color = Color(cgColor: cg)
        } else {
            color = Color(red: 0.30, green: 0.55, blue: 0.95)
        }

        self.init(
            title: ekEvent.title ?? "(no title)",
            startHour: startHour,
            endHour: endHour,
            color: color,
            eventIdentifier: ekEvent.eventIdentifier
        )
    }
}
