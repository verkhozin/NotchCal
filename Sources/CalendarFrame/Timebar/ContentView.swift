import SwiftUI
import AppKit

struct ContentView: View {
    enum BarState { case hidden, compact, expanded }

    @ObservedObject var calendarSource: CalendarSource

    var onContentHeightChange: ((CGFloat) -> Void)? = nil
    var onIgnoresMouseChange: ((Bool) -> Void)? = nil

    @StateObject private var scroll = TimebarScrollController()
    @StateObject private var barController = BarStateController()

    @State private var isExpanded: Bool = true
    @State private var wheelMonitor: Any? = nil
    @State private var stickProgress: CGFloat = 0
    /// Companion to `stickProgress` that runs on a slower, more underdamped
    /// spring so the palki and event titles get a visibly bouncier "pop" on
    /// open. Driven from the same hover trigger as `stickProgress`, but with
    /// its own animation timing — that's the only way to give specific
    /// elements (palki, text) a different bounce amplitude/timing while the
    /// rest of the bar (events, fades, glow) keeps the calmer master timing.
    @State private var bouncyProgress: CGFloat = 0
    /// Wall-clock tick that drives time-dependent re-renders (upcoming event
    /// chip, now-marker drift). `Date()` itself isn't observable, so we mutate
    /// this @State on a periodic timer to force body re-evaluation.
    @State private var clockTick: Date = Date()
    @State private var clockTimer: Timer? = nil

    private let totalHours: Double = 24
    private let expandedPxPerHour: CGFloat = 240
    private let edgeInset: CGFloat = 16
    private let nowAnchorRatio: CGFloat = 0.10
    private let expandedBarHeight: CGFloat = 110

    private let renderStartHour: Double = 0
    private let renderEndHour: Double = 24
    private var renderTotalHours: Double { renderEndHour - renderStartHour }

    private var screenWidth: CGFloat {
        NSScreen.main?.visibleFrame.width ?? 1440
    }

    private var collapsedBarHeight: CGFloat {
        max(30, min(56, screenWidth * 0.018))
    }

    /// Width of the hover trigger zone in the collapsed state — the strip
    /// directly under the notch. Computed from the screen's auxiliary top
    /// areas (the "ears" left and right of the notch). On displays without
    /// a notch we fall back to a 200pt centered zone.
    private var notchTriggerWidth: CGFloat {
        guard let scr = NSScreen.main else { return 200 }
        if let left = scr.auxiliaryTopLeftArea, let right = scr.auxiliaryTopRightArea {
            return max(60, right.minX - left.maxX)
        }
        return 200
    }

    /// Bounding rect of the notch in window coordinates (window top == screen
    /// top). nil on displays without a notch — the outline is then skipped.
    private var notchRectInWindow: CGRect? {
        guard let scr = NSScreen.main,
              let left = scr.auxiliaryTopLeftArea,
              let right = scr.auxiliaryTopRightArea else { return nil }
        let h = scr.safeAreaInsets.top
        guard h > 0 else { return nil }
        let x = left.maxX - scr.frame.minX
        let w = right.minX - left.maxX
        guard w > 0 else { return nil }
        return CGRect(x: x, y: 0, width: w, height: h)
    }

    private func pxPerHour(expanded: Bool) -> CGFloat {
        expanded
            ? expandedPxPerHour
            : (screenWidth - edgeInset * 2) / CGFloat(totalHours)
    }

    private func barWidth(expanded: Bool) -> CGFloat {
        pxPerHour(expanded: expanded) * CGFloat(renderTotalHours) + edgeInset * 2
    }

    private func carouselWidth(expanded: Bool) -> CGFloat {
        barWidth(expanded: expanded) * 3
    }

    /// Snapshot of all the geometry the scroll controller needs at the
    /// moment of a call — built fresh each time so it picks up the current
    /// `isExpanded`, the current wall clock, and any screen size changes.
    private func makeGeometry(expanded: Bool) -> TimebarGeometry {
        TimebarGeometry(
            isExpanded: expanded,
            currentHour: currentHour,
            screenWidth: screenWidth,
            edgeInset: edgeInset,
            nowAnchorRatio: nowAnchorRatio,
            renderStartHour: renderStartHour,
            pxPerHour: pxPerHour(expanded: expanded),
            barWidth: barWidth(expanded: expanded)
        )
    }

