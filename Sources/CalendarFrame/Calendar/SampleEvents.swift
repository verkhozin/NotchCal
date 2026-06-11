import SwiftUI

/// Fallback timeline shown when EventKit access has not yet been granted (or
/// has been denied). Lets the dev cycle and the pre-permission UX show
/// *something* on the bar instead of an empty timeline.
enum SampleEvents {
    static let today: [TimebarEvent] = [
        .init(title: "Late writing",  startHour: 0.0,  endHour: 0.75, color: Color(red: 0.30, green: 0.55, blue: 0.95)),
        .init(title: "Snack",         startHour: 1.25, endHour: 1.5,  color: Color(red: 0.95, green: 0.65, blue: 0.20)),
        .init(title: "Code review",   startHour: 2.5,  endHour: 3.25, color: Color(red: 0.85, green: 0.30, blue: 0.55)),
        .init(title: "Quick task",    startHour: 4.0,  endHour: 4.25, color: Color(red: 0.40, green: 0.85, blue: 0.55)),
        .init(title: "Walk",          startHour: 5.0,  endHour: 5.5,  color: Color(red: 0.55, green: 0.90, blue: 0.40)),
        .init(title: "Coffee",        startHour: 6.0,  endHour: 6.25, color: Color(red: 0.65, green: 0.40, blue: 0.20)),
        .init(title: "Read",          startHour: 6.75, endHour: 7.25, color: Color(red: 0.85, green: 0.50, blue: 0.30)),
        .init(title: "Email",         startHour: 7.5,  endHour: 8.0,  color: Color(red: 0.45, green: 0.85, blue: 0.95)),
        .init(title: "Deep work",     startHour: 8.0,  endHour: 9.5,  color: Color(red: 0.20, green: 0.60, blue: 1.00)),
        .init(title: "Pair session",  startHour: 8.75, endHour: 9.25, color: Color(red: 0.50, green: 0.80, blue: 0.40)),
        .init(title: "Standup",       startHour: 9.75, endHour: 10.0, color: Color(red: 1.00, green: 0.55, blue: 0.10)),
        .init(title: "Design review", startHour: 11.0, endHour: 12.0, color: Color(red: 0.85, green: 0.30, blue: 0.90)),
        .init(title: "Mentor sync",   startHour: 11.5, endHour: 12.5, color: Color(red: 0.30, green: 0.75, blue: 0.65)),
        .init(title: "Lunch",         startHour: 13.0, endHour: 14.0, color: Color(red: 0.20, green: 0.90, blue: 0.45)),
        .init(title: "Phone call",    startHour: 13.5, endHour: 14.25, color: Color(red: 0.95, green: 0.40, blue: 0.55)),
        .init(title: "Group sync",    startHour: 14.0, endHour: 15.0, color: Color(red: 0.60, green: 0.45, blue: 0.95)),
        .init(title: "Brainstorm",    startHour: 14.0, endHour: 14.75, color: Color(red: 0.95, green: 0.65, blue: 0.20)),
        .init(title: "1:1 Tom",       startHour: 15.5, endHour: 16.0, color: Color(red: 1.00, green: 0.85, blue: 0.15)),
        .init(title: "Planning",      startHour: 17.0, endHour: 18.5, color: Color(red: 0.10, green: 0.85, blue: 0.95)),
        .init(title: "Email",         startHour: 17.5, endHour: 18.0, color: Color(red: 0.85, green: 0.50, blue: 0.30)),
        .init(title: "Dinner",        startHour: 20.0, endHour: 21.0, color: Color(red: 1.00, green: 0.30, blue: 0.55)),
        .init(title: "Reading",       startHour: 20.5, endHour: 21.5, color: Color(red: 0.45, green: 0.60, blue: 0.85)),
    ]
}
