import CoreGraphics
import Foundation

/// Format a fractional hour (e.g. 9.5) as `H:MM` clock notation (`9:30`).
/// Wraps hours to 0…23 and minutes to 0…59 so callers can pass any real
/// number without worrying about overflow or negatives.
func formatHourMinute(_ hour: Double) -> String {
    let total = Int((hour * 60.0).rounded())
    let h = ((total / 60) % 24 + 24) % 24
    let m = ((total % 60) + 60) % 60
    return String(format: "%d:%02d", h, m)
}

/// GLSL-style smoothstep: 0 below `edge0`, 1 above `edge1`, a cubic Hermite
/// ease (3t² − 2t³) in between. Used everywhere we want a calmer transition
/// than a straight linear ramp.
func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
    guard edge1 > edge0 else { return x >= edge1 ? 1 : 0 }
    let t = max(0, min(1, (x - edge0) / (edge1 - edge0)))
    return t * t * (3 - 2 * t)
}
