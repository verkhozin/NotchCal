<p align="center">
  <img src="docs/notchcal.png" alt="NotchCal" width="128" />
</p>

<h1 align="center">NotchCal</h1>

<p align="center">A live calendar timeline that hugs the menu bar on macOS — your day in ambient peripheral vision, wrapped around the notch.</p>

A thin bar sits along the top edge of the screen and paints today's events as a horizontal timeline. As the hour progresses, events slide past the notch and wrap its contour in their own color. Move the cursor into the notch zone and the bar blooms downward to reveal hour labels, full event titles, and a live now-marker. Scroll horizontally to navigate the day; pull past the edge to page to yesterday or tomorrow.

## Details that make it feel alive

- **Notch as a frame** — colored event segments paint along the notch's lower contour, snapping to its rounded corners when an event spans them, breaking with a sharp vertical when it ends mid-arc
- **Dual-spring expand** — hover triggers two synchronised springs: a calm master that drives the bar's overall open, and an underdamped companion that gives the ticks and titles a visible bounce
- **Apple rubber-band scroll** — horizontal pulls past the day's edges follow UIScrollView's exact formula, with a stiffer second-stage band past the commit threshold so the timeline never drifts far
- **Two-stage haptics** — an alignment tap when the pull crosses the page threshold, a level-change tap when it commits to the neighbor day
- **Page-turn preview** — pulling past the edge blurs the bar into a gradient strip and shows the neighbor date with a direction arrow, brightening as the commit threshold approaches
- **Auto return-to-now** — after 1.5s of scroll idle, the timeline springs itself back to the current-time anchor
- **Live chips** — in the compact state, the active event and any event starting within 60 minutes float above the bar with their remaining time, fading out as the bar expands
- **Menu-bar etiquette** — clicking a system status item (Control Center, clock) suppresses the bar; it returns the moment that menu dismisses, and stays out of the way the whole time
- **Click to open** — every visible event is a target that opens Calendar.app at the exact event via the `ical://ekevent/` deep link, with a `calshow:` fallback by date

## What's inside

About 3,000 lines of Swift. `TimebarPanel` is the borderless `NSWindow` overlay (not `NSPanel` — accessory apps can't make panels key, which kills the first click); it sits above `.statusBar` level and stays stationary across spaces and full-screen aux contexts. `ContentView` is the SwiftUI root: the three-day carousel, scroll handling, and notch geometry, with `TimebarScrollController` doing the rubber-band math and `BarStateController` driving expand/collapse from global mouse monitors, including click suppression around the menu bar. `TimebarView` is the `Canvas`-driven renderer for ticks, hour labels, events, and the now-marker. `CalendarSource` wraps `EKEventStore`, owns the permission flow, listens for `EKEventStoreChanged` so edits in Calendar.app refresh the bar without a restart, and re-fetches at the next midnight so the timeline rolls over on its own. `MenuBarController` owns the status-item menu — toggle the timeline, manage calendar access, quit.

## Requirements

- macOS 14+ (uses `requestFullAccessToEvents` and the notch safe-area APIs)
- Xcode 15+ (Swift 5.9)
- A Mac with a notch is recommended — the bar still works on flat displays, the notch wrap simply omits itself

## Build & run

```bash
brew install xcodegen          # one time
xcodegen                       # regenerate CalendarFrame.xcodeproj from project.yml
open CalendarFrame.xcodeproj   # then ⌘R in Xcode
```

The app launches as an accessory — no Dock icon; a small calendar status item in the menu bar is the only chrome (toggle the timeline, manage calendar access, quit). On first run macOS will ask for **Calendar** permission; grant it in *System Settings → Privacy & Security → Calendars* so the bar can render your real events. Until permission is granted the bar shows a demo day so the UI is never blank.

There is no hotkey. Move the cursor into the notch zone and the bar expands; move it away and it collapses back to a thin strip. Scroll horizontally on the bar to navigate the day, pull past either edge to page to the neighbor day, double-click to lock the expanded view.

## Status

A visual exploration, not a shipped product. The single-display assumption and the lack of a settings UI are the obvious next steps. Per-calendar color theming (work / personal / focus), multi-monitor sync, and a fullscreen reveal hotkey are on the roadmap.
