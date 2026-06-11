import SwiftUI
import AppKit

/// One event's pre-measured title/time block, ready to be placed by the
/// overlay. Carries the horizontal text claim (`x1`, `textRight`) and which
/// text-lane it ended up on after first-fit packing — both feed into the
/// resting-y calculation that the spring animates toward.
struct EventTitleLayout: Identifiable {
    let id: UUID
    let event: TimebarEvent
    let x1: CGFloat
    let titleSize: CGSize
    let timeSize: CGSize
    let textRight: CGFloat
    let textLane: Int
}

/// Pre-measure title/time text for each event using NSFont (so we can do it
/// outside a Canvas `GraphicsContext`), then pack them into text-lanes by
/// horizontal claim overlap. Two events that don't claim the same horizontal
/// slice keep sharing lane 0; events that would collide drop to the next
/// lane down. Mirrors the layout the Canvas pass used to do internally.
fileprivate func computeEventTitleLayouts(
    events: [TimebarEvent],
    barWidth: CGFloat,
    horizontalInset: CGFloat,
    startHour: Double,
    endHour: Double,
    titleFontSize: CGFloat,
    timeFontSize: CGFloat
) -> [EventTitleLayout] {
    let totalHours = endHour - startHour
    guard totalHours > 0, barWidth > horizontalInset * 2 else { return [] }
    let drawWidth = barWidth - horizontalInset * 2
    let pxPerHour = drawWidth / totalHours

    func xFor(_ hour: Double) -> CGFloat {
        horizontalInset + (hour - startHour) * pxPerHour
    }

    let textOffset: CGFloat = 8
    let textBuffer: CGFloat = 8

    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: titleFontSize, weight: .medium)
    ]
    let timeAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: timeFontSize, weight: .regular)
    ]

    struct Pre {
        let event: TimebarEvent
        let x1: CGFloat
        let titleSize: CGSize
        let timeSize: CGSize
        let textRight: CGFloat
    }

    let sorted = events.sorted { $0.startHour < $1.startHour }
    var prelim: [Pre] = []
    prelim.reserveCapacity(sorted.count)
    for event in sorted {
        let x1 = xFor(event.startHour)
        let x2 = xFor(event.endHour)
        guard x2 - x1 > 0.5 else { continue }
        let titleSize = (event.title as NSString).size(withAttributes: titleAttrs)
        let timeStr = formatHourMinute(event.startHour)
            + "–"
            + formatHourMinute(event.endHour)
        let timeSize = (timeStr as NSString).size(withAttributes: timeAttrs)
        let textWidth = max(titleSize.width, timeSize.width)
        let textRight = x1 + textOffset + textWidth + textBuffer
        prelim.append(Pre(
            event: event,
            x1: x1,
            titleSize: titleSize,
            timeSize: timeSize,
            textRight: textRight
        ))
    }

    var laneEnds: [CGFloat] = []
    var result: [EventTitleLayout] = []
    result.reserveCapacity(prelim.count)
    for p in prelim {
        var lane = -1
        for (i, end) in laneEnds.enumerated() where end <= p.x1 {
            lane = i
            break
        }
        if lane == -1 {
            lane = laneEnds.count
            laneEnds.append(p.textRight)
        } else {
            laneEnds[lane] = p.textRight
        }
        result.append(EventTitleLayout(
            id: p.event.id,
            event: p.event,
            x1: p.x1,
            titleSize: p.titleSize,
            timeSize: p.timeSize,
            textRight: p.textRight,
            textLane: lane
        ))
    }
    return result
}

/// SwiftUI overlay that draws each event's title + time + colored connector
/// stem. Lives outside the bar's `.drawingGroup()` so SwiftUI's animation
/// modifiers actually run — when `notchOverlay` shifts under a title (e.g.
/// because the user is scrolling the timeline), the title's resting y
/// changes and the per-row `.animation(.spring, value: rowY)` interpolates
/// smoothly between the lifted and notch-tucked positions instead of
/// snapping. Inside the notch pocket the spring is intentionally
/// underdamped so the word visibly bounces against the notch's bottom edge.
struct TimebarTitlesOverlay: View {
    var events: [TimebarEvent] = []
    var startHour: Double = 0
    var endHour: Double = 24
    var horizontalInset: CGFloat = 0
    var verticalProgress: CGFloat = 0
    /// Slower, more underdamped companion to `verticalProgress`. Drives the
    /// title's overshoot bounce (lift + scale) so event titles visibly pop
    /// past their resting position on open instead of just fading in.
    var bouncyProgress: CGFloat = 0
    var compactHeight: CGFloat = 0
    var notchOverlay: NotchOverlay? = nil
    /// Horizontal slice (in this bar's local coords) occupied by the giant
    /// date glyphs that sit pinned to the bar's left edge. When provided,
    /// titles whose start-x lands inside or just past `upperBound` fade out
    /// so their text doesn't visually crash into the date.
    var dateOverlay: ClosedRange<CGFloat>? = nil

    var body: some View {
        GeometryReader { geo in
            renderRows(width: geo.size.width, height: geo.size.height)
        }
    }

