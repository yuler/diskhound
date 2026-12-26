import AppKit
import CoreGraphics
import DiskhoundCore

/// Pure CoreGraphics vector renderer for Diskhound's dynamic hound-platter icon.
///
/// Renders:
/// - The geometric hound silhouette + eye
/// - 4 concentric hard-drive platter rings
/// - A rotating negative-space radial cutout with an embedded slender colored pointer core
/// - A 10-segment outer progress arc (7 green + 2 yellow + 1 red) anchored to warning/critical thresholds
enum DynamicIconRenderer {
    enum Style {
        /// macOS Dock icon with HIG squircle inset, dark gradient tile, and subtle rim highlight.
        case dock
        /// In-app rounded logo mark (fills full bounds without outer macOS Dock margin).
        case appLogo
        /// macOS Menu Bar tray icon (transparent background, zoomed mark, adaptive foreground, bold strokes).
        case menuBar(isDarkMenuBar: Bool)
    }

    // Palette aligned with Diskhound's original #4EDC80 emerald green + crisp warning/critical colors
    static func zoneColor(_ zone: DiskGaugeZone) -> NSColor {
        switch zone {
        case .ok:
            return NSColor(srgbRed: 0.306, green: 0.863, blue: 0.502, alpha: 1.0) // #4EDC80
        case .warning:
            return NSColor(srgbRed: 0.961, green: 0.718, blue: 0.153, alpha: 1.0) // #F5B727
        case .critical:
            return NSColor(srgbRed: 1.000, green: 0.271, blue: 0.227, alpha: 1.0) // #FF453A
        }
    }

    /// Renders a standalone dynamic icon image (for Dock or in-app `AppLogoView`).
    static func renderIcon(
        gauge: DiskGaugeState,
        size: NSSize,
        style: Style
    ) -> NSImage {
        let image = NSImage(size: size, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            drawArtwork(in: ctx, rect: rect, gauge: gauge, style: style)
            if case .dock = style, DiskhoundPaths.isDevBundle {
                drawDevDockBadge(in: rect)
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    /// Renders the complete Menu Bar composite image (dynamic tray icon + optional space readout + 3pt colored bar).
    static func renderMenuBarCompositeImage(
        gauge: DiskGaugeState,
        showMetric: Bool,
        text: String
    ) -> NSImage {
        let height: CGFloat = 18.0
        let iconSize: CGFloat = 17.0
        let iconSpacing: CGFloat = 4.0
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
        let textSize = (text as NSString).size(withAttributes: [.font: font])
        let metricWidth = showMetric ? max(32.0, ceil(textSize.width) + 2.0) : 0.0
        let totalWidth = showMetric ? (iconSize + iconSpacing + metricWidth) : height

        let image = NSImage(size: NSSize(width: totalWidth, height: height), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

            // Detect current effective appearance so wolf + rings + text stay crisp on both light and dark menu bars
            let appearance = NSAppearance.currentDrawing()
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let fgColor: NSColor = isDark ? .white : NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1.0)
            let accentColor = zoneColor(gauge.activeZone)
            let trackColor = fgColor.withAlphaComponent(isDark ? 0.24 : 0.20)

            let iconX: CGFloat = showMetric ? 0.0 : floor((rect.width - iconSize) / 2.0)
            let iconRect = NSRect(
                x: iconX,
                y: floor((rect.height - iconSize) / 2.0),
                width: iconSize,
                height: iconSize
            )
            drawArtwork(in: ctx, rect: iconRect, gauge: gauge, style: .menuBar(isDarkMenuBar: isDark))
            if DiskhoundPaths.isDevBundle {
                let dotSize: CGFloat = 5.0
                let dotRect = NSRect(
                    x: iconRect.maxX - dotSize + 1.0,
                    y: iconRect.minY,
                    width: dotSize,
                    height: dotSize
                )
                NSColor(srgbRed: 0.961, green: 0.620, blue: 0.043, alpha: 1.0).setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }

            if showMetric {
                let metricX = iconSize + iconSpacing
                let drawAttrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: fgColor,
                ]
                let textX = metricX + floor((metricWidth - textSize.width) / 2.0)
                let textRect = NSRect(x: textX, y: 0.5, width: ceil(textSize.width), height: ceil(textSize.height))
                (text as NSString).draw(in: textRect, withAttributes: drawAttrs)

                let barHeight: CGFloat = 3.0
                let barY = rect.height - barHeight - 1.5
                let trackRect = NSRect(x: metricX, y: barY, width: metricWidth, height: barHeight)
                let trackPath = NSBezierPath(roundedRect: trackRect, xRadius: barHeight / 2.0, yRadius: barHeight / 2.0)
                trackColor.setFill()
                trackPath.fill()

                let barRatio = max(0.0, min(1.0, gauge.progress))
                if barRatio > 0 {
                    let fillWidth = min(metricWidth, max(barHeight, metricWidth * CGFloat(barRatio)))
                    let fillRect = NSRect(x: metricX, y: barY, width: fillWidth, height: barHeight)
                    let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: barHeight / 2.0, yRadius: barHeight / 2.0)
                    accentColor.setFill()
                    fillPath.fill()
                }
            }

            return true
        }
        image.isTemplate = false
        return image
    }

