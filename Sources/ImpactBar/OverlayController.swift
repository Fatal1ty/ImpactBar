import AppKit
import CoreGraphics
import SwiftUI

private final class ImpactOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class MovableHostingView<Content: View>: NSHostingView<Content> {
    private var dragStartMouseLocation: NSPoint?
    private var dragStartWindowOrigin: NSPoint?

    override var mouseDownCanMoveWindow: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        dragStartMouseLocation = NSEvent.mouseLocation
        dragStartWindowOrigin = window?.frame.origin
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window,
              let dragStartMouseLocation,
              let dragStartWindowOrigin else {
            return
        }

        let currentLocation = NSEvent.mouseLocation
        let newOrigin = NSPoint(
            x: dragStartWindowOrigin.x + currentLocation.x - dragStartMouseLocation.x,
            y: dragStartWindowOrigin.y + currentLocation.y - dragStartMouseLocation.y
        )
        window.setFrameOrigin(newOrigin)
    }

    override func mouseUp(with event: NSEvent) {
        dragStartMouseLocation = nil
        dragStartWindowOrigin = nil
    }
}

@MainActor
final class OverlayController {
    private static let fullscreenOverlayLevel = NSWindow.Level(
        rawValue: Int(CGShieldingWindowLevel()) + 1
    )

    let model: ImpactBarModel
    let turretPanel: NSPanel
    let missilePanel: NSPanel
    let neutralizerPanel: NSPanel
    private lazy var missileTooltip = MissileHoverTooltip(model: model, missilePanel: missilePanel)

    private(set) var isVisible = true

    private var panels: [(window: NSPanel, enabled: Bool)] {
        [
            (turretPanel, model.turretFeatureEnabled),
            (missilePanel, model.missileFeatureEnabled),
            (neutralizerPanel, model.neutralizerFeatureEnabled)
        ]
    }

    init(model: ImpactBarModel) {
        self.model = model
        turretPanel = Self.makePanel(
            ImpactBarView(model: model),
            size: Self.panelSize(for: model.orientation),
            frameName: "ImpactBar.OverlayFrame"
        )
        missilePanel = Self.makePanel(
            MissileOverlayView(model: model),
            size: Self.panelSize(for: model.missileOrientation),
            frameName: "ImpactBar.MissileOverlayFrame"
        )
        neutralizerPanel = Self.makePanel(
            NeutralizerOverlayView(model: model),
            size: Self.neutralizerPanelSize,
            frameName: "ImpactBar.NeutralizerOverlayFrame"
        )
    }

    func show() {
        restorePosition(turretPanel, size: Self.panelSize(for: model.orientation))
        restorePosition(missilePanel, size: Self.panelSize(for: model.missileOrientation))
        restorePosition(neutralizerPanel, size: Self.neutralizerPanelSize)
        isVisible = true
        bringToFront()
    }

    func updateOrientationLayout(for kind: WeaponOverlayKind) {
        let panel = weaponPanel(for: kind)
        resize(panel, to: Self.panelSize(for: model[keyPath: kind.orientation]))
        panel.saveFrame(usingName: panel.frameAutosaveName)
        bringToFront()
    }

    func bringToFront() {
        guard isVisible else { return }
        for (window, _) in panels {
            window.level = Self.fullscreenOverlayLevel
        }
        updateFeatureVisibility()
    }

    func updateFeatureVisibility() {
        guard isVisible else { return }
        for (window, enabled) in panels {
            if enabled {
                window.orderFrontRegardless()
            } else {
                window.orderOut(nil)
            }
        }
        missileTooltip.setTracking(model.missileFeatureEnabled && !model.isEditing)
    }

    func toggleVisibility() {
        if isVisible {
            for (window, _) in panels {
                window.orderOut(nil)
            }
            isVisible = false
            missileTooltip.setTracking(false)
        } else {
            show()
        }
    }

    func toggleEditing() {
        model.isEditing.toggle()
        for (window, _) in panels {
            window.ignoresMouseEvents = !model.isEditing
            if !model.isEditing {
                window.resignKey()
                window.saveFrame(usingName: window.frameAutosaveName)
            }
        }

        bringToFront()
        if model.isEditing && isVisible {
            panels.first(where: { $0.enabled })?.window.makeKeyAndOrderFront(nil)
        }
    }

    func resetWeaponPosition(for kind: WeaponOverlayKind) {
        resetPosition(weaponPanel(for: kind))
        bringToFront()
    }

    func resetNeutralizerPosition() {
        resetPosition(neutralizerPanel)
        bringToFront()
    }

    func resetAllPositions() {
        for (window, _) in panels {
            resetPosition(window)
        }
        bringToFront()
    }

    private func weaponPanel(for kind: WeaponOverlayKind) -> NSPanel {
        switch kind {
        case .turrets: turretPanel
        case .missiles: missilePanel
        }
    }

    private func restorePosition(_ panel: NSPanel, size: NSSize) {
        if panel.setFrameUsingName(panel.frameAutosaveName) {
            resize(panel, to: size)
        } else {
            positionAtDefault(panel)
        }
    }

    private func resetPosition(_ panel: NSPanel) {
        NSWindow.removeFrame(usingName: panel.frameAutosaveName)
        positionAtDefault(panel)
        panel.saveFrame(usingName: panel.frameAutosaveName)
    }

    private func positionAtDefault(_ panel: NSPanel) {
        guard let visible = NSScreen.main?.visibleFrame else { return }
        let x = panel === missilePanel ? visible.midX + 220 : visible.midX
        let y = panel === neutralizerPanel
            ? visible.minY + 210
            : visible.minY + 150 + turretPanel.frame.height / 2
        let origin = NSPoint(
            x: min(x - panel.frame.width / 2, visible.maxX - panel.frame.width),
            y: max(y - panel.frame.height / 2, visible.minY)
        )
        panel.setFrameOrigin(origin)
    }

    private func resize(_ panel: NSPanel, to size: NSSize) {
        let frame = NSRect(
            x: panel.frame.midX - size.width / 2,
            y: panel.frame.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        panel.setFrame(frame, display: true)
    }

    private static func makePanel<Content: View>(
        _ content: Content,
        size: NSSize,
        frameName: String
    ) -> NSPanel {
        let panel = ImpactOverlayPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        configure(panel: panel)
        panel.contentView = MovableHostingView(rootView: content)
        panel.setFrameAutosaveName(frameName)
        return panel
    }

    private static func configure(panel: NSPanel) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = fullscreenOverlayLevel
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        panel.ignoresMouseEvents = true
        panel.isMovableByWindowBackground = true
    }

    private static func panelSize(for orientation: OverlayOrientation) -> NSSize {
        switch orientation {
        case .horizontal: NSSize(width: 202, height: 32)
        case .vertical: NSSize(width: 32, height: 202)
        }
    }

    private static let neutralizerPanelSize = NSSize(width: 202, height: 56)
}
