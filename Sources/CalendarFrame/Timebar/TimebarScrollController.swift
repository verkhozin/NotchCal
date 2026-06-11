import SwiftUI
import AppKit

/// All the geometry the scroll controller needs to do its job. Built fresh
/// by `ContentView` on every call into the controller — it changes whenever
/// the bar is expanded/collapsed (which alters `pxPerHour` and `barWidth`)
/// or the wall clock advances (`currentHour`). Keeping it as a value type
/// lets the controller stay free of any direct dependency on the view.
struct TimebarGeometry {
    let isExpanded: Bool
    let currentHour: Double
    let screenWidth: CGFloat
    let edgeInset: CGFloat
    let nowAnchorRatio: CGFloat
    let renderStartHour: Double
    let pxPerHour: CGFloat
    let barWidth: CGFloat

    var carouselWidth: CGFloat { barWidth * 3 }

    /// Min/max in-bounds `scrollOffset` for the central bar. Outside this
    /// range the rubber band kicks in.
    var centralScrollBounds: (left: CGFloat, right: CGFloat) {
        let left = barWidth
        let right = max(left, 2 * barWidth - screenWidth)
        return (left, right)
    }

    /// "Natural" landing offset for today (anchored near the now-marker) or
    /// neutral left edge for any other day. Passing `dayOffset` of the
    /// controller lets us answer "where should the bar settle?" both for
    /// auto-return and for the expand/collapse snap.
    func centralNaturalOffset(dayOffset: Int) -> CGFloat {
        let centralLeft = barWidth
        if dayOffset == 0 {
            let nowContentX = edgeInset + pxPerHour * CGFloat(currentHour - renderStartHour)
            let withinDay = max(0, min(barWidth - screenWidth, nowContentX - screenWidth * nowAnchorRatio))
            return centralLeft + withinDay
        } else {
            return centralLeft
        }
    }
}

/// Owns the horizontal scroll state for the timebar carousel: the current
/// offset, the active day, and all the work-item bookkeeping that comes
/// with rubber-band physics + page-turn commits + auto-return-to-now. The
/// view reads `scrollOffset` and `dayOffset` and dispatches events into the
/// controller; the controller mutates state through its own `withAnimation`
/// calls so springs land consistently no matter who triggered them.
@MainActor
final class TimebarScrollController: ObservableObject {
    @Published private(set) var scrollOffset: CGFloat = 0
    @Published private(set) var dayOffset: Int = 0

    private var rawScrollOffset: CGFloat = 0
    private var dragStartOffset: CGFloat = 0
    private var wasPastThreshold: Bool = false
    private var ignoreScrollMomentum: Bool = false

    private var wheelSnapWork: DispatchWorkItem?
    private var dayCommitWork: DispatchWorkItem?
    private var returnToNowWork: DispatchWorkItem?

    /// Called from inside scheduled work items to refresh geometry at fire
    /// time. A 1.5-second auto-return must use the *current* `isExpanded`
    /// rather than whatever was active when the timer was set — otherwise
    /// a double-tap mid-idle would leave the bar springing to the old
    /// anchor for the old zoom level. Set in `bootstrap`.
    private var geometryProvider: (() -> TimebarGeometry)?

    /// Visible (rubber-banded) overshoot at which a release commits to the
    /// neighbor day. Lower than the raw pull because of the rubber-band
    /// curve — at d ≈ 316 cap, this is reached around ~165 raw pixels.
    let pageThreshold: CGFloat = 75
    /// How long we wait after the commit spring is launched before silently
    /// swapping dayOffset. Matches the perceptual settle time of the spring
    /// (response 0.42, damping 0.86) so the swap is invisible.
    private let dayCommitSwapDelay: Double = 0.46
    /// Idle time after a within-bounds scroll settles before the timeline
    /// slides itself back to the now-anchor on today. Long enough for the
    /// user to actually read what they scrolled to before the view drifts.
    private let returnToNowIdleDelay: Double = 1.5

