import AppKit
import RunnerCore

/// The menu bar item and its menu, an ordinary NSMenu: section headers, rows with their value at the
/// right edge (a right tab stop in the title), key equivalents, a submenu for recent jobs.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var entries: [MenuEntry] = []
    private var bar: BarIcon = .idle
    private var frame = 0
    private var animation: Timer?
    private(set) var isOpen = false
    var onAction: ((MenuAction) -> Void)?
    var onOpen: (() -> Void)?

    override init() {
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        item.button?.imagePosition = .imageLeading
        item.button?.setAccessibilityLabel("ci-runner")
        show(bar: .idle)
    }

    func update(bar: BarIcon, entries: [MenuEntry]) {
        if bar != self.bar { self.bar = bar; show(bar: bar) }
        if entries != self.entries {
            self.entries = entries
            if isOpen, structure(entries) == structure(menu) { retitle(menu, entries) } else { rebuild() }
        }
        animate(needed: needsAnimation)
    }

    // MARK: Menu bar

    private func show(bar: BarIcon) {
        guard let button = item.button else { return }
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        switch bar {
        case .idle: button.image = Icons.idle(); button.title = ""; button.appearsDisabled = false
        case .off: button.image = Icons.idle(); button.title = ""; button.appearsDisabled = true
        case .attention: button.image = Icons.attention(); button.title = ""; button.appearsDisabled = false
        case .error: button.image = Icons.attention(.systemRed); button.title = ""; button.appearsDisabled = false
        case .running(let time): button.image = Icons.spinner(frame: frame); button.title = time.map { " \($0)" } ?? ""; button.appearsDisabled = false
        case .progress(let f, let text): button.image = Icons.ring(f); button.title = " \(text)"; button.appearsDisabled = false
        }
        button.font = font
    }

    private var needsAnimation: Bool {
        if case .running = bar { return true }
        return isOpen && entries.contains { if case .item(_, _, .spinner, _, _, _, _) = $0 { return true }; return false }
    }

    private func animate(needed: Bool) {
        if needed, animation == nil {
            let t = Timer(timeInterval: 1.0 / 12, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.step() }
            }
            RunLoop.main.add(t, forMode: .common)
            animation = t
        } else if !needed {
            animation?.invalidate()
            animation = nil
        }
    }

    private func step() {
        frame = (frame + 1) % Icons.spinnerFrames
        if case .running = bar { item.button?.image = Icons.spinner(frame: frame) }
        if isOpen { retitle(menu, entries, onlySpinners: true) }
    }

    // MARK: Menu

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        isOpen = true
        onOpen?()
        animate(needed: needsAnimation)
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        isOpen = false
        animate(needed: needsAnimation)
    }

    private func rebuild() {
        menu.removeAllItems()
        fill(menu, entries)
    }

    private func fill(_ m: NSMenu, _ entries: [MenuEntry]) {
        let tab = Self.tabStop(for: entries)
        for e in entries {
            switch e {
            case .separator: m.addItem(.separator())
            case .header(let title): m.addItem(.sectionHeader(title: title))
            case let .item(_, title, value, action, key, submenu, _):
                let it = NSMenuItem(title: title, action: nil, keyEquivalent: key ?? "")
                it.attributedTitle = Self.attributed(title, value, tab: tab, frame: frame)
                if let action {
                    it.target = self
                    it.action = #selector(pick(_:))
                    it.representedObject = ActionBox(action)
                }
                if let submenu {
                    let sub = NSMenu()
                    sub.autoenablesItems = false
                    fill(sub, submenu)
                    it.submenu = sub
                }
                it.isEnabled = true
                m.addItem(it)
            }
        }
    }

    /// Changes the titles of the open menu's rows in place, so it doesn't flicker.
    private func retitle(_ m: NSMenu, _ entries: [MenuEntry], onlySpinners: Bool = false) {
        let tab = Self.tabStop(for: entries)
        for (it, e) in zip(m.items, entries) {
            guard case let .item(_, title, value, action, _, submenu, _) = e else { continue }
            if onlySpinners { guard case .spinner = value else { continue } }
            it.attributedTitle = Self.attributed(title, value, tab: tab, frame: frame)
            if let action { it.representedObject = ActionBox(action) }
            if let submenu, let sub = it.submenu, !onlySpinners {
                if structure(submenu) == structure(sub) { retitle(sub, submenu) } else { sub.removeAllItems(); fill(sub, submenu) }
            }
        }
    }

    private func structure(_ entries: [MenuEntry]) -> [String] {
        entries.map {
            switch $0 {
            case .separator: return "-"
            case .header(let t): return "#\(t)"
            case let .item(id, _, _, action, _, submenu, _): return "\(id)|\(action != nil)|\(submenu != nil)"
            }
        }
    }

    private func structure(_ m: NSMenu) -> [String] {
        // Rebuilt menus always come from entries, so comparing with the entries they came from is enough.
        structure(entries).count == m.items.count ? structure(entries) : []
    }

    @objc private func pick(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? ActionBox else { return }
        onAction?(box.action)
    }

    // MARK: Row text

    private static var font: NSFont { NSFont.menuFont(ofSize: 0) }

    /// Where values line up: past the longest title and the widest value. With no key equivalents or
    /// submenus in the menu, this is the menu's right edge, so every value ends where the others do.
    private static func tabStop(for entries: [MenuEntry]) -> CGFloat {
        var titleWidth: CGFloat = 0, valueWidth: CGFloat = 0
        for case let .item(_, title, value, _, _, _, _) in entries {
            titleWidth = max(titleWidth, (title as NSString).size(withAttributes: [.font: font]).width)
            if let value { valueWidth = max(valueWidth, attributedValue(value, frame: 0).size().width) }
        }
        return max(220, ceil(titleWidth + 32 + valueWidth))
    }

    private static func attributed(_ title: String, _ value: RowValue?, tab: CGFloat, frame: Int) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: tab)]
        let s = NSMutableAttributedString(string: title, attributes: [.font: font, .paragraphStyle: style])
        if let value {
            s.append(NSAttributedString(string: "\t", attributes: [.font: font, .paragraphStyle: style]))
            let v = NSMutableAttributedString(attributedString: attributedValue(value, frame: frame))
            v.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: v.length))
            s.append(v)
        }
        return s
    }

    private static func attributedValue(_ value: RowValue, frame: Int) -> NSAttributedString {
        let gray: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular),
                                                   .foregroundColor: NSColor.secondaryLabelColor]
        func picture(_ image: NSImage, dy: CGFloat = -2) -> NSAttributedString {
            let a = NSTextAttachment()
            a.image = image
            a.bounds = NSRect(x: 0, y: dy, width: image.size.width, height: image.size.height)
            return NSAttributedString(attachment: a)
        }
        let s = NSMutableAttributedString()
        func text(_ t: String) { if !t.isEmpty { s.append(NSAttributedString(string: t, attributes: gray)) } }
        switch value {
        case .text(let t): text(t)
        case .check: s.append(picture(Icons.check(), dy: -1))
        case .spinner(let t):
            s.append(picture(Icons.spinner(frame: frame, size: 13, color: .secondaryLabelColor)))
            if !t.isEmpty { text(" \(t)") }
        case let .ring(f, t):
            s.append(picture(Icons.ring(f, size: 13, color: .controlAccentColor)))
            text(" \(t)")
        case let .meter(f, t, warn):
            text("\(t)  ")
            s.append(picture(Icons.meter(f, warn: warn), dy: 0))
        case .error(let t):
            s.append(picture(Icons.dot(.systemRed), dy: 1))
            if !t.isEmpty { text(" \(t)") }
        case .pending(let t):
            s.append(picture(Icons.dot(.systemOrange), dy: 1))
            if !t.isEmpty { text(" \(t)") }
        }
        return s
    }
}