    /// Draws an amber DEV pill badge on the Dock icon for Canary builds.
    private static func drawDevDockBadge(in rect: NSRect) {
        let scale = min(rect.width, rect.height) / 1024.0
        let badgeRect = NSRect(
            x: rect.minX + 470.0 * scale,
            y: rect.minY + 708.0 * scale,
            width: 430.0 * scale,
            height: 196.0 * scale
        )
        let pill = NSBezierPath(roundedRect: badgeRect, xRadius: 56.0 * scale, yRadius: 56.0 * scale)
        NSColor(srgbRed: 0.961, green: 0.620, blue: 0.043, alpha: 1.0).setFill()
        pill.fill()
        NSColor(srgbRed: 0.12, green: 0.08, blue: 0.02, alpha: 0.85).setStroke()
        pill.lineWidth = 10.0 * scale
        pill.stroke()

        let font = NSFont.systemFont(ofSize: 124.0 * scale, weight: .black)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(srgbRed: 0.10, green: 0.07, blue: 0.02, alpha: 1.0),
        ]
        let text = "DEV" as NSString
        let textSize = text.size(withAttributes: attrs)
        let textRect = NSRect(
            x: badgeRect.midX - textSize.width / 2.0,
            y: badgeRect.midY - textSize.height / 2.0,
            width: textSize.width,
            height: textSize.height
        )
        text.draw(in: textRect, withAttributes: attrs)
    }

    // MARK: - Core Vector Artwork (Canonical 1024x1024 y-down space)

    private static func drawArtwork(
        in ctx: CGContext,
        rect: CGRect,
        gauge: DiskGaugeState,
        style: Style
    ) {
        ctx.saveGState()
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let isMenuBar: Bool
        let markColor: NSColor
        switch style {
        case .dock, .appLogo:
            isMenuBar = false
            markColor = .white
        case .menuBar(let isDark):
            isMenuBar = true
            markColor = isDark ? .white : NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1.0)
        }

        // Map rect into canonical 1024x1024 space
        switch style {
        case .dock:
            let sx = rect.width / 1024.0
            let sy = rect.height / 1024.0
            ctx.translateBy(x: rect.minX, y: rect.minY)
            ctx.scaleBy(x: sx, y: sy)
            drawDockTileBackground(in: ctx, inset: 100.0, cornerRadius: 185.0, drawShadow: true)

        case .appLogo:
            // Fill the full square cleanly for in-app 20pt logo
            let sx = rect.width / 824.0
            let sy = rect.height / 824.0
            ctx.translateBy(x: rect.minX, y: rect.minY)
            ctx.scaleBy(x: sx, y: sy)
            ctx.translateBy(x: -100.0, y: -100.0)
            drawDockTileBackground(in: ctx, inset: 100.0, cornerRadius: 185.0, drawShadow: false)

        case .menuBar:
            // Tightly frame the mark (x: 180..850, y: 185..835 => 670x650) to maximize 18pt legibility
            let srcRect = CGRect(x: 176.0, y: 184.0, width: 676.0, height: 656.0)
            let scale = min(rect.width / srcRect.width, rect.height / srcRect.height)
            let dx = rect.midX - srcRect.midX * scale
            let dy = rect.midY - srcRect.midY * scale
            ctx.translateBy(x: dx, y: dy)
            ctx.scaleBy(x: scale, y: scale)
        }

        // Platter & gauge geometry
        let center = CGPoint(x: 530.0, y: 511.0)
        let startDeg: CGFloat = -92.0  // Top (just right of ear tip)
        let endDeg: CGFloat = 98.0     // Bottom (cleanly clear of wolf neck)
        let totalSpanDeg = endDeg - startDeg // 190° clockwise in y-down coords
        let pointerDeg = startDeg + CGFloat(gauge.progress) * totalSpanDeg
        let pointerRad = pointerDeg * .pi / 180.0

        let ringStroke: CGFloat = isMenuBar ? 35.0 : 29.5
        let wolfStroke: CGFloat = isMenuBar ? 38.0 : 31.0
        let cutoutWidth: CGFloat = isMenuBar ? 42.0 : 30.0

        // 1. Wolf silhouette + concentric platter rings inside an isolated transparency layer
        //    so the rotating negative-space cutout punches cleanly to true transparency.
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)

        ctx.setStrokeColor(markColor.cgColor)
        ctx.setFillColor(markColor.cgColor)
        ctx.setLineCap(.butt)
        ctx.setLineJoin(.miter)
        ctx.setMiterLimit(4.0)

        // Concentric platter rings
        ctx.setLineWidth(ringStroke)
        let fullRingRadii: [CGFloat] = [62.0, 116.5]
        for r in fullRingRadii {
            ctx.addArc(center: center, radius: r, startAngle: 0, endAngle: .pi * 2.0, clockwise: false)
            ctx.strokePath()
        }

        // Ring 3 & Ring 4 span behind the wolf head around the right hemisphere
        let r3Start = (-96.0 * CGFloat.pi) / 180.0
        let r3End = (98.0 * CGFloat.pi) / 180.0
        ctx.addArc(center: center, radius: 170.0, startAngle: r3Start, endAngle: r3End, clockwise: false)
        ctx.strokePath()

        let r4Start = (-93.0 * CGFloat.pi) / 180.0
        let r4End = (105.0 * CGFloat.pi) / 180.0
        ctx.addArc(center: center, radius: 224.0, startAngle: r4Start, endAngle: r4End, clockwise: false)
        ctx.strokePath()

        // Punch rotating negative-space radial slot + clean center hub hole
        ctx.saveGState()
        ctx.setBlendMode(.clear)

        // Center hub cutout
        let hubClearRadius: CGFloat = isMenuBar ? 42.0 : 44.0
        ctx.fillEllipse(in: CGRect(
            x: center.x - hubClearRadius,
            y: center.y - hubClearRadius,
            width: hubClearRadius * 2.0,
            height: hubClearRadius * 2.0
        ))

        // Radial slot cutout through all 4 platter rings along pointerRad
        let slotEnd = CGPoint(
            x: center.x + cos(pointerRad) * 246.0,
            y: center.y + sin(pointerRad) * 246.0
        )
        ctx.setLineWidth(cutoutWidth)
        ctx.setLineCap(.butt)
        ctx.move(to: center)
        ctx.addLine(to: slotEnd)
        ctx.strokePath()
        ctx.restoreGState()

        // Wolf head outline (drawn after cutout so the ear/neck stay crisp even at 0% or 100%)
        ctx.setStrokeColor(markColor.cgColor)
        ctx.setLineWidth(wolfStroke)
        ctx.setLineCap(.butt)
        ctx.setLineJoin(.miter)
        let wolfPath = makeWolfHeadPath()
        ctx.addPath(wolfPath)
        ctx.strokePath()

        // Wolf eye
        ctx.setFillColor(markColor.cgColor)
        ctx.addPath(makeWolfEyePath())
        ctx.fillPath()

        ctx.endTransparencyLayer()

        // 2. Slender colored pointer core inside the negative-space cutout
        let pointerColor = zoneColor(gauge.activeZone)
        let pointerCoreWidth: CGFloat = isMenuBar ? 19.0 : 12.0
        let pivotRadius: CGFloat = isMenuBar ? 23.0 : 16.0
        let needleLength: CGFloat = isMenuBar ? 248.0 : 246.0

        ctx.saveGState()
        ctx.setFillColor(pointerColor.cgColor)
        ctx.setStrokeColor(pointerColor.cgColor)
        ctx.setLineWidth(pointerCoreWidth)
        ctx.setLineCap(.round)

        // Small colored pivot dot at center hub
        ctx.fillEllipse(in: CGRect(
            x: center.x - pivotRadius,
            y: center.y - pivotRadius,
            width: pivotRadius * 2.0,
            height: pivotRadius * 2.0
        ))

        // Slender needle pointing straight at the active edge of the 10-segment arc
        let tip = CGPoint(
            x: center.x + cos(pointerRad) * needleLength,
            y: center.y + sin(pointerRad) * needleLength
        )
        ctx.move(to: center)
        ctx.addLine(to: tip)
        ctx.strokePath()
        ctx.restoreGState()

        // 3. Outer 10-segment threshold-anchored progress arc (7 green + 2 yellow + 1 red)
        let segmentCount = DiskGaugeState.totalSegments
        let gapDeg: CGFloat = isMenuBar ? 5.0 : 4.4
        let segSpanDeg = (totalSpanDeg - gapDeg * CGFloat(segmentCount - 1)) / CGFloat(segmentCount)
        let arcRadius: CGFloat = isMenuBar ? 288.0 : 283.0
        let arcThickness: CGFloat = isMenuBar ? 50.0 : 39.0
        let unlitAlpha: CGFloat = {
            switch style {
            case .dock, .appLogo: return 0.17
            case .menuBar(let isDark): return isDark ? 0.24 : 0.30
            }
        }()

        ctx.saveGState()
        ctx.setLineWidth(arcThickness)
        ctx.setLineCap(.butt)

        for idx in 0..<segmentCount {
            let segStartDeg = startDeg + CGFloat(idx) * (segSpanDeg + gapDeg)
            let segEndDeg = segStartDeg + segSpanDeg
            let segStartRad = segStartDeg * .pi / 180.0
            let segEndRad = segEndDeg * .pi / 180.0

            let baseColor = zoneColor(DiskGaugeState.zone(forSegment: idx))

            // Dimmed zone track (shows upcoming yellow/red zones faintly)
            ctx.setStrokeColor(baseColor.withAlphaComponent(unlitAlpha).cgColor)
            ctx.addArc(center: center, radius: arcRadius, startAngle: segStartRad, endAngle: segEndRad, clockwise: false)
            ctx.strokePath()

            // Lit portion of this segment
            let fill = gauge.fillFraction(forSegment: idx)
            if fill > 0.001 {
                let litEndRad = (segStartDeg + segSpanDeg * CGFloat(fill)) * .pi / 180.0
                ctx.setStrokeColor(baseColor.cgColor)
                ctx.addArc(center: center, radius: arcRadius, startAngle: segStartRad, endAngle: litEndRad, clockwise: false)
                ctx.strokePath()
            }
        }

        ctx.restoreGState()
        ctx.restoreGState()
    }

    private static func drawDockTileBackground(
        in ctx: CGContext,
        inset: CGFloat,
        cornerRadius: CGFloat,
        drawShadow: Bool
    ) {
        let tileRect = CGRect(x: inset, y: inset, width: 1024.0 - inset * 2.0, height: 1024.0 - inset * 2.0)
        let path = CGPath(roundedRect: tileRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

        ctx.saveGState()
        if drawShadow {
            ctx.setShadow(
                offset: CGSize(width: 0, height: 14),
                blur: 24,
                color: NSColor.black.withAlphaComponent(0.32).cgColor
            )
            ctx.setFillColor(NSColor(srgbRed: 0.09, green: 0.10, blue: 0.11, alpha: 1.0).cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        }
        ctx.restoreGState()

        // Vertical dark obsidian gradient matching original app-icon.png
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()

        let colors = [
            NSColor(srgbRed: 0.145, green: 0.153, blue: 0.165, alpha: 1.0).cgColor,
            NSColor(srgbRed: 0.075, green: 0.082, blue: 0.090, alpha: 1.0).cgColor,
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: tileRect.midX, y: tileRect.minY),
                end: CGPoint(x: tileRect.midX, y: tileRect.maxY),
                options: []
            )
        }
        ctx.restoreGState()

        // Subtle rim stroke
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.13).cgColor)
        ctx.setLineWidth(4.0)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Geometric hound profile traced from `design/app-icon.png` in 1024x1024 y-down coordinates.
    private static func makeWolfHeadPath() -> CGPath {
        let p = CGMutablePath()
        // Back of ear meets Ring 4 seamlessly near top
        p.move(to: CGPoint(x: 526, y: 287))
        p.addQuadCurve(to: CGPoint(x: 424, y: 222), control: CGPoint(x: 486, y: 244))
        // Front of ear down to forehead
        p.addLine(to: CGPoint(x: 424, y: 332))
        // Forehead down to brow
        p.addLine(to: CGPoint(x: 342, y: 388))
        // Bridge of snout down to nose tip
        p.addLine(to: CGPoint(x: 324, y: 462))
        p.addLine(to: CGPoint(x: 206, y: 544))
        // Nose underside to chin
        p.addLine(to: CGPoint(x: 254, y: 616))
        p.addLine(to: CGPoint(x: 290, y: 644))
        // Jawline back to throat
        p.addLine(to: CGPoint(x: 414, y: 612))
        p.addLine(to: CGPoint(x: 466, y: 678))
        // Neck down to bottom of Ring 4 / outer arc
        p.addLine(to: CGPoint(x: 444, y: 786))
        return p
    }

    /// Sharp geometric wolf eye in 1024x1024 y-down coordinates.
    private static func makeWolfEyePath() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 384, y: 440))
        p.addLine(to: CGPoint(x: 432, y: 436))
        p.addQuadCurve(to: CGPoint(x: 382, y: 476), control: CGPoint(x: 422, y: 470))
        p.closeSubpath()
        return p
    }
}
