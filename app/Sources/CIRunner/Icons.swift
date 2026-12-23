import AppKit
import RunnerCore

/// The small pictures in the menu bar and the menu: the cat as a template image that takes the menu bar's
/// colour, the 12-spoke spinner, a progress ring, an 8-step level meter.
enum Icons {
    static let spinnerFrames = 12

    /// The menu bar's cat: the runner is waiting for a job.
    static func idle() -> NSImage {
        let image = NSImage(size: barSize, flipped: false) { rect in
            NSColor.black.setFill()
            CatShape.path(in: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "ci-runner"
        return image
    }

    /// The cat with a mark: orange when something waits on the person, red when something failed. Not a
    /// template, so the cat is drawn in the menu bar's label colour at draw time.
    static func attention(_ mark: NSColor = .systemOrange) -> NSImage {
        let size = NSSize(width: barSize.width + 4, height: barSize.height)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.setFill()
            CatShape.path(in: NSRect(x: 0.5, y: 0.5, width: barSize.width - 1, height: barSize.height - 1)).fill()
            mark.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.maxX - 6, y: rect.maxY - 6, width: 6, height: 6)).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = L.needsAttention
        return image
    }

    private static let barSize = NSSize(width: 18, height: 18)

    /// One frame of the macOS spinner: 12 spokes, the leading one darkest.
    static func spinner(frame: Int, size: CGFloat = 16, color: NSColor? = nil) -> NSImage {
        let draw: (NSRect) -> Void = { rect in
            let c = NSPoint(x: rect.midX, y: rect.midY)
            let outer = size * 0.46, inner = size * 0.24
            for i in 0..<spinnerFrames {
                let step = (frame - i + spinnerFrames) % spinnerFrames   // brightest at frame, fading behind it
                let alpha = 1 - CGFloat(step) / CGFloat(spinnerFrames) * 0.8
                let angle = CGFloat.pi / 2 - CGFloat(i) * 2 * .pi / CGFloat(spinnerFrames)
                let p = NSBezierPath()
                p.move(to: NSPoint(x: c.x + inner * cos(angle), y: c.y + inner * sin(angle)))
                p.line(to: NSPoint(x: c.x + outer * cos(angle), y: c.y + outer * sin(angle)))
                p.lineWidth = size * 0.1
                p.lineCapStyle = .round
                (color ?? NSColor.black).withAlphaComponent(alpha).setStroke()
                p.stroke()
            }
        }
        if color != nil {
            return NSImage(size: NSSize(width: size, height: size), flipped: false) { draw($0); return true }
        }
        return template(size, draw)
    }

    /// A progress ring: the track faint, the done part solid.
    static func ring(_ fraction: Double, size: CGFloat = 16, color: NSColor? = nil) -> NSImage {
        let draw: (NSRect) -> Void = { rect in
            let c = NSPoint(x: rect.midX, y: rect.midY)
            let r = size / 2 - size * 0.12
            let base = color ?? NSColor.black
            let track = NSBezierPath()
            track.appendArc(withCenter: c, radius: r, startAngle: 0, endAngle: 360)
            track.lineWidth = size * 0.16
            base.withAlphaComponent(0.3).setStroke()
            track.stroke()
            let arc = NSBezierPath()
            arc.appendArc(withCenter: c, radius: r, startAngle: 90, endAngle: 90 - 360 * CGFloat(min(max(fraction, 0), 1)), clockwise: true)
            arc.lineWidth = size * 0.16
            arc.lineCapStyle = .round
            (color ?? NSColor.black).setStroke()
            arc.stroke()
        }
        if color != nil {
            return NSImage(size: NSSize(width: size, height: size), flipped: false) { draw($0); return true }
        }
        return template(size, draw)
    }

    /// The level meter after a usage row: 8 steps, green, the last ones yellow when it runs high.
    static func meter(_ fraction: Double, warn: Bool) -> NSImage {
        let steps = 8, w: CGFloat = 5, gap: CGFloat = 2, h: CGFloat = 9
        let size = NSSize(width: CGFloat(steps) * (w + gap) - gap, height: h)
        return NSImage(size: size, flipped: false) { _ in
            let on = Int((min(max(fraction, 0), 1) * Double(steps)).rounded(.up))
            for i in 0..<steps {
                let color: NSColor
                if i < on { color = warn && i >= steps - 3 ? .systemYellow : .systemGreen }
                else { color = NSColor.tertiaryLabelColor }
                color.setFill()
                NSBezierPath(roundedRect: NSRect(x: CGFloat(i) * (w + gap), y: 0, width: w, height: h), xRadius: 1.5, yRadius: 1.5).fill()
            }
            return true
        }
    }

    static func check() -> NSImage {
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [.systemGreen]))
        return NSImage(systemSymbolName: "checkmark", accessibilityDescription: L.done)?.withSymbolConfiguration(cfg) ?? NSImage()
    }

    /// A row's status dot: red for a failure, orange for waiting.
    static func dot(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 7, height: 7), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
    }

    private static func template(_ size: CGFloat, _ draw: @escaping (NSRect) -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in draw(rect); return true }
        image.isTemplate = true
        return image
    }
}
