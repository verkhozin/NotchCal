import SwiftUI

struct TimebarEvent: Identifiable {
    let id = UUID()
    var title: String
    var startHour: Double
    var endHour: Double
    var color: Color
    /// EventKit identifier when the event came from the user's calendars.
    /// Nil for synthetic/sample events. Lets click-to-open in Calendar.app
    /// target the exact event later, instead of just the date.
    var eventIdentifier: String? = nil
}

/// Notch geometry expressed in the receiving TimebarView's local coordinate
/// space. `xRange` is the horizontal slice the notch occupies on the bar
/// (already corrected for the carousel's scroll offset by the parent),
/// `bottomY` is the y at which the notch's lower edge ends — i.e. the
/// smallest y where pixels inside `xRange` are visible again. Used by the
/// title pass to clamp event titles whose text claim would otherwise be
/// hidden by the notch hardware. nil on displays without a notch.
struct NotchOverlay: Equatable {
    var xRange: ClosedRange<CGFloat>
    var bottomY: CGFloat
}