private final class ActionBox: NSObject {
    let action: MenuAction
    init(_ action: MenuAction) { self.action = action }
}

#if DEBUG
extension StatusMenu {
    /// Debug builds only: the menu's rows drawn with the code the menu draws them with (dots, spinner, the
    /// right-aligned values), on the menu's material colour, for SettingsWindow.snapshot. The system's menu
    /// frame is left out: an open NSMenu can't be drawn off screen.
    static func snapshot(_ entries: [MenuEntry]) -> NSImage {
        let tab = tabStop(for: entries)
        let width = tab + 28, rowHeight: CGFloat = 22, sepHeight: CGFloat = 11
        let height = entries.reduce(CGFloat(10)) { h, e in
            if case .separator = e { return h + sepHeight }
            return h + rowHeight
        }
        let image = NSImage(size: NSSize(width: width, height: height), flipped: true) { rect in
            NSColor.windowBackgroundColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
            var y: CGFloat = 5
            for e in entries {
                switch e {
                case .separator:
                    NSColor.separatorColor.setFill()
                    NSRect(x: 14, y: y + 5, width: width - 28, height: 1).fill()
                    y += sepHeight
                case .header(let t):
                    NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                                                               .foregroundColor: NSColor.secondaryLabelColor])
                        .draw(at: NSPoint(x: 14, y: y + 5))
                    y += rowHeight
                case let .item(_, title, value, _, _, _, _):
                    attributed(title, value, tab: tab, frame: 3).draw(in: NSRect(x: 14, y: y + 3, width: width - 14, height: rowHeight))
                    y += rowHeight
                }
            }
            return true
        }
        return image
    }
}
#endif
