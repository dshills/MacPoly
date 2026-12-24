import AppKit
import PolyCore

struct KeyCanvasColors {
    var back = NSColor.windowBackgroundColor
    var field = NSColor.textBackgroundColor
    var ink = NSColor.labelColor
    var accent = NSColor.controlAccentColor
    var isLight = false

    var faint: NSColor { ink.withAlphaComponent(0.62) }
    var warning: NSColor { isLight ? NSColor(srgbRed: 0.78, green: 0.13, blue: 0.1, alpha: 1) : NSColor(srgbRed: 1, green: 0.42, blue: 0.36, alpha: 1) }

    /// A color at part strength over the canvas, opaque so that lines hide the grid evenly.
    func over(_ color: NSColor, _ share: CGFloat) -> NSColor {
        guard share < 1, let top = color.usingColorSpace(.sRGB), let base = field.usingColorSpace(.sRGB) else { return color }
        let amount = share * top.alphaComponent
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { b + (a - b) * amount }
        return NSColor(srgbRed: mix(top.redComponent, base.redComponent), green: mix(top.greenComponent, base.greenComponent),
                       blue: mix(top.blueComponent, base.blueComponent), alpha: 1)
    }

    /// X, Y and Z, darker on light canvases so that thin lines stay readable.
    func axis(_ i: Int) -> NSColor {
        let dark: [(CGFloat, CGFloat, CGFloat)] = [(1, 0.36, 0.33), (0.28, 0.83, 0.42), (0.29, 0.6, 1)]
        let light: [(CGFloat, CGFloat, CGFloat)] = [(0.82, 0.15, 0.12), (0.08, 0.53, 0.2), (0.05, 0.38, 0.86)]
        let c = (isLight ? light : dark)[i % 3]
        return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
    }

    /// Single values, such as intensity or roughness.
    func single(_ i: Int) -> NSColor {
        let dark: [(CGFloat, CGFloat, CGFloat)] = [(1, 0.72, 0.25), (0.78, 0.55, 1), (0.25, 0.82, 0.83), (1, 0.52, 0.76)]
        let light: [(CGFloat, CGFloat, CGFloat)] = [(0.7, 0.42, 0), (0.5, 0.24, 0.8), (0, 0.47, 0.52), (0.77, 0.15, 0.47)]
        let c = (isLight ? light : dark)[i % 4]
        return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
    }
}

/// The column of names as last drawn.
struct NamesPicture {
    struct Row: Equatable { let id: KeyRow.ID, title: String, isLocked: Bool, isChosen: Bool, isFolded: Bool, top: CGFloat }
    struct Look: Equatable { let rows: [Row], size: CGSize, scale: CGFloat, colors: [CGColor], space: CGColorSpace? }
    let look: Look
    let image: CGImage
}

/// Draws what both canvases share, and the rows of the keys tab. The context is flipped: y grows downwards.
@MainActor
struct DopeSheetPainter {
    let session: KeyEditSession
    let colors: KeyCanvasColors
    let playhead: Double

    private var label: CGFloat { session.labelWidth }
    private var size: CGSize { session.size }

    func paint(_ context: CGContext) {
        guard var raster = CanvasRaster(CGRect(x: label, y: 0, width: size.width - label, height: size.height), for: context, ground: colors.field) else {
            names(context)
            return
        }
        ground(&raster)
        lanes(&raster)
        box(&raster)
        keys(&raster)
        raster.draw(in: context, isMoving: session.isDragging)
        context.saveGState()
        context.clip(to: CGRect(x: label, y: 0, width: size.width - label, height: size.height))
        overlay(context)
        context.restoreGState()
        names(context)
        pill(context)
    }

    // MARK: Shared with the curve editor

    func ground(_ raster: inout CanvasRaster) {
        guard let clip = session.clip else { return }
        let axis = session.timeline.axis
        let left = label + axis.x(frame: Double(clip.startFrame)), right = label + axis.x(frame: Double(clip.endFrame))
        let outside = raster.shade(colors.ink.withAlphaComponent(colors.isLight ? 0.05 : 0.10))
        for (a, b) in [(label, min(left, size.width)), (max(right, label), size.width)] where b > a {
            raster.fill(CGRect(x: a, y: 0, width: b - a, height: size.height), outside)
        }
        let line = raster.shade(colors.ink.withAlphaComponent(0.07))
        for frame in axis.labelFrames(width: size.width - label) {
            raster.fill(CGRect(x: (label + axis.x(frame: Double(frame))).rounded(), y: 0, width: 1, height: size.height), line)
        }
    }

