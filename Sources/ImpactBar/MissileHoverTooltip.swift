import AppKit

@MainActor
final class MissileHoverTooltip {
    private static let hoverDelay: TimeInterval = 0.55
    private static let size = NSSize(width: 48, height: 23)

    private let model: ImpactBarModel
    private let missilePanel: NSPanel
    private var timer: Timer?
    private var hover: (type: MissileDamageType, startedAt: TimeInterval)?
    private var tooltip: (panel: NSPanel, label: NSTextField)?

    init(model: ImpactBarModel, missilePanel: NSPanel) {
        self.model = model
        self.missilePanel = missilePanel
    }

    deinit {
        timer?.invalidate()
    }

    func setTracking(_ enabled: Bool) {
        if enabled {
            guard timer == nil else { return }
            // The overlay stays click-through, so AppKit's native tracking areas cannot see the cursor.
            let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.update(
                        cursor: NSEvent.mouseLocation,
                        now: ProcessInfo.processInfo.systemUptime,
                        date: Date()
                    )
                }
            }
            timer.tolerance = 0.02
            self.timer = timer
        } else {
            timer?.invalidate()
            timer = nil
            clearHover()
        }
    }

    func update(cursor: NSPoint, now: TimeInterval, date: Date) {
        guard missilePanel.isVisible, !model.isEditing, NSEvent.pressedMouseButtons == 0,
              let lastHit = model.missileLastEventAt,
              !model.hidesWhenIdle || date.timeIntervalSince(lastHit) < MissileOverlayLayout.idleDelay,
              let type = MissileOverlayLayout.damageType(
                  at: cursor, in: missilePanel.frame, orientation: model.missileOrientation
              ),
              let percentage = model.missileDamage.percentage(for: type) else {
            clearHover()
            return
        }

        guard let hover, hover.type == type else {
            clearHover()
            hover = (type, now)
            return
        }
        guard now - hover.startedAt >= Self.hoverDelay else { return }

        let tooltip = getTooltip()
        let text = "\(percentage)%"
        if tooltip.label.stringValue != text {
            tooltip.label.stringValue = text
        }
        guard !tooltip.panel.isVisible else { return }

        tooltip.panel.level = NSWindow.Level(rawValue: missilePanel.level.rawValue + 1)
        tooltip.panel.setFrameOrigin(tooltipOrigin(near: cursor))
        tooltip.panel.orderFrontRegardless()
    }

    private func clearHover() {
        hover = nil
        if let panel = tooltip?.panel, panel.isVisible {
            panel.orderOut(nil)
        }
    }

    private func tooltipOrigin(near cursor: NSPoint) -> NSPoint {
        let size = Self.size
        let frame = missilePanel.frame
        let isVertical = model.missileOrientation == .vertical
        let offset = MissileOverlayLayout.thickness / 2 + 6
        let origin = isVertical
            ? NSPoint(x: frame.midX + offset, y: cursor.y - size.height / 2)
            : NSPoint(x: cursor.x - size.width / 2, y: frame.midY + offset)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) else {
            return origin
        }
        let bounds = screen.visibleFrame
        let x = isVertical && origin.x + size.width > bounds.maxX
            ? frame.midX - offset - size.width : origin.x
        let y = !isVertical && origin.y + size.height > bounds.maxY
            ? frame.midY - offset - size.height : origin.y
        return NSPoint(
            x: min(max(x, bounds.minX), bounds.maxX - size.width),
            y: min(max(y, bounds.minY), bounds.maxY - size.height)
        )
    }

    private func getTooltip() -> (panel: NSPanel, label: NSTextField) {
        if let tooltip { return tooltip }

        let frame = NSRect(origin: .zero, size: Self.size)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier("ImpactBar.MissileDamageTooltip")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = missilePanel.collectionBehavior

        let content = NSView(frame: frame)
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.11, blue: 0.14, alpha: 1).cgColor
        content.layer?.cornerRadius = 4
        content.layer?.borderColor = NSColor.white.withAlphaComponent(0.23).cgColor
        content.layer?.borderWidth = 1

        let label = NSTextField(labelWithString: "")
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        panel.contentView = content
        let tooltip = (panel, label)
        self.tooltip = tooltip
        return tooltip
    }
}
