import SwiftUI

/// Draws a thin glowing outline that hugs the bottom contour of the notch:
/// down the left side, around the rounded bottom-left corner, across the
/// bottom, around the bottom-right corner, and back up. Makes the timeline
/// feel like it physically wraps the notch instead of getting swallowed by it.
struct NotchOutlineView: View, Animatable {
    /// Notch bounding rect in window coordinates (window top == screen top,
    /// so the notch starts at y = 0 and extends down to y = notchHeight).
    var notchRect: CGRect
    var cornerRadius: CGFloat = 10
    var verticalProgress: CGFloat = 0

    /// Sub-point horizontal calibration. `auxiliaryTopLeftArea` is off by a
    /// retina half-pixel vs. the physical notch on M1 Pro/Max — 0.5pt = 1px
    /// at 2x scale, which matches what your eye sees.
    var horizontalOffset: CGFloat = 0.5

    var animatableData: CGFloat {
        get { verticalProgress }
        set { verticalProgress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let r = min(cornerRadius, notchRect.width / 2, notchRect.height)
            let x0 = notchRect.minX + horizontalOffset
            let x1 = notchRect.maxX + horizontalOffset
            let y0: CGFloat = 0
            let y1 = notchRect.height

            var path = Path()
            path.move(to: CGPoint(x: x0, y: y0))
            path.addLine(to: CGPoint(x: x0, y: y1 - r))
            path.addQuadCurve(
                to: CGPoint(x: x0 + r, y: y1),
                control: CGPoint(x: x0, y: y1)
            )
            path.addLine(to: CGPoint(x: x1 - r, y: y1))
            path.addQuadCurve(
                to: CGPoint(x: x1, y: y1 - r),
                control: CGPoint(x: x1, y: y1)
            )
            path.addLine(to: CGPoint(x: x1, y: y0))

            // Soft outer glow drawn first, under the main hairline.
            let glowOpacity = 0.20 + 0.30 * verticalProgress
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 2.5))
                layer.stroke(path, with: .color(.white.opacity(glowOpacity)), lineWidth: 3)
            }

            let lineOpacity = 0.45 + 0.35 * verticalProgress
            let lineWidth: CGFloat = 1.0 + 0.5 * verticalProgress
            context.stroke(path, with: .color(.white.opacity(lineOpacity)), lineWidth: lineWidth)
        }
    }
}

/// One event's intersection with the notch zone, expressed in window-X.
struct NotchEventSegment: Equatable {
    var color: Color
    var x1: CGFloat
    var x2: CGFloat
}

/// Draws colored event paths along the notch contour. For each event whose
/// horizontal range overlaps the notch, the path drops from the screen edge
/// down the side, runs along the bottom, and climbs back up — in the event's
/// color, on top of the neutral white outline. Events that cover a corner of
/// the notch use the rounded quad curve; events ending mid-bottom break with
/// a sharp 90° vertical so neighboring events don't visually merge.
struct NotchEventWrapView: View, Animatable {
    var notchRect: CGRect
    var cornerRadius: CGFloat = 10
    var horizontalOffset: CGFloat = 0.5
    var verticalProgress: CGFloat = 0
    var segments: [NotchEventSegment] = []

    var animatableData: CGFloat {
        get { verticalProgress }
        set { verticalProgress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let nx0 = notchRect.minX + horizontalOffset
            let nx1 = notchRect.maxX + horizontalOffset
            let width = nx1 - nx0
            guard width > 0 else { return }
            let r = min(cornerRadius, width / 2, notchRect.height)
            let y0: CGFloat = 0
            let y1 = notchRect.height

            let glowOpacity = 0.30 + 0.20 * verticalProgress
            let solidOpacity = 0.90 + 0.10 * verticalProgress
            let lineWidth: CGFloat = 1.4 + 0.6 * verticalProgress

            for seg in segments {
                let cx1 = max(seg.x1, nx0)
                let cx2 = min(seg.x2, nx1)
                guard cx2 > cx1 + 0.5 else { continue }

                // Snap to corners when the event reaches them, otherwise draw a
                // straight 90° break so neighboring colors stay distinct.
                let useLeftCorner = cx1 <= nx0 + 0.5
                let useRightCorner = cx2 >= nx1 - 0.5

                var path = Path()
                let leftStartX = useLeftCorner ? nx0 : cx1

                path.move(to: CGPoint(x: leftStartX, y: y0))

                if useLeftCorner {
                    path.addLine(to: CGPoint(x: nx0, y: y1 - r))
                    path.addQuadCurve(
                        to: CGPoint(x: nx0 + r, y: y1),
                        control: CGPoint(x: nx0, y: y1)
                    )
                } else {
                    path.addLine(to: CGPoint(x: cx1, y: y1))
                }

                let bottomLeft = useLeftCorner ? nx0 + r : cx1
                let bottomRight = useRightCorner ? nx1 - r : cx2
                if bottomRight > bottomLeft {
                    path.addLine(to: CGPoint(x: bottomRight, y: y1))
                }

                if useRightCorner {
                    path.addQuadCurve(
                        to: CGPoint(x: nx1, y: y1 - r),
                        control: CGPoint(x: nx1, y: y1)
                    )
                    path.addLine(to: CGPoint(x: nx1, y: y0))
                } else {
                    path.addLine(to: CGPoint(x: cx2, y: y0))
                }

                context.drawLayer { layer in
                    layer.addFilter(.blur(radius: 3))
                    layer.stroke(path, with: .color(seg.color.opacity(glowOpacity)), lineWidth: 4)
                }
                context.stroke(path, with: .color(seg.color.opacity(solidOpacity)), lineWidth: lineWidth)
            }
        }
    }
}