    func overlay(_ context: CGContext) {
        let x = label + session.timeline.axis.x(frame: playhead)
        if x >= label - 1, x <= size.width + 1 {
            context.setFillColor(colors.accent.withAlphaComponent(0.85).cgColor)
            context.fill(CGRect(x: x - 0.75, y: 0, width: 1.5, height: size.height))
        }
        if case .box(let a, let b, _, _) = session.press {
            let rect = KeyEditSession.rect(a, b)
            context.setFillColor(colors.accent.withAlphaComponent(0.14).cgColor)
            context.fill(rect)
            context.setStrokeColor(colors.accent.cgColor)
            context.setLineWidth(1)
            context.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
        }
    }

    /// The selection with a bar at each end that stretches it.
    func box(_ raster: inout CanvasRaster) {
        guard let box = session.selectionBox else { return }
        raster.fill(box, raster.shade(colors.accent.withAlphaComponent(0.09)))
        let bar = raster.shade(colors.over(colors.accent, 0.9)), height = max(6, box.height - 6)
        for x in [box.minX, box.maxX] {
            // One step narrower at both ends, which reads as rounded.
            raster.fill(CGRect(x: x - 1.5, y: box.minY + 4, width: 3, height: height - 2), bar)
            raster.fill(CGRect(x: x - 0.75, y: box.minY + 3, width: 1.5, height: height), bar)
        }
    }

