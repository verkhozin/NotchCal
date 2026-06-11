import Foundation

/// App-wide developer switches.
enum AppConfig {
    /// When true, the timebar always renders `SampleEvents` and the app never
    /// touches EventKit (no permission prompt, no live data). Useful for demo
    /// recordings. Flip back to false to restore real calendar data.
    static let forceMockEvents = false
}