    @ViewBuilder
    private func renderRows(width: CGFloat, height: CGFloat) -> some View {
        let extraSpace = max(0, height - compactHeight)
        let visible = verticalProgress > 0.02 && extraSpace > 12

        if visible {
            let titleFontSize: CGFloat = max(13, min(16, compactHeight * 0.36))
            let timeFontSize: CGFloat = max(11, titleFontSize - 3)
            let titleAlpha = Double(smoothstep(0.10, 0.55, verticalProgress))
            let timeAlpha = Double(smoothstep(0.35, 0.85, verticalProgress))
            let infoRowHeight = titleFontSize + timeFontSize + 14
            let titleLift = titleFontSize + 4
            let liftedRowY = compactHeight + 6 - titleLift
            let notchBottomYClamped = (notchOverlay?.bottomY ?? 0) + 2
            let boundaryTickBottom: CGFloat = max(compactHeight * 0.32, 6)
            // Overshoot for bounce reads off the slower, more underdamped
            // `bouncyProgress` so the connector — and the per-row scale
            // bounce below — gets a clearly visible "pop" on open instead
            // of the master spring's barely-perceptible 4% perlet.
            let bouncyOvershoot = max(0, bouncyProgress - 1)
            let connectorWidth: CGFloat = 1.5 + verticalProgress * 1.6 + bouncyOvershoot * 1.0

            let layouts = computeEventTitleLayouts(
                events: events,
                barWidth: width,
                horizontalInset: horizontalInset,
                startHour: startHour,
                endHour: endHour,
                titleFontSize: titleFontSize,
                timeFontSize: timeFontSize
            )

            ZStack(alignment: .topLeading) {
                ForEach(layouts) { layout in
                    let inNotch: Bool = {
                        guard let n = notchOverlay else { return false }
                        return layout.x1 < n.xRange.upperBound
                            && layout.textRight > n.xRange.lowerBound
                    }()
                    // Soft fade as the title's start-x approaches the date
                    // band — full opacity when the title sits at least
                    // `fadeBuffer` past the date's right edge, fully
                    // hidden once x1 has crossed into the band. Smoothstep
                    // gives a calmer ease than a straight linear ramp.
                    let dateProximityAlpha: Double = {
                        guard let date = dateOverlay else { return 1 }
                        let fadeBuffer: CGFloat = 50
                        let fadeEnd = date.upperBound
                        let fadeStart = fadeEnd + fadeBuffer
                        let x = layout.x1
                        if x >= fadeStart { return 1 }
                        if x <= fadeEnd { return 0 }
                        let t = (x - fadeEnd) / (fadeStart - fadeEnd)
                        return Double(t * t * (3 - 2 * t))
                    }()

                    let baseRowY = inNotch
                        ? max(notchBottomYClamped, liftedRowY)
                        : liftedRowY
                    let rowY = baseRowY + CGFloat(layout.textLane) * infoRowHeight
                    let timeY = rowY + layout.titleSize.height + 2
                    let textBlockBottom = timeY + layout.timeSize.height
                    let connectorTopY = boundaryTickBottom + 2
                    let connectorBottomY = min(textBlockBottom + 2, height - 2)

                    EventTitleRow(
                        layout: layout,
                        inNotch: inNotch,
                        dateProximityAlpha: dateProximityAlpha,
                        rowY: rowY,
                        timeY: timeY,
                        connectorTopY: connectorTopY,
                        connectorBottomY: connectorBottomY,
                        connectorWidth: connectorWidth,
                        titleFontSize: titleFontSize,
                        timeFontSize: timeFontSize,
                        titleAlpha: titleAlpha,
                        timeAlpha: timeAlpha,
                        bouncyProgress: bouncyProgress,
                        height: height
                    )
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }
}

/// One event's title block (connector + title + time) with its own spring
/// animation on the y-offset and a debounced timer that fades the whole
/// block out when the title sits inside the date overlay's zone for long
/// enough. Lives as its own `View` rather than a `@ViewBuilder` helper so
/// SwiftUI gives it stable per-event `@State` storage — without that the
/// hide timer would reset on every parent re-render.
struct EventTitleRow: View {
    let layout: EventTitleLayout
    let inNotch: Bool
    /// 0 = fully hidden behind the date, 1 = fully visible. Driven by the
    /// title's horizontal proximity to the date band — smooth fade so the
    /// title softens out as it approaches the date instead of popping.
    let dateProximityAlpha: Double
    let rowY: CGFloat
    let timeY: CGFloat
    let connectorTopY: CGFloat
    let connectorBottomY: CGFloat
    let connectorWidth: CGFloat
    let titleFontSize: CGFloat
    let timeFontSize: CGFloat
    let titleAlpha: Double
    let timeAlpha: Double
    /// Raw bouncy progress (0 at rest, animates to 1 with ~11% spring
    /// overshoot past 1 then settles). Passed straight through to the
    /// `BouncyTextEffect` modifier whose Animatable conformance makes
    /// SwiftUI tick the modifier per-frame during the spring — which is
    /// what materialises the overshoot as visible scale + lift on the
    /// title. Without that ViewModifier-level Animatable, SwiftUI would
    /// only re-render this row's body at the spring's start/end (both
    /// at progress=0 in the resting frame) and the bounce would be
    /// invisible.
    let bouncyProgress: CGFloat
    let height: CGFloat

    var body: some View {
        let fits = rowY + titleFontSize <= height - 2
        let timeFits = fits && timeY + layout.timeSize.height <= height - 2
        let connectorVisible = fits
            && titleAlpha > 0.01
            && connectorBottomY > connectorTopY + 4

        let timeString = formatHourMinute(layout.event.startHour)
            + "–"
            + formatHourMinute(layout.event.endHour)

        // Underdamped spring on the way into the notch pocket — title
        // visibly overshoots upward against the notch's bottom edge then
        // settles. Calmer spring on exit so scrolling events past the
        // notch doesn't feel jittery.
        let spring: Animation = inNotch
            ? .spring(response: 0.42, dampingFraction: 0.45)
            : .spring(response: 0.42, dampingFraction: 0.7)

        // Position-driven fade — `dateProximityAlpha` smoothly ramps from
        // 1 to 0 as the title's start-x slides toward the date band.
        let effectiveTitleAlpha = titleAlpha * dateProximityAlpha
        let effectiveTimeAlpha = timeAlpha * dateProximityAlpha

        ZStack(alignment: .topLeading) {
            if connectorVisible {
                // Connector: only the height changes when rowY springs.
                // Inner rect's dynamic width is centered inside a stable
                // 4pt-wide frame so any oscillation in `connectorWidth`
                // (from the verticalProgress overshoot driving the bar's
                // open animation) doesn't drag the parent column sideways.
                RoundedRectangle(cornerRadius: connectorWidth / 2)
                    .fill(layout.event.color.opacity(effectiveTitleAlpha))
                    .frame(
                        width: connectorWidth,
                        height: max(0, connectorBottomY - connectorTopY)
                    )
                    .frame(width: 4, alignment: .center)
                    .offset(y: connectorTopY)
                    .animation(spring, value: connectorBottomY)
                    .offset(x: layout.x1 - 2)
            }

            // Title row. The spring is bound EXCLUSIVELY to the y-offset
            // — the x-offset sits OUTSIDE `.animation(value:)` so when
            // rowY springs to the notch-tucked target, only the y
            // interpolates. Combining both axes in one offset before the
            // animation modifier produced a tiny diagonal bounce.
            //
            // The visible bounce is delivered by `BouncyTextEffect`, an
            // Animatable ViewModifier — that conformance makes SwiftUI
            // tick the modifier's `body(content:)` per spring frame, so
            // the overshoot past 1 actually materialises as scale+lift.
            // A regular inline `scaleEffect(1 + overshoot)` would be
            // captured only at the spring's start/end (both with
            // overshoot=0) and SwiftUI would interpolate 1.0 → 1.0 —
            // i.e., no visible bounce at all.
            if fits {
                Text(layout.event.title)
                    .font(.system(size: titleFontSize, weight: .medium))
                    .foregroundColor(layout.event.color.opacity(effectiveTitleAlpha))
                    .fixedSize()
                    .modifier(BouncyTextEffect(bouncyValue: bouncyProgress))
                    .offset(y: rowY)
                    .animation(spring, value: rowY)
                    .offset(x: layout.x1 + 8)
            }

            if timeFits {
                Text(timeString)
                    .font(.system(size: timeFontSize, weight: .regular, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55 * effectiveTimeAlpha))
                    .fixedSize()
                    .modifier(BouncyTextEffect(bouncyValue: bouncyProgress))
                    .offset(y: timeY)
                    .animation(spring, value: timeY)
                    .offset(x: layout.x1 + 8)
            }
        }
    }
}

/// Animatable ViewModifier that materialises the bouncy spring's overshoot
/// as a subtle scale + upward lift. Conforming to `Animatable` is what
/// makes SwiftUI tick `body(content:)` per animation frame — without it
/// SwiftUI would only call `body` at the spring's start and end snapshots
/// (both with `bouncyValue` resting at 0 or 1, i.e., overshoot = 0) and
/// interpolate scale 1.0 → 1.0, producing no visible bounce at all. With
/// Animatable, SwiftUI calls the `animatableData` setter for each
/// in-flight spring value (0.0 → 1.0 → ~1.11 → 1.0) and re-renders the
/// modifier's body each time, so the title visibly pops past its resting
/// size and settles back. Tuned for "Apple subtle": peak scale ~1.05 and
/// peak lift ~1.3pt at the spring's overshoot peak.
struct BouncyTextEffect: ViewModifier, Animatable {
    var bouncyValue: CGFloat

    var animatableData: CGFloat {
        get { bouncyValue }
        set { bouncyValue = newValue }
    }

    func body(content: Content) -> some View {
        let overshoot = max(0, bouncyValue - 1)
        let scale = 1.0 + overshoot * 0.45
        let lift = -overshoot * 12
        return content
            .scaleEffect(scale, anchor: .leading)
            .offset(y: lift)
    }
}
