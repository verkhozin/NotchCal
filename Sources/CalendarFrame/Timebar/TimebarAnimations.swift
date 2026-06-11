import SwiftUI

/// All springs that drive the bar's open/close motion in one place. The
/// scroll controller owns its own settle/commit/return-to-now springs, and
/// the bar-state controller owns the 200ms ease that drives visibility
/// transitions — both intentionally local because they're only used inside
/// those subsystems. Everything here is what `ContentView` itself triggers
/// when the user double-taps or when `barController.state` flips.
enum TimebarAnimations {
    /// Double-tap expand/collapse: zooms the px-per-hour scale and resnaps
    /// the scroll offset to the new natural anchor.
    static func toggle(willExpand: Bool) -> Animation {
        willExpand
            ? .spring(response: 0.42, dampingFraction: 0.7)
            : .spring(response: 0.42, dampingFraction: 0.85)
    }

    /// Master spring on `stickProgress` — drives the bar's overall
    /// open/close (events, glow, fades). Quick and lightly bouncy: the
    /// underlying motion should feel snappy, not theatrical.
    static func master(willExpand: Bool) -> Animation {
        willExpand
            ? .spring(response: 0.20, dampingFraction: 0.72)
            : .spring(response: 0.20, dampingFraction: 0.95)
    }

    /// Bouncy companion spring on `bouncyProgress` — slower than the master
    /// with enough underdamping to overshoot ~11% past 1 then settle in one
    /// visible perlet. Tuned for "Apple subtle": palki and titles read off
    /// this progress for their bounce amplitude, so the pop is unmistakable
    /// but never theatrical. On collapse a calm spring — bounce is an
    /// opening flourish only.
    static func bouncy(willExpand: Bool) -> Animation {
        willExpand
            ? .spring(response: 0.36, dampingFraction: 0.58)
            : .spring(response: 0.22, dampingFraction: 0.95)
    }
}