    /// Page-turn spring. Tuned for "weighted but quick" — enough response to
    /// read as a deliberate snap, damping high enough that the bar doesn't
    /// visibly oscillate on landing.
    private var commitAnimation: Animation {
        .spring(response: 0.42, dampingFraction: 0.86)
    }

    /// Bounce-back spring used when the user pulls but doesn't cross the
    /// commit threshold. Quick and dead — no overshoot.
    private var snapBackAnimation: Animation {
        .spring(response: 0.30, dampingFraction: 0.94)
    }

    /// Auto-return to now-anchor after the user has finished scrolling and
    /// gone idle. A bit slower than snap-back so it reads as the bar
    /// "deciding" to come home, not a reflex bounce.
    var returnToNowAnimation: Animation {
        .spring(response: 0.55, dampingFraction: 0.88)
    }

    /// Faster variant used when the bar is collapsing (cursor has left the
    /// expanded zone) — the user already moved on, so we converge quickly.
    var returnToNowOnCollapseAnimation: Animation {
        .spring(response: 0.40, dampingFraction: 0.92)
    }

    struct OverscrollState: Equatable {
        let direction: Int
        let amount: CGFloat
    }

    func overscrollState(geometry: TimebarGeometry) -> OverscrollState? {
        let bw = geometry.barWidth
        let pastRight = (scrollOffset + geometry.screenWidth) - 2 * bw
        let pastLeft = bw - scrollOffset
        if pastRight > 0 { return OverscrollState(direction: 1, amount: pastRight) }
        if pastLeft > 0 { return OverscrollState(direction: -1, amount: pastLeft) }
        return nil
    }

    /// Seed the offset to today's natural anchor and wire up the provider
    /// that scheduled work items use to refresh geometry at fire time.
    /// Called once on appear.
    func bootstrap(geometry: TimebarGeometry, geometryProvider: @escaping () -> TimebarGeometry) {
        self.geometryProvider = geometryProvider
        let initial = geometry.centralNaturalOffset(dayOffset: dayOffset)
        scrollOffset = initial
        rawScrollOffset = initial
        dragStartOffset = initial
    }

    /// Set the offset directly (used by the expand/collapse double-tap so
    /// the caller's outer `withAnimation` drives the spring on `scrollOffset`).
    func setOffsetForExpansion(_ target: CGFloat) {
        cancelReturnToNow()
        scrollOffset = target
        dragStartOffset = target
        rawScrollOffset = target
    }

