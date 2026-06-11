import SwiftUI

struct TimebarView: View, Animatable {
    var startHour: Double = 0
    var endHour: Double = 24
    var horizontalInset: CGFloat = 0
    var events: [TimebarEvent] = []
    var currentTime: Double? = nil

    /// 0 = compact, 1 = fully expanded vertically. Drives fade-in of detail
    /// labels and the spring-driven palki growth. Exposed as `animatableData`
    /// so SwiftUI interpolates per-frame (including spring overshoot past 1)
    /// instead of jumping straight to the final value — without this the
    /// Canvas would only render at endpoints.
    var verticalProgress: CGFloat = 0

    /// Companion progress on a slower, more underdamped spring. Same range
    /// (0…1, with overshoot past 1) as `verticalProgress`, but its overshoot
    /// peak is ~16% vs the master's ~7% — drives palki amplitude and hour
    /// digit lift so those elements visibly pop on open while the rest of
    /// the bar moves on the calmer master timing.
    var bouncyProgress: CGFloat = 0

    /// Height reserved for the compact (always-visible) layer: event line + ticks + hour labels.
    /// When 0, the whole bar height is treated as compact.
    var compactHeight: CGFloat = 0

    /// Both progresses are exposed via AnimatablePair so the Canvas
    /// interpolates each per-frame during their respective springs —
    /// without this the bouncy spring's overshoot would only show up at
    /// body-update frequency rather than every display frame.
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(verticalProgress, bouncyProgress) }
        set {
            verticalProgress = newValue.first
            bouncyProgress = newValue.second
        }
    }

    var body: some View {
        Canvas { context, size in
            drawBar(context: context, size: size)
        }
    }

    private func drawBar(context: GraphicsContext, size: CGSize) {
        let totalHours = endHour - startHour
        guard totalHours > 0, size.width > horizontalInset * 2 else { return }

        let drawWidth = size.width - horizontalInset * 2
        let pxPerHour = drawWidth / totalHours
        let h = size.height
        let compactH = compactHeight > 0 ? min(compactHeight, h) : h

        func xFor(_ hour: Double) -> CGFloat {
            horizontalInset + (hour - startHour) * pxPerHour
        }

        drawEdges(context: context, size: size)
        drawEvents(context: context, totalHeight: h, compactHeight: compactH, xFor: xFor)
        drawBoundaryTicks(context: context, compactHeight: compactH, xFor: xFor)
        drawTicks(context: context, totalHeight: h, compactHeight: compactH, xFor: xFor)
        drawNowIndicator(context: context, totalHeight: h, compactHeight: compactH, xFor: xFor)
    }

    /// Vertical color marks at every event boundary (start/end). Start ticks
    /// are the visual anchor — significantly taller and thicker than end ticks
    /// so the eye reads "this is where something begins". Adjacent events
    /// (prev.endHour == next.startHour) share one bicolor tick: left half =
    /// ending color, right half = starting color, with the starting half
    /// slightly taller so the bias toward "start" still carries through.
    private func drawBoundaryTicks(
        context: GraphicsContext,
        compactHeight compactH: CGFloat,
        xFor: (Double) -> CGFloat
    ) {
        guard !events.isEmpty else { return }
        let sorted = events.sorted { $0.startHour < $1.startHour }
        let epsilon: Double = 0.001

        // Compact (verticalProgress=0) baseline matches the original look —
        // all ticks at baseHeight × 1.5pt. Hover progress drives the start
        // ticks (and bicolor start halves) to grow taller and thicker; the
        // bouncy spring's overshoot adds the Apple-style pop on top. End
        // ticks stay at the baseline so the start-vs-end contrast emerges
        // only on hover. Overshoot reads off `bouncyProgress` (slower, more
        // underdamped) so the pop is visibly theatrical on the palki.
        let overshoot = max(0, bouncyProgress - 1)
        let baseHeight = max(compactH * 0.32, 6)

        let startingHeight = baseHeight * (1.0 + verticalProgress * 1.5 + overshoot * 1.0)
        let endingHeight = baseHeight
        let bicolorStartHeight = baseHeight * (1.0 + verticalProgress * 1.0 + overshoot * 0.7)
        let bicolorEndHeight = baseHeight

        let startingWidth: CGFloat = 1.5 + verticalProgress * 1.6 + overshoot * 1.0
        let endingWidth: CGFloat = 1.5
        let bicolorHalfWidth: CGFloat = 1.5 + verticalProgress * 0.4 + overshoot * 0.5

        let tickY: CGFloat = -1

        // Group simultaneous start/end times so we know who starts and ends
        // at each unique boundary.
        struct Boundary {
            var time: Double
            var ending: TimebarEvent?
            var starting: TimebarEvent?
        }
        var boundaries: [Boundary] = []

        func upsert(time: Double, mutate: (inout Boundary) -> Void) {
            if let i = boundaries.firstIndex(where: { abs($0.time - time) < epsilon }) {
                mutate(&boundaries[i])
            } else {
                var b = Boundary(time: time, ending: nil, starting: nil)
                mutate(&b)
                boundaries.append(b)
            }
        }

        for event in sorted {
            upsert(time: event.startHour) { $0.starting = event }
            upsert(time: event.endHour) { $0.ending = event }
        }

        for b in boundaries {
            let x = xFor(b.time)

            switch (b.ending, b.starting) {
            case let (ending?, starting?):
                // Adjacent events: bicolor tick. Right half (starting) is
                // taller so it still reads as a "start" landmark. Inner edges
                // stay sharp (the halves butt against each other), outer
                // edges keep their natural rectangular look since they're
                // narrow enough that rounding them would distort the split.
                let leftRect = CGRect(
                    x: x - bicolorHalfWidth,
                    y: tickY,
                    width: bicolorHalfWidth,
                    height: bicolorEndHeight
                )
                let rightRect = CGRect(
                    x: x,
                    y: tickY,
                    width: bicolorHalfWidth,
                    height: bicolorStartHeight
                )
                context.fill(Path(leftRect), with: .color(ending.color))
                context.fill(Path(rightRect), with: .color(starting.color))

            case let (ending?, nil):
                let rect = CGRect(
                    x: x - endingWidth / 2,
                    y: tickY,
                    width: endingWidth,
                    height: endingHeight
                )
                let r = endingWidth / 2
                context.fill(
                    Path(roundedRect: rect, cornerSize: CGSize(width: r, height: r)),
                    with: .color(ending.color)
                )

            case let (nil, starting?):
                let rect = CGRect(
                    x: x - startingWidth / 2,
                    y: tickY,
                    width: startingWidth,
                    height: startingHeight
                )
                let r = startingWidth / 2
                context.fill(
                    Path(roundedRect: rect, cornerSize: CGSize(width: r, height: r)),
                    with: .color(starting.color)
                )

            case (nil, nil):
                break
            }
        }
    }

    private func drawEdges(context: GraphicsContext, size: CGSize) {
        var top = Path()
        top.move(to: CGPoint(x: 0, y: 0.5))
        top.addLine(to: CGPoint(x: size.width, y: 0.5))
        context.stroke(top, with: .color(.white.opacity(0.22)), lineWidth: 1)

        var bottom = Path()
        bottom.move(to: CGPoint(x: 0, y: size.height - 0.5))
        bottom.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
        context.stroke(bottom, with: .color(.white.opacity(0.05)), lineWidth: 0.5)
    }

    private func drawEvents(
        context: GraphicsContext,
        totalHeight h: CGFloat,
        compactHeight compactH: CGFloat,
        xFor: (Double) -> CGFloat
    ) {
        let (assignments, laneCount) = assignLanes(events)
        guard laneCount > 0 else { return }

        // Lane geometry inside the compact band. We squeeze all lanes into
        // ~32% of the compact height so they sit above the event glow + ticks.
        let bandHeight = compactH * 0.32
        let laneGap: CGFloat = max(3, compactH * 0.07)
        let availableLaneSpace = max(0, bandHeight - laneGap * CGFloat(laneCount - 1))
        let laneThickness: CGFloat = max(1.5, min(compactH * 0.10, availableLaneSpace / CGFloat(laneCount)))
        let laneStride = laneThickness + laneGap

        let glowHeight = compactH * 0.40
        let glowOpacity = 0.22 + 0.15 * verticalProgress

        // Pass 1a: glow. Each event's glow is anchored just below its own bar
        // (lane-relative), not at a shared band position — so a lane-1 event
        // drops its halo from where its bar actually sits. Segmented by color
        // so an overlapping higher-lane event's glow takes the place of the
        // lower-lane glow in its range. Example: red [12,17] in lane 0 with
        // yellow [13,15] in lane 1 yields red / yellow / red glow, with each
        // color emanating from its own bar.
        for assignment in assignments {
            let event = assignment.event
            let lane = assignment.lane
            let laneY = CGFloat(lane) * laneStride
            let glowY = laneY + laneThickness

            var segments: [(Double, Double)] = [(event.startHour, event.endHour)]
            for other in assignments where other.lane > lane {
                let oS = other.event.startHour
                let oE = other.event.endHour
                var next: [(Double, Double)] = []
                next.reserveCapacity(segments.count)
                for (s, e) in segments {
                    if oE <= s || oS >= e {
                        next.append((s, e))
                    } else {
                        if oS > s { next.append((s, oS)) }
                        if oE < e { next.append((oE, e)) }
                    }
                }
                segments = next
                if segments.isEmpty { break }
            }

            for (s, e) in segments {
                let sx = xFor(s)
                let ex = xFor(e)
                let sw = ex - sx
                guard sw > 0.5 else { continue }
                let glowRect = CGRect(x: sx - 3, y: glowY, width: sw + 6, height: glowHeight)
                context.drawLayer { layer in
                    layer.addFilter(.blur(radius: 3))
                    layer.fill(Path(glowRect), with: .color(event.color.opacity(glowOpacity)))
                }
            }
        }

        // Pass 1b: bars. Vertical stacking uses event-time lanes (assignLanes)
        // so colored bars of overlapping events never collide.
        for assignment in assignments {
            let event = assignment.event
            let lane = assignment.lane
            let laneY = CGFloat(lane) * laneStride

            let x1 = xFor(event.startHour)
            let x2 = xFor(event.endHour)
            let w = x2 - x1
            guard w > 0.5 else { continue }

            let lineRect = CGRect(
                x: x1,
                y: laneY,
                width: w,
                height: laneThickness
            )
            context.fill(Path(lineRect), with: .color(event.color))
        }

        // Title text + dashed connector + time row are rendered by the
        // companion SwiftUI view `TimebarTitlesOverlay` so each title can
        // run its own spring animation when it has to dodge the notch —
        // Canvas can't drive per-element springs, drawingGroup() flattens
        // animated offsets, so the only way to get a real spring on the
        // title's y is to render it as a regular SwiftUI Text overlaid on
        // top of the rasterised bar.
    }

    private func drawTicks(
        context: GraphicsContext,
        totalHeight h: CGFloat,
        compactHeight compactH: CGFloat,
        xFor: (Double) -> CGFloat
    ) {
        // Tick lengths & weights grow with verticalProgress so the bar feels
        // like it "comes alive" on hover instead of staying static. The
        // `overshoot` term — read off the slower, more underdamped
        // `bouncyProgress` — amplifies the spring's perlet past 1. Palki
        // visibly shoot taller/thicker before settling. Pulling overshoot
        // off the bouncy companion (instead of `verticalProgress`) gives
        // the palki a slower, bigger-amplitude bounce than the master
        // spring would produce — a deliberate Apple-style overshoot pop.
        let overshoot = max(0, bouncyProgress - 1)
        let lengthScale: CGFloat = 1.0 + verticalProgress * 1.1 + overshoot * 1.0
        let widthScale: CGFloat = 1.0 + verticalProgress * 0.5 + overshoot * 0.5

        let baseLabelSize = max(8, min(13, compactH * 0.30))
        // Modest label growth on hover — enough to read as "the bar opened
        // up" without overwhelming the tick band above the digits. The
        // overshoot term gives the digit a sympathetic pop in step with
        // the palki, so the hour digits visibly bounce into place too.
        let labelFontSize = baseLabelSize + verticalProgress * 4 + overshoot * 1.5
        let labelRowHeight = labelFontSize + 4
        // Vertical lift in lockstep with the bouncy overshoot — labels
        // visibly hop up on the spring's peak and settle back. Subtle
        // (~1pt at peak overshoot) so it reads as a bounce, not a jump.
        let labelBounceLift: CGFloat = overshoot * 8

        // In compact pose the hour digit tucks right under the short hour
        // tick — it reads as one unit with the tick. As the bar expands,
        // the digit drifts down to a dedicated row at the bottom of the
        // compact band so the longer half / quarter ticks above have room
        // to grow without crashing into the digit. Without this drift, on
        // hover the longer ticks visually punctured the labels.
        let labelTopCompact = compactH * 0.22 + 2
        let labelTopExpanded = max(0, compactH - labelRowHeight)
        let labelDrift = smoothstep(0.10, 0.55, verticalProgress)
        let labelTopY = labelTopCompact + (labelTopExpanded - labelTopCompact) * labelDrift

        // Hard ceiling for every tick at REST: never reach into the digit
        // row. During the spring's overshoot we briefly relax the cap by
        // `bounceLift` so the `lengthScale` oscillation actually expresses
        // on screen — without this lift, the cap fully absorbs the spring
        // perlet and palki appear to snap straight to their final length
        // instead of bouncing into it. Trade: at peak overshoot a tall
        // tick may poke ~1pt into the digit row for one frame, which reads
        // as the intended Apple-style overshoot pop, not as a glitch.
        let baseLengthCap = max(2, labelTopY - 2)
        let bounceLift: CGFloat = overshoot * compactH * 1.4
        // Visual hierarchy on hover: half-hour ticks are the tallest in
        // the field (they're the anchor landmarks between hours), quarter
        // ticks sit a notch below, hour ticks stay shortest because the
        // digit underneath is what the eye reads as the hour landmark.
        // In compact (no sub-hour detail visible) the hour tick keeps its
        // original length, so the multipliers fade in with `labelDrift`.
        let shortCap = baseLengthCap * (1.0 - 0.45 * labelDrift) + bounceLift
        let quarterCap = baseLengthCap * (1.0 - 0.22 * labelDrift) + bounceLift
        let halfCap = baseLengthCap + bounceLift
        let shortLength = min(compactH * 0.22 * lengthScale, shortCap)
        let quarterLength = min(compactH * 0.42 * lengthScale, quarterCap)
        let halfLength = min(compactH * 0.58 * lengthScale, halfCap)

        let stepsPerHour = 8
        let firstStep = Int((startHour * Double(stepsPerHour)).rounded(.up))
        let lastStep = Int((endHour * Double(stepsPerHour)).rounded(.down))
        guard firstStep <= lastStep else { return }

        for step in firstStep...lastStep {
            let position = Double(step) / Double(stepsPerHour)
            let x = xFor(position)
            let mod = ((step % stepsPerHour) + stepsPerHour) % stepsPerHour

            let length: CGFloat
            let lineWidth: CGFloat
            let color: Color

            switch mod {
            case 0:
                length = shortLength
                lineWidth = 1.5 * widthScale
                color = .white.opacity(0.55 + 0.30 * verticalProgress)
            case 4:
                // Half-hour ticks: invisible in compact (no punktir), fade
                // in along with the rest of the hover detail.
                length = halfLength
                lineWidth = 0.5 * widthScale
                color = .white.opacity(0.70 * verticalProgress)
            case 2, 6:
                // Quarter-hour ticks: same — only show on hover.
                length = quarterLength
                lineWidth = 0.5 * widthScale
                color = .white.opacity(0.65 * verticalProgress)
            default:
                // 7.5-minute "stippling" — only on hover, dimmer than the
                // quarters so it reads as fine grain rather than a hard
                // dotted line.
                length = shortLength
                lineWidth = 0.5 * widthScale
                color = .white.opacity(0.45 * verticalProgress)
            }

            var tick = Path()
            tick.move(to: CGPoint(x: x, y: 0))
            tick.addLine(to: CGPoint(x: x, y: length))
            context.stroke(tick, with: .color(color), lineWidth: lineWidth)

            // Hour digits only — sub-hour ticks intentionally carry no
            // numeric label. Showing ":15", ":30", ":45" at every quarter
            // adds visual noise without information the user actually
            // needs to read mid-glance; the ticks themselves communicate
            // position. The trailing tick on the right edge is also
            // unlabeled so the bar's right boundary stays clean.
            if mod == 0 && step != lastStep {
                let rawHour = step / stepsPerHour
                let displayHour = ((rawHour % 24) + 24) % 24
                let hourValue = Double(rawHour)
                let epsilon: Double = 0.001
                let hasStart = events.contains { abs($0.startHour - hourValue) < epsilon }
                let hasEnd = events.contains { abs($0.endHour - hourValue) < epsilon }

                // When an event boundary lands exactly on this hour, the
                // colored start/end tick (and its bar) sit at the same x as
                // the digit. Slide the digit sideways so it stops fighting
                // the palki for the same pixel column. Direction is "away
                // from the colored bar": event-start → push digit left
                // (bar extends right); event-end → push right; both → pick
                // left arbitrarily (bicolor tick).
                let digitShift: CGFloat = 6 + verticalProgress * 2
                let labelX: CGFloat
                if hasStart {
                    labelX = x - digitShift
                } else if hasEnd {
                    labelX = x + digitShift
                } else {
                    labelX = x
                }

                let label = Text("\(displayHour)")
                    .font(.system(size: labelFontSize, weight: .regular))
                    .foregroundColor(.white.opacity(0.45 + 0.25 * verticalProgress))
                context.draw(
                    label,
                    at: CGPoint(x: labelX, y: labelTopY - labelBounceLift),
                    anchor: .top
                )
            }
        }
    }

    private func drawNowIndicator(
        context: GraphicsContext,
        totalHeight h: CGFloat,
        compactHeight compactH: CGFloat,
        xFor: (Double) -> CGFloat
    ) {
        guard let now = currentTime, now >= startHour, now <= endHour else { return }

        let x = xFor(now)
        let red = Color(red: 1.0, green: 0.23, blue: 0.19)

        let lineWidth: CGFloat = 1.5

        // Downward-pointing arrowhead crowning the marker. Lives entirely
        // inside the canvas (y=0..triSize); placing it at negative y was
        // clipped by the parent frame so the head was invisible. Apex sits
        // at the start of the pin so head + line read as one continuous
        // arrow. At idle the head shrinks to ~70% so the marker sits
        // discreetly inside the compact band; on hover it grows to its
        // full crown size.
        let pinClampedProgress = min(1, max(0, verticalProgress))
        let idleTriSize: CGFloat = 7
        let fullTriSize: CGFloat = 10
        let triSize = idleTriSize + (fullTriSize - idleTriSize) * pinClampedProgress

        var head = Path()
        head.move(to: CGPoint(x: x - triSize / 2, y: 0))
        head.addLine(to: CGPoint(x: x + triSize / 2, y: 0))
        head.addLine(to: CGPoint(x: x, y: triSize))
        head.closeSubpath()
        context.fill(head, with: .color(red))

        // Pin: short stub under the triangle at idle, grows down to the
        // bottom of the compact band on hover. Clamping `verticalProgress`
        // to [0,1] prevents the spring's overshoot from briefly extending
        // the pin past the compact band into the title row below.
        let idlePinHeight: CGFloat = max(5, compactH * 0.27)
        let fullPinHeight: CGFloat = max(0, compactH - fullTriSize)
        let pinHeight = idlePinHeight + (fullPinHeight - idlePinHeight) * pinClampedProgress
        let pinRect = CGRect(
            x: x - lineWidth / 2,
            y: triSize,
            width: lineWidth,
            height: pinHeight
        )
        context.fill(Path(pinRect), with: .color(red))

        // Tiny sharp gradient tail under the pin. Same width as the pin so it
        // stays crisp; just ~7pt of fade so it dissolves before any event
        // text begins. Skipped on the compact view where there's no room.
        let tailHeight: CGFloat = min(7, max(0, h - compactH - 1))
        if tailHeight > 1 {
            let tailRect = CGRect(
                x: x - lineWidth / 2,
                y: compactH,
                width: lineWidth,
                height: tailHeight
            )
            context.fill(
                Path(tailRect),
                with: .linearGradient(
                    Gradient(stops: [
                        Gradient.Stop(color: red, location: 0),
                        Gradient.Stop(color: red.opacity(0), location: 1)
                    ]),
                    startPoint: CGPoint(x: tailRect.midX, y: tailRect.minY),
                    endPoint: CGPoint(x: tailRect.midX, y: tailRect.maxY)
                )
            )
        }

        let chipAlpha = smoothstep(0.15, 0.70, verticalProgress)
        guard chipAlpha > 0.01, h > compactH + 8 else { return }

        let chipFontSize: CGFloat = max(10, min(14, compactH * 0.34))
        let label = Text(formatHourMinute(now))
            .font(.system(size: chipFontSize, weight: .semibold, design: .monospaced))
            .foregroundColor(.white.opacity(chipAlpha))
        let resolved = context.resolve(label)
        let textSize = resolved.measure(in: CGSize(width: 200, height: 50))

        let padX: CGFloat = 6
        let padY: CGFloat = 3
        let chipW = textSize.width + padX * 2
        let chipH = textSize.height + padY * 2
        let chipY = compactH + 6
        guard chipY + chipH <= h - 2 else { return }

        let chipRect = CGRect(x: x - chipW / 2, y: chipY, width: chipW, height: chipH)
        context.fill(Path(roundedRect: chipRect, cornerRadius: 4), with: .color(red.opacity(chipAlpha)))
        context.draw(resolved, at: CGPoint(x: x, y: chipY + chipH / 2), anchor: .center)
    }
}