    /// Today's events translated into window-X ranges, ready to be passed to
    /// `NotchEventWrapView`. Returns empty when the central bar is not today
    /// (so the colored wrap only applies when the events actually align with
    /// the notch on screen).
    private var notchEventSegments: [NotchEventSegment] {
        guard scroll.dayOffset == 0 else { return [] }
        guard let notch = notchRectInWindow else { return [] }
        let bw = barWidth(expanded: isExpanded)
        let pph = pxPerHour(expanded: isExpanded)
        return displayedEvents.compactMap { e in
            let x1 = bw + edgeInset + pph * CGFloat(e.startHour) - scroll.scrollOffset
            let x2 = bw + edgeInset + pph * CGFloat(e.endHour) - scroll.scrollOffset
            // Skip events that don't touch the notch at all.
            guard x2 > notch.minX, x1 < notch.maxX else { return nil }
            return NotchEventSegment(color: e.color, x1: x1, x2: x2)
        }
    }

    /// Notch geometry in the receiving TimebarView's local coordinates. The
    /// bar carousel is an HStack of three TimebarViews offset by
    /// `-scrollOffset`; today's bar sits at carousel-x = `bw`, so a fixed
    /// window position N (the notch lives in window space) maps to the
    /// today bar's local x as N + scrollOffset - bw. Recomputed every body
    /// pass so horizontal scrolling slides the clamped zone with the bar.
    /// Returns nil for non-today bars and on displays without a notch.
    private func notchOverlayForBar(dayDelta: Int) -> NotchOverlay? {
        guard (scroll.dayOffset + dayDelta) == 0 else { return nil }
        guard let notch = notchRectInWindow else { return nil }
        let bw = barWidth(expanded: isExpanded)
        let localX1 = notch.minX + scroll.scrollOffset - bw
        let localX2 = notch.maxX + scroll.scrollOffset - bw
        return NotchOverlay(xRange: localX1...localX2, bottomY: notch.height)
    }

