import Foundation

/// One event paired with the lane index it was placed in by `assignLanes`.
struct LaneAssignment {
    let event: TimebarEvent
    let lane: Int
}

/// Greedy first-fit lane assignment: sort by start, place each event in the
/// lowest-indexed lane whose previous event has already ended. Events on the
/// same lane never overlap; events on different lanes do. Returns the
/// per-event assignments along with the total number of lanes used.
func assignLanes(_ events: [TimebarEvent]) -> ([LaneAssignment], Int) {
    let sorted = events.sorted { $0.startHour < $1.startHour }
    var laneEnds: [Double] = []
    var result: [LaneAssignment] = []
    result.reserveCapacity(sorted.count)

    for event in sorted {
        var assignedLane = -1
        for (i, end) in laneEnds.enumerated() where end <= event.startHour {
            assignedLane = i
            break
        }
        if assignedLane == -1 {
            assignedLane = laneEnds.count
            laneEnds.append(event.endHour)
        } else {
            laneEnds[assignedLane] = event.endHour
        }
        result.append(LaneAssignment(event: event, lane: assignedLane))
    }
    return (result, laneEnds.count)
}