    /// The names stay the same while keys move, so they are drawn once and kept.
    func names(_ context: CGContext) {
        let scale = min(max(hypot(context.ctm.a, context.ctm.b), 0.5), 4), rect = CGRect(x: 0, y: 0, width: label, height: size.height)
        let look = NamesPicture.Look(
            rows: session.visibleRows.map { r in
                let row = session.rows[r]
                return .init(id: row.id, title: row.title, isLocked: row.isLocked, isChosen: session.isChosen(row), isFolded: isFolded(row), top: session.rowTop(r))
            }, size: rect.size, scale: scale, colors: [colors.back.cgColor, colors.ink.cgColor, colors.accent.cgColor], space: context.colorSpace)
        if session.names?.look != look {
            guard let page = CGContext(data: nil, width: Int((rect.width * scale).rounded(.up)), height: Int((rect.height * scale).rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0,
                                       space: context.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                       bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return drawNames(context) }
            page.translateBy(x: 0, y: CGFloat(page.height))
            page.scaleBy(x: scale, y: -scale)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: page, flipped: true)
            drawNames(page)
            NSGraphicsContext.restoreGraphicsState()
            guard let image = page.makeImage() else { return drawNames(context) }
            session.names = NamesPicture(look: look, image: image)
        }
        guard let image = session.names?.image else { return }
        let height = CGFloat(image.height) / scale
        context.saveGState()
        context.interpolationQuality = .none
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width) / scale, height: height))
        context.restoreGState()
    }

    private func isFolded(_ row: KeyRow) -> Bool {
        if case .owner(let id) = row.id { session.collapsed.contains(id) } else { false }
    }

    private func drawNames(_ context: CGContext) {
        context.setFillColor(colors.back.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: label, height: size.height))
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: label, height: size.height))
        let height = KeyEditSession.rowHeight
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingTail
        for r in session.visibleRows {
            let row = session.rows[r], top = session.rowTop(r), chosen = session.isChosen(row)
            if chosen {
                context.setFillColor(colors.accent.withAlphaComponent(0.2).cgColor)
                context.addPath(CGPath(roundedRect: CGRect(x: 6, y: top + 1.5, width: label - 12, height: height - 3), cornerWidth: 5, cornerHeight: 5, transform: nil))
                context.fillPath()
            }
            var room = label - 14
            if row.isLocked {
                symbol("lock.fill", size: 9, color: colors.faint, centre: CGPoint(x: label - 18, y: top + height / 2))
                room -= 18
            }
            if row.isOwner {
                symbol(!isFolded(row) ? "chevron.down" : "chevron.right", size: 8.5, color: colors.faint, centre: CGPoint(x: 15, y: top + height / 2))
                text(row.title, .systemFont(ofSize: 11.5, weight: .semibold), colors.ink, CGRect(x: 26, y: top + 4, width: room - 26, height: 16), cut)
            } else {
                text(row.title, .systemFont(ofSize: 11.5, weight: chosen ? .medium : .regular), chosen ? colors.ink : colors.ink.withAlphaComponent(0.72),
                     CGRect(x: 36, y: top + 4, width: room - 36, height: 16), cut)
            }
        }
        context.restoreGState()
        context.setFillColor(colors.ink.withAlphaComponent(0.12).cgColor)
        context.fill(CGRect(x: label - 1, y: 0, width: 1, height: size.height))
    }

    /// What the drag does, at the top of the canvas.
    func pill(_ context: CGContext) {
        var parts = [(String, NSColor)]()
        if let readout = session.readout { parts.append((readout, .white)) }
        let red = NSColor(srgbRed: 1, green: 0.55, blue: 0.48, alpha: 1)
        if let problem = session.problem { parts.append((problem, red)) }
        else if session.lostCount > 0 { parts.append((session.lostCount == 1 ? "Replaces 1 key" : "Replaces \(session.lostCount.formatted()) keys", red)) }
        guard !parts.isEmpty else { return }
        let words = NSMutableAttributedString()
        for (i, part) in parts.enumerated() {
            words.append(NSAttributedString(string: (i > 0 ? "   " : "") + part.0, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium), .foregroundColor: part.1]))
        }
        let room = size.width - label - 40, measured = words.size()
        let width = min(measured.width, max(40, room)), left = label + (size.width - label - width) / 2
        let rect = CGRect(x: left, y: 9, width: ceil(width) + 1, height: ceil(measured.height))
        context.setFillColor(NSColor(white: 0.08, alpha: 0.88).cgColor)
        context.addPath(CGPath(roundedRect: rect.insetBy(dx: -10, dy: -4), cornerWidth: 7, cornerHeight: 7, transform: nil))
        context.fillPath()
        words.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    func text(_ string: String, _ font: NSFont, _ color: NSColor, _ rect: CGRect, _ style: NSParagraphStyle = .default) {
        (string as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    private func symbol(_ name: String, size: CGFloat, color: NSColor, centre: CGPoint) {
        let look = NSImage.SymbolConfiguration(pointSize: size, weight: .bold).applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
        image.draw(in: CGRect(x: centre.x - image.size.width / 2, y: centre.y - image.size.height / 2, width: image.size.width, height: image.size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: Rows

    private func lanes(_ raster: inout CanvasRaster) {
        let height = KeyEditSession.rowHeight, room = size.width - label
        let owner = raster.shade(colors.ink.withAlphaComponent(0.05)), chosen = raster.shade(colors.accent.withAlphaComponent(0.08))
        let line = raster.shade(colors.ink.withAlphaComponent(0.06)), bar = raster.shade(colors.ink.withAlphaComponent(0.10))
        for r in session.visibleRows {
            let row = session.rows[r], top = session.rowTop(r)
            if row.isOwner { raster.fill(CGRect(x: label, y: top, width: room, height: height), owner) }
            else if session.isChosen(row) { raster.fill(CGRect(x: label, y: top, width: room, height: height), chosen) }
            raster.fill(CGRect(x: label, y: top + height - 1, width: room, height: 1), line)
            // A quiet bar from the first to the last key shows when the row moves at all.
            guard !row.isOwner, let i = row.curves.first, let a = session.curves[i].keys.first, let b = session.curves[i].keys.last, b.tick > a.tick else { continue }
            let left = max(label, session.x(a.tick)), right = min(size.width, session.x(b.tick))
            if right > left { raster.fill(CGRect(x: left, y: top + height / 2 - 1.5, width: right - left, height: 3), bar) }
        }
    }

    private func keys(_ raster: inout CanvasRaster) {
        let height = KeyEditSession.rowHeight, time = session.time
        let (low, high) = session.ticks(label - 10, size.width + 10)
        let plain = raster.shade(colors.over(colors.ink, 0.78)), quiet = raster.shade(colors.over(colors.ink, 0.42))
        let accent = raster.shade(colors.accent), field = raster.shade(colors.field), warning = raster.shade(colors.warning)
        var picked = [(InterpolationMode, CGPoint, CGFloat)](), lost = [(InterpolationMode, CGPoint)]()
        for r in session.visibleRows {
            let row = session.rows[r], y = session.rowTop(r) + height / 2, radius: CGFloat = row.isOwner ? 4.5 : 6
            // Keys closer than half a point look like one.
            var drawn = Set<Int>(), drawnPicked = Set<Int>()
            for i in row.curves {
                let curve = session.curves[i], marks = session.marks[curve.id]
                for k in KeyEditSession.range(curve.keys, low, high) {
                    let key = curve.keys[k], x = CGFloat(Double(key.tick) * time.scale + time.offset), place = Int(x * 2)
                    let mode = row.isOwner ? .linear : key.interpolation
                    if marks?.contains(key.id) == true {
                        if drawnPicked.insert(place).inserted { picked.append((mode, CGPoint(x: x, y: y), radius + 0.75)) }
                    } else if drawn.insert(place).inserted {
                        raster.mark(mode, at: CGPoint(x: x, y: y), radius: radius, row.isOwner || row.isLocked ? quiet : plain)
                    }
                }
                for key in session.lost[curve.id] ?? [] where !row.isOwner && key.tick >= low && key.tick <= high {
                    lost.append((key.interpolation, CGPoint(x: CGFloat(Double(key.tick) * time.scale + time.offset), y: y)))
                }
            }
        }
        for (mode, at, radius) in picked {
            raster.mark(mode, at: at, radius: radius + 1, field)
            raster.mark(mode, at: at, radius: radius, accent)
        }
        for (mode, at) in lost { raster.mark(mode, at: at, radius: 9.5, ring: 2, warning) }
    }
}