    /// Date glyphs ("May 7" etc.) are rendered as a window-pinned overlay
    /// at `edgeInset` from the screen's left edge. We measure their width
    /// with NSFont so the titles overlay knows exactly how far past
    /// `edgeInset + dateWidth` the date paints, then remap that band into
    /// the today bar's local coords (same correction the notch overlay
    /// uses) so titles can fade as their start-x sweeps past it.
    private func dateOverlayForBar(dayDelta: Int) -> ClosedRange<CGFloat>? {
        guard (scroll.dayOffset + dayDelta) == 0 else { return nil }
        let dateFontSize: CGFloat = 28
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: dateFontSize, weight: .semibold)
        ]
        let dateWidth = (displayedDateString as NSString).size(withAttributes: attrs).width
        let bw = barWidth(expanded: isExpanded)
        let localX1 = edgeInset + scroll.scrollOffset - bw
        let localX2 = edgeInset + dateWidth + scroll.scrollOffset - bw
        return localX1...localX2
    }

    private struct ChipModel: Identifiable {
        let id: String
        let event: TimebarEvent
        let timeLabel: String
        let anchorX: CGFloat
        let isActive: Bool
    }

    /// The chips we want on the compact bar right now. Two rules:
    /// 1. The currently-active event is always shown (anchored near the
    ///    now-marker, labelled with its end time).
    /// 2. The next upcoming event is shown only if it starts within 60
    ///    minutes (anchored at its start in bar coords, labelled with the
    ///    minutes remaining).
    /// Both can appear at once when the user is mid-event AND has another
    /// starting soon. Today only — non-today pages stay silent.
    private var chipsToRender: [ChipModel] {
        guard scroll.dayOffset == 0 else { return [] }
        // Pin to clockTick so re-renders happen on each timer fire.
        _ = clockTick
        let now = currentHour
        let bw = barWidth(expanded: isExpanded)
        let pph = pxPerHour(expanded: isExpanded)

        var chips: [ChipModel] = []

        let events = displayedEvents
        if let active = events.first(where: { $0.startHour <= now && now < $0.endHour }) {
            let nowMarkerX = bw + edgeInset + pph * CGFloat(now) - scroll.scrollOffset
            chips.append(ChipModel(
                id: "active-\(active.id.uuidString)",
                event: active,
                timeLabel: "→\(formatHourMinute(active.endHour))",
                anchorX: nowMarkerX + 6,
                isActive: true
            ))
        }

        if let upcoming = events
            .filter({ $0.startHour > now && $0.startHour - now <= 1.0 })
            .min(by: { $0.startHour < $1.startHour }) {
            let minutes = max(0, Int(((upcoming.startHour - now) * 60.0).rounded()))
            let label = minutes <= 0 ? "now" : "\(minutes)m"
            let eventStartX = bw + edgeInset + pph * CGFloat(upcoming.startHour) - scroll.scrollOffset
            chips.append(ChipModel(
                id: "upcoming-\(upcoming.id.uuidString)",
                event: upcoming,
                timeLabel: label,
                anchorX: eventStartX + 4,
                isActive: false
            ))
        }

        return chips
    }

    private var barHeight: CGFloat {
        barController.state == .expanded ? expandedBarHeight : collapsedBarHeight
    }

    private var verticalProgress: CGFloat {
        stickProgress
    }

    private var contentOpacity: Double {
        barController.state == .hidden ? 0 : 1
    }

    /// Total content height when fully expanded — used to determine whether
    /// the cursor is still inside the expanded bar's bounds (so we keep it
    /// open while the user reads it).
    private var expandedTotalHeight: CGFloat {
        Self.glowTopPadding + expandedBarHeight
    }

    /// A small amount of breathing room above the event line so its glow blur
    /// is not clipped by the top edge of the window.
    static let glowTopPadding: CGFloat = 0

    private var currentHour: Double {
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: Date())
        return Double(parts.hour ?? 0)
            + Double(parts.minute ?? 0) / 60.0
            + Double(parts.second ?? 0) / 3600.0
    }

    private var displayedDate: Date {
        Calendar.current.date(byAdding: .day, value: scroll.dayOffset, to: Date()) ?? Date()
    }

    /// Events to render on today's bar. Real EventKit data when access is
    /// granted; sample events otherwise so the dev cycle and the
    /// pre-permission UX still show *something* on the timeline.
    private var displayedEvents: [TimebarEvent] {
        if AppConfig.forceMockEvents {
            return SampleEvents.today
        }
        switch calendarSource.accessState {
        case .granted:
            return calendarSource.todayEvents
        case .idle, .requesting, .denied:
            return SampleEvents.today
        }
    }

    private var displayedDateString: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMMM d"
        return formatter.string(from: displayedDate)
    }

    /// Open the system Calendar app focused on the event. Real EventKit
    /// events are opened via the `ical://` deep-link form which Calendar.app
    /// resolves to the specific event when an `eventIdentifier` is known.
    /// Sample/synthetic events (or any without an identifier) fall back to
    /// `calshow:N` — N is seconds since the 2001 reference date — which
    /// just navigates Calendar to the event's start time.
    private func openInCalendar(event: TimebarEvent) {
        if let identifier = event.eventIdentifier,
           let url = URL(string: "ical://ekevent/\(identifier)?method=show&options=more") {
            if NSWorkspace.shared.open(url) { return }
        }

        let cal = Calendar.current
        let baseDate = cal.date(byAdding: .day, value: scroll.dayOffset, to: Date()) ?? Date()
        var components = cal.dateComponents([.year, .month, .day], from: baseDate)
        let hourInt = Int(event.startHour)
        let minuteInt = Int(((event.startHour - Double(hourInt)) * 60.0).rounded())
        components.hour = hourInt
        components.minute = minuteInt

        guard let eventDate = cal.date(from: components) else {
            if let url = URL(string: "calshow:") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        let secondsSince2001 = eventDate.timeIntervalSinceReferenceDate
        if let url = URL(string: "calshow:\(secondsSince2001)") {
            NSWorkspace.shared.open(url)
        }
    }

    private static let hudDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM"
        return f
    }()

    @ViewBuilder
    private func barCarousel() -> some View {
        HStack(spacing: 0) {
            barFor(dayDelta: -1)
            barFor(dayDelta: 0)
            barFor(dayDelta: 1)
        }
        .frame(width: carouselWidth(expanded: isExpanded), height: barHeight, alignment: .leading)
        .drawingGroup()
        .offset(x: -scroll.scrollOffset)
        .frame(width: screenWidth, height: barHeight, alignment: .leading)
        .clipped()
    }

    @ViewBuilder
    private func stripGradient(direction: Int, width: CGFloat) -> some View {
        HStack(spacing: 0) {
            if direction > 0 {
                Spacer(minLength: 0)
                LinearGradient(
                    colors: [Color.black.opacity(0), Color.black],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: width)
            } else {
                LinearGradient(
                    colors: [Color.black, Color.black.opacity(0)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: width)
                Spacer(minLength: 0)
            }
        }
        .frame(width: screenWidth, height: barHeight)
    }

    @ViewBuilder
    private var overscrollOverlay: some View {
        if let s = scroll.overscrollState(geometry: makeGeometry(expanded: isExpanded)) {
            let targetDate = Calendar.current.date(byAdding: .day, value: scroll.dayOffset + s.direction, to: Date()) ?? Date()
            let dateString = Self.hudDateFormatter.string(from: targetDate)
            let progress = min(1.0, s.amount / scroll.pageThreshold)
            let willCommit = s.amount >= scroll.pageThreshold - 0.5
            let stripWidth = screenWidth * 0.18
            let blurRadius: CGFloat = 26

            ZStack {
                barCarousel()
                    .compositingGroup()
                    .blur(radius: blurRadius)
                    .mask(stripGradient(direction: s.direction, width: stripWidth))

                Rectangle()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: screenWidth, height: barHeight)
                    .mask(stripGradient(direction: s.direction, width: stripWidth))

                HStack(spacing: 0) {
                    if s.direction > 0 {
                        Spacer(minLength: 0)
                        HStack(spacing: 8) {
                            Text(dateString)
                            Image(systemName: "arrow.right")
                        }
                        .frame(width: stripWidth)
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.left")
                            Text(dateString)
                        }
                        .frame(width: stripWidth)
                        Spacer(minLength: 0)
                    }
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white.opacity(willCommit ? 1.0 : 0.85))
                .frame(width: screenWidth, height: barHeight)
            }
            .opacity(0.5 + 0.5 * progress)
            .animation(.easeOut(duration: 0.12), value: willCommit)
        }
    }

    @ViewBuilder
    private func barFor(dayDelta: Int) -> some View {
        let isToday = (scroll.dayOffset + dayDelta) == 0
        TimebarView(
            startHour: renderStartHour,
            endHour: renderEndHour,
            horizontalInset: edgeInset,
            events: isToday ? displayedEvents : [],
            currentTime: isToday ? currentHour : nil,
            verticalProgress: verticalProgress,
            bouncyProgress: bouncyProgress,
            compactHeight: collapsedBarHeight
        )
        .frame(width: barWidth(expanded: isExpanded), height: barHeight)
    }

    /// Companion to `barCarousel` that draws only the titles + colored
    /// connector stems. Mirrors the bar carousel's HStack / offset / clip
    /// exactly so the two layers stay pixel-aligned, but deliberately skips
    /// `.drawingGroup()` — the rasterisation that the bar layer relies on
    /// for cheap horizontal scrolling would also flatten per-event spring
    /// animations on the title y, collapsing them back to a single-frame
    /// snap. Keeping titles in their own non-rasterised carousel is what
    /// lets SwiftUI actually interpolate the notch dodge.
    @ViewBuilder
    private func titlesCarousel() -> some View {
        HStack(spacing: 0) {
            titlesFor(dayDelta: -1)
            titlesFor(dayDelta: 0)
            titlesFor(dayDelta: 1)
        }
        .frame(
            width: carouselWidth(expanded: isExpanded),
            height: barHeight,
            alignment: .leading
        )
        .offset(x: -scroll.scrollOffset)
        .frame(width: screenWidth, height: barHeight, alignment: .leading)
        .clipped()
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func titlesFor(dayDelta: Int) -> some View {
        let isToday = (scroll.dayOffset + dayDelta) == 0
        TimebarTitlesOverlay(
            events: isToday ? displayedEvents : [],
            startHour: renderStartHour,
            endHour: renderEndHour,
            horizontalInset: edgeInset,
            verticalProgress: verticalProgress,
            bouncyProgress: bouncyProgress,
            compactHeight: collapsedBarHeight,
            notchOverlay: notchOverlayForBar(dayDelta: dayDelta),
            dateOverlay: dateOverlayForBar(dayDelta: dayDelta)
        )
        .frame(width: barWidth(expanded: isExpanded), height: barHeight)
    }

    /// Compact-mode event chips: the active event (always, while one is
    /// running) and the next upcoming event (only if it starts within 60
    /// minutes). Both fade out as the bar expands — expanded view already
    /// shows titles inline. Each chip skips itself when its anchor lands in
    /// the notch zone or off-screen.
    @ViewBuilder
    private var eventChipsView: some View {
        let chips = chipsToRender
        let chipOpacity = max(0.0, min(1.0, 1.0 - Double(verticalProgress)))
        let chipY: CGFloat = max(2, collapsedBarHeight - 20)

        if !chips.isEmpty && chipOpacity > 0.01 {
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(chips) { chip in
                    eventChip(for: chip, opacity: chipOpacity, y: chipY)
                }
            }
            .frame(width: screenWidth, height: TimebarPanel.fixedHeight, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func eventChip(for chip: ChipModel, opacity: Double, y: CGFloat) -> some View {
        let inNotch: Bool = {
            guard let notch = notchRectInWindow else { return false }
            return chip.anchorX > notch.minX - 80 && chip.anchorX < notch.maxX
        }()
        let onScreen = chip.anchorX > -40 && chip.anchorX < screenWidth + 4

        if !inNotch && onScreen {
            HStack(spacing: 5) {
                Text(chip.event.title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundColor(chip.event.color)
                Text(chip.timeLabel)
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundColor(chip.event.color.opacity(0.65))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(
                Capsule()
                    .fill(Color.black.opacity(0.55))
                    .overlay(
                        Capsule()
                            .stroke(
                                chip.event.color.opacity(chip.isActive ? 0.55 : 0.35),
                                lineWidth: 0.5
                            )
                    )
            )
            .fixedSize()
            .opacity(opacity)
            .offset(x: chip.anchorX, y: y)
        }
    }

    /// Invisible click-targets per visible event, enabled only in the
    /// expanded view (where the user is intentionally interacting). Each
    /// target sets a pointer cursor on hover and opens Calendar.app on
    /// click. We render targets only for today's events on today's page —
    /// other days carry empty event lists in the carousel.
    @ViewBuilder
    private var eventHitTargetsView: some View {
        if barController.state == .expanded && scroll.dayOffset == 0 {
            let bw = barWidth(expanded: isExpanded)
            let pph = pxPerHour(expanded: isExpanded)

            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(displayedEvents) { event in
                    let x = bw + edgeInset + pph * CGFloat(event.startHour) - scroll.scrollOffset
                    let w = max(1, pph * CGFloat(event.endHour - event.startHour))
                    if x + w > 0 && x < screenWidth {
                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: w, height: barHeight)
                            .onHover { hovering in
                                if hovering {
                                    NSCursor.pointingHand.push()
                                } else {
                                    NSCursor.pop()
                                }
                            }
                            .onTapGesture {
                                openInCalendar(event: event)
                            }
                            .offset(x: x, y: 0)
                    }
                }
            }
            .frame(width: screenWidth, height: barHeight, alignment: .topLeading)
        }
    }

    var body: some View {
        let dateFontSize: CGFloat = 28
        let totalHeight = Self.glowTopPadding + barHeight

        ZStack(alignment: .top) {
            // Visual layer — bar + date. Hidden via opacity when the cursor
            // is in the menubar "ears" so the system status items stay readable.
            VStack(spacing: 0) {
                Color.clear
                    .frame(width: screenWidth, height: Self.glowTopPadding)

                ZStack(alignment: .topLeading) {
                    barCarousel()
                    titlesCarousel()
                    overscrollOverlay

                    // Date pinned to the bar's bottom-left corner via a
                    // dedicated VStack (pushed down by a Spacer) so the
                    // outer ZStack can stay top-anchored — anchoring the
                    // outer ZStack to .bottomLeading made the bar's content
                    // visually drift downward as the bar's frame animated
                    // open, since growing height with a bottom-anchor pins
                    // content to the bottom edge.
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        HStack(spacing: 0) {
                            Text(displayedDateString)
                                .font(.system(size: dateFontSize, weight: .semibold))
                                .foregroundColor(.white.opacity(0.85))
                                .opacity(Double(verticalProgress))
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, edgeInset)
                        // Lifted off the bar's bottom edge so the date sits
                        // closer to the timeline's vertical center instead
                        // of hugging the lower edge — visually it now reads
                        // as part of the bar rather than something hanging
                        // off the bottom.
                        .padding(.bottom, 30)
                    }
                    .frame(width: screenWidth, height: barHeight, alignment: .topLeading)
                    .allowsHitTesting(false)
                }
                .frame(width: screenWidth, height: barHeight)

                Spacer(minLength: 0)
            }
            .frame(width: screenWidth, height: TimebarPanel.fixedHeight, alignment: .top)
            .opacity(contentOpacity)

            // Decorative outline that wraps the notch contour. Only on screens
            // that actually have a notch.
            if let notchRect = notchRectInWindow {
                NotchOutlineView(notchRect: notchRect, verticalProgress: verticalProgress)
                    .frame(width: screenWidth, height: notchRect.height + 4)
                    .opacity(contentOpacity)
                    .allowsHitTesting(false)

                // Colored event wrap on top of the neutral outline. Each event
                // whose hours overlap the notch zone paints its own arc/path
                // along the notch contour in its color.
                NotchEventWrapView(
                    notchRect: notchRect,
                    verticalProgress: verticalProgress,
                    segments: notchEventSegments
                )
                .frame(width: screenWidth, height: notchRect.height + 4)
                .opacity(contentOpacity)
                .allowsHitTesting(false)
            }

            // Compact-mode event chips (active + upcoming). Layered above
            // the notch overlays so they read cleanly when adjacent.
            eventChipsView
                .opacity(contentOpacity)

            // Per-event click targets active only in the expanded view.
            // Topmost so hover/click reach them before any decorative layer.
            eventHitTargetsView
        }
        .frame(width: screenWidth, height: TimebarPanel.fixedHeight, alignment: .top)
        .background(alignment: .top) {
            ZStack {
                VisualEffectBackground()
                Color.black.opacity(0.25)
            }
            .frame(width: screenWidth, height: totalHeight)
            // Soft fade-out along the bottom edge so the blur doesn't end
            // on a hard horizontal line — the material thins out into the
            // wallpaper instead of being clipped sharply. Fade starts late
            // (~82% down) and falls off steeply, so the panel reads as
            // mostly solid with just a thin dissolve at the very bottom.
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .white, location: 0.0),
                        .init(color: .white, location: 0.82),
                        .init(color: .white.opacity(0.45), location: 0.95),
                        .init(color: .clear, location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .opacity(Double(verticalProgress))
            .allowsHitTesting(false)
        }
        // SwiftUI by default reserves the notch's safe-area inset on M-series
        // displays — without this, the entire bar is pushed down by ~32pt
        // and the event line sits below the screen's top edge instead of
        // flush with it. We're an overlay that intentionally extends to
        // y=0 of the panel (which equals the very top of the screen).
        .ignoresSafeArea(.all, edges: .top)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            let willExpand = !isExpanded
            let target = makeGeometry(expanded: willExpand)
                .centralNaturalOffset(dayOffset: scroll.dayOffset)
            withAnimation(TimebarAnimations.toggle(willExpand: willExpand)) {
                isExpanded = willExpand
                scroll.setOffsetForExpansion(target)
            }
        }
        .onAppear {
            scroll.bootstrap(
                geometry: makeGeometry(expanded: isExpanded),
                geometryProvider: { makeGeometry(expanded: isExpanded) }
            )
            onContentHeightChange?(totalHeight)
            barController.start(expandedTotalHeight: expandedTotalHeight)
            onIgnoresMouseChange?(barController.state != .expanded)

            // Drive time-dependent re-renders. 30s resolution is enough for
            // a minute-precision chip — at worst we lag a half-minute.
            clockTimer?.invalidate()
            clockTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { _ in
                DispatchQueue.main.async {
                    clockTick = Date()
                }
            }

            wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
                scroll.handleWheel(event, geometry: makeGeometry(expanded: isExpanded))
                return event
            }
        }
        .onDisappear {
            if let monitor = wheelMonitor {
                NSEvent.removeMonitor(monitor)
                wheelMonitor = nil
            }
            barController.stop()
            scroll.cancelAllPendingWork()
            clockTimer?.invalidate()
            clockTimer = nil
        }
        .onChange(of: barHeight) { _, newBarHeight in
            onContentHeightChange?(Self.glowTopPadding + newBarHeight)
        }
        .onChange(of: barController.state) { _, newState in
            onIgnoresMouseChange?(newState != .expanded)

            let willExpand = (newState == .expanded)
            let target: CGFloat = willExpand ? 1 : 0
            withAnimation(TimebarAnimations.master(willExpand: willExpand)) {
                stickProgress = target
            }
            withAnimation(TimebarAnimations.bouncy(willExpand: willExpand)) {
                bouncyProgress = target
            }

            // Cursor left the expanded zone — drop any deferred slide-back
            // and converge to the now-anchor immediately so the next time
            // the user reveals the bar it's already at "home".
            if !willExpand {
                scroll.cancelReturnToNow()
                scroll.returnToNow(
                    animation: scroll.returnToNowOnCollapseAnimation,
                    geometry: makeGeometry(expanded: isExpanded)
                )
            }
        }
    }
}
