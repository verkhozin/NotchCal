import SwiftUI
import AppKit

/// Borderless overlay window mirroring the configuration used by NotchDrop /
/// DynamicNotchKit / boring.notch — the well-known open-source Mac apps that
/// sit in the notch / menu-bar zone and stay fully interactive (hover, click,
/// scroll). Critical bits: plain NSWindow (not NSPanel — NSPanel suppresses
/// events when the app isn't key), styleMask without `.nonactivatingPanel`,
/// `canBecomeKey == true`, and a level above `.statusBar` so the system menu
/// bar can't steal events in the notch area.
final class TimebarPanel: NSWindow {
    /// Fixed panel height covering the largest possible expanded layout.
    /// We never resize the window — keeping it constant lets SwiftUI animate
    /// freely inside without fighting an NSHostingView re-center on every frame.
    static let fixedHeight: CGFloat = 220

    init(screen: NSScreen) {
        let full = screen.frame
        let initialHeight = Self.fixedHeight
        let rect = NSRect(
            x: full.minX,
            y: full.maxY - initialHeight,
            width: full.width,
            height: initialHeight
        )

        super.init(
            contentRect: rect,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        self.level = .statusBar + 8
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .stationary,
            .ignoresCycle,
            .fullScreenAuxiliary
        ]
        self.isMovable = false
        self.isMovableByWindowBackground = false
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = false
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// AppKit by default constrains windows so they do not cover the menu bar.
    /// We are an overlay HUD that needs to sit on top of the menu bar / notch
    /// area, so we return the requested rect unchanged.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }

    /// Intentionally a no-op. The panel is fixed at `fixedHeight`; SwiftUI
    /// content top-aligns inside via a trailing `Spacer`, so growing/shrinking
    /// the bar never moves the window itself.
    func resizeToContentHeight(_ height: CGFloat) {
        // no-op
    }
}

/// Hosting view that lets the very first click reach SwiftUI even when the
/// owning app is in `.accessory` policy and the panel is non-key. Without this
/// the first click on a non-active app is consumed by AppKit just to "activate"
/// the window — which never happens for accessory apps, so the click is lost.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }
}