    /// Wheel handler. Mirrors the original closure in `ContentView.onAppear`
    /// one-to-one — gesture phase decides whether to settle immediately
    /// (overscroll release) or schedule a deferred settle.
    func handleWheel(_ event: NSEvent, geometry: TimebarGeometry) {
        // A new trackpad gesture starts: reset the momentum guard so
        // we accept input again.
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            ignoreScrollMomentum = false
        }
        // If we already committed this gesture, drop residual momentum
        // events so the bar doesn't keep tugging after the decision.
        if ignoreScrollMomentum && !event.momentumPhase.isEmpty {
            if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
                ignoreScrollMomentum = false
            }
            return
        }

        // If a day commit is mid-spring and the user starts scrolling
        // again, drop the pending swap and let them take over from
        // the current visual position.
        cancelPendingDayCommit()
        // Any active scroll resets the idle timer behind the auto
        // return-to-now slide.
        cancelReturnToNow()

        let dx: CGFloat = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            ? event.scrollingDeltaX
            : event.scrollingDeltaY
        rawScrollOffset = rawScrollOffset - dx
        scrollOffset = applyRubberBand(rawScrollOffset, geometry: geometry)
        dragStartOffset = scrollOffset

        let bounds = geometry.centralScrollBounds
        let pastRight = scrollOffset - bounds.right
        let pastLeft = bounds.left - scrollOffset
        let isPast = pastRight >= pageThreshold || pastLeft >= pageThreshold
        let inOverscroll = pastRight > 0 || pastLeft > 0

        if isPast && !wasPastThreshold {
            triggerThresholdHaptic()
        }
        wasPastThreshold = isPast
        if !inOverscroll {
            wasPastThreshold = false
        }

        // Trackpad fingers lifted in overscroll: settle now and drop
        // the momentum tail so the rubber band doesn't keep
        // stretching after the snap/commit decision. In-bounds
        // releases flow through the normal settle path so momentum
        // can carry the timeline naturally.
        if event.phase.contains(.ended) && inOverscroll {
            wheelSnapWork?.cancel()
            wheelSnapWork = nil
            ignoreScrollMomentum = true
            handleSettle(geometry: geometry)
        } else {
            scheduleWheelSettle(geometry: geometry)
        }
    }

    /// Animate `scrollOffset` back to today's natural anchor. No-op on
    /// non-today pages and on already-anchored offsets. Used both for the
    /// idle auto-return and the immediate-on-collapse case (caller picks
    /// the spring).
    func returnToNow(animation: Animation, geometry: TimebarGeometry) {
        guard dayOffset == 0 else { return }
        let target = geometry.centralNaturalOffset(dayOffset: 0)
        guard abs(scrollOffset - target) > 0.5 else { return }
        withAnimation(animation) {
            scrollOffset = target
            dragStartOffset = target
        }
        rawScrollOffset = target
    }

    func cancelReturnToNow() {
        returnToNowWork?.cancel()
        returnToNowWork = nil
    }

    /// Tear down all pending dispatch work. Called from `onDisappear`.
    func cancelAllPendingWork() {
        wheelSnapWork?.cancel()
        wheelSnapWork = nil
        dayCommitWork?.cancel()
        dayCommitWork = nil
        returnToNowWork?.cancel()
        returnToNowWork = nil
    }

    // MARK: - Private

    /// Two-stage rubber band. Below the page threshold it follows Apple's
    /// UIScrollView formula — f(x, d, c) = (1 − 1 / (x · c / d + 1)) · d —
    /// so the pull up to the commit point feels familiar. Past the threshold
    /// a second, much stiffer band kicks in with a tiny asymptote, so no
    /// matter how hard the user pulls past the trigger they only see a few
    /// extra pixels of overshoot. Keeps the post-threshold zone tight and
    /// non-committal instead of letting the bar slide far away.
    private func appleRubberBand(_ overshoot: CGFloat, screenWidth: CGFloat) -> CGFloat {
        guard overshoot > 0 else { return 0 }
        let c: CGFloat = 0.55
        let d: CGFloat = max(220, min(360, screenWidth * 0.22))
        let firstStage = (1.0 - 1.0 / (overshoot * c / d + 1.0)) * d
        if firstStage <= pageThreshold { return firstStage }

        // Inverse of the first stage at firstStage = pageThreshold gives the
        // raw overshoot at which we cross the trigger. Everything beyond that
        // feeds into a much tighter band.
        let overshootAtThreshold = pageThreshold * d / (c * (d - pageThreshold))
        let extraOvershoot = overshoot - overshootAtThreshold
        let extraC: CGFloat = 0.22
        let extraD: CGFloat = 22
        let extraVisible = (1.0 - 1.0 / (extraOvershoot * extraC / extraD + 1.0)) * extraD
        return pageThreshold + extraVisible
    }

    private func applyRubberBand(_ x: CGFloat, geometry: TimebarGeometry) -> CGFloat {
        let bounds = geometry.centralScrollBounds
        if x < bounds.left {
            return bounds.left - appleRubberBand(bounds.left - x, screenWidth: geometry.screenWidth)
        }
        if x > bounds.right {
            return bounds.right + appleRubberBand(x - bounds.right, screenWidth: geometry.screenWidth)
        }
        return x
    }

    /// Subtle "you've reached the trigger point" feedback while the user is
    /// still pulling. iOS pull-to-refresh uses a similar light tap.
    private func triggerThresholdHaptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// Solid "page has turned" feedback fired the moment we decide to commit
    /// to the neighbor day. Pairs with the snap animation.
    private func triggerCommitHaptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }

    private func handleSettle(geometry: TimebarGeometry) {
        let bounds = geometry.centralScrollBounds
        let pastRight = scrollOffset - bounds.right
        let pastLeft = bounds.left - scrollOffset

        if pastRight >= pageThreshold {
            commitDayChange(direction: 1, geometry: geometry)
        } else if pastLeft >= pageThreshold {
            commitDayChange(direction: -1, geometry: geometry)
        } else if pastRight > 0 || pastLeft > 0 {
            snapBackToBounds(geometry: geometry)
            scheduleReturnToNow(geometry: geometry)
        } else {
            wasPastThreshold = false
            scheduleReturnToNow(geometry: geometry)
        }
    }

    private func scheduleWheelSettle(geometry: TimebarGeometry) {
        wheelSnapWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.handleSettle(geometry: self.geometryProvider?() ?? geometry)
        }
        wheelSnapWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    private func cancelPendingDayCommit() {
        dayCommitWork?.cancel()
        dayCommitWork = nil
    }

    /// Snap to the neighbor day in a single continuous spring.
    ///
    /// We animate `scrollOffset` in the OLD frame all the way to the
    /// equivalent of the new day's natural landing position (e.g. forward:
    /// `2 * bw` shows the right neighbor at the new central anchor). Once
    /// the spring has visually settled we silently swap `dayOffset` and
    /// shift `scrollOffset` by the bar width — the carousel content is
    /// translation-invariant under that pair, so the swap is invisible.
    ///
    /// This produces one smooth motion instead of the previous "instant
    /// teleport + spring" two-phase commit, which depended on SwiftUI
    /// render ordering and produced a small jolt on landing.
    private func commitDayChange(direction: Int, geometry: TimebarGeometry) {
        let bw = geometry.barWidth
        // Forward (+1): land at 2*bw → showing the right neighbor at its
        // left edge (mirrors original "show start of next day" intent).
        // Backward (-1): land at bw - screenWidth → showing the left neighbor
        // at its right edge ("show end of previous day").
        let targetInOldFrame: CGFloat = direction > 0 ? 2 * bw : bw - geometry.screenWidth
        let snapshotDayOffset = dayOffset

        triggerCommitHaptic()
        cancelPendingDayCommit()
        cancelReturnToNow()

        withAnimation(commitAnimation) {
            scrollOffset = targetInOldFrame
            dragStartOffset = targetInOldFrame
        }
        rawScrollOffset = targetInOldFrame
        wasPastThreshold = false

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // Bail if anything has shifted dayOffset since we scheduled this
            // — typically because the user re-engaged the wheel mid-commit.
            guard self.dayOffset == snapshotDayOffset else { return }

            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                self.dayOffset += direction
                self.scrollOffset -= CGFloat(direction) * bw
                self.rawScrollOffset = self.scrollOffset
                self.dragStartOffset = self.scrollOffset
            }
            self.dayCommitWork = nil
        }
        dayCommitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + dayCommitSwapDelay, execute: work)
    }

    /// Pull was below threshold — bounce back to the nearest in-bounds
    /// position with a quick, dead spring.
    private func snapBackToBounds(geometry: TimebarGeometry) {
        let bounds = geometry.centralScrollBounds
        let target = max(bounds.left, min(bounds.right, scrollOffset))
        withAnimation(snapBackAnimation) {
            scrollOffset = target
            dragStartOffset = target
        }
        rawScrollOffset = target
        wasPastThreshold = false
    }

    /// Schedule a deferred slide-back to "now" after `returnToNowIdleDelay`
    /// seconds of scroll inactivity. Each new wheel event cancels and
    /// reschedules so the timer only fires once the user is genuinely idle.
    /// Skipped on non-today pages — paging to tomorrow/yesterday is a
    /// deliberate intent we don't undo automatically.
    private func scheduleReturnToNow(geometry: TimebarGeometry) {
        guard dayOffset == 0 else { return }
        cancelReturnToNow()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.returnToNow(
                animation: self.returnToNowAnimation,
                geometry: self.geometryProvider?() ?? geometry
            )
            self.returnToNowWork = nil
        }
        returnToNowWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + returnToNowIdleDelay, execute: work)
    }
}
