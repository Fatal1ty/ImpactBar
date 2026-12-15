import SwiftUI

extension MissileDamageType {
    var legendTitle: String {
        switch self {
        case .electromagnetic: "EM"
        case .thermal: "Thermal"
        case .kinetic: "Kinetic"
        case .explosive: "Explosive"
        }
    }

    var paletteColor: HitQualityPaletteColor {
        // EVE resistance bar fills, sampled after converting the screenshot to sRGB.
        let rgb: (Double, Double, Double)
        switch self {
        case .electromagnetic: rgb = (0x17, 0x5E, 0x8C)
        case .thermal: rgb = (0x8C, 0x18, 0x18)
        case .kinetic: rgb = (0x72, 0x72, 0x72)
        case .explosive: rgb = (0x8C, 0x5E, 0x19)
        }
        return HitQualityPaletteColor(red: rgb.0 / 255, green: rgb.1 / 255, blue: rgb.2 / 255)
    }
}

enum MissileOverlayLayout {
    static let barLength: CGFloat = 180
    static let thickness: CGFloat = 8
    static let gap: CGFloat = 2
    static let segmentLength = (barLength - 3 * gap) / 4
    static let idleDelay: TimeInterval = 25

    static func damageType(at point: CGPoint, in frame: CGRect, orientation: OverlayOrientation) -> MissileDamageType? {
        let isVertical = orientation == .vertical
        let across = isVertical ? point.x - frame.midX : point.y - frame.midY
        let along = (isVertical ? point.y - frame.midY : point.x - frame.midX) + barLength / 2
        guard abs(across) < thickness / 2, along >= 0, along < barLength else { return nil }
        let pitch = segmentLength + gap
        let index = Int(along / pitch)
        guard along - CGFloat(index) * pitch < segmentLength else { return nil }
        return MissileDamageType.allCases[index]
    }
}

struct MissileOverlayView: View {
    @ObservedObject var model: ImpactBarModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var idle = false

    private var isVertical: Bool { model.missileOrientation == .vertical }
    private var isIdle: Bool { model.missileLastEventAt == nil || idle }
    private let segmentLength = MissileOverlayLayout.segmentLength
    private let barThickness = MissileOverlayLayout.thickness

    var body: some View {
        let gap = MissileOverlayLayout.gap
        let layout = isVertical ? AnyLayout(VStackLayout(spacing: gap)) : AnyLayout(HStackLayout(spacing: gap))
        let types = MissileDamageType.allCases
        let segmentOrder = isVertical ? Array(types.reversed()) : types

        layout {
            ForEach(segmentOrder, id: \.self) { type in
                segment(type)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: model.missileDamage)
        .opacity(model.isEditing || !isIdle ? 1 : (model.hidesWhenIdle ? 0 : 0.38))
        .overlay {
            if model.isEditing {
                Rectangle()
                    .stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .frame(width: isVertical ? 18 : 190, height: isVertical ? 190 : 18)
            }
        }
        .frame(width: isVertical ? 32 : 202, height: isVertical ? 202 : 32)
        .task(id: model.missileLastEventAt) {
            guard let lastEvent = model.missileLastEventAt else {
                idle = true
                return
            }
            // Keep the comparison visible through a reload and the next missile's flight.
            let delay = MissileOverlayLayout.idleDelay - Date().timeIntervalSince(lastEvent)
            idle = delay <= 0
            guard delay > 0 else { return }
            do {
                try await Task.sleep(for: .seconds(delay))
                try Task.checkCancellation()
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                    idle = true
                }
            } catch {
                // A new hit or a mode change cancels the previous idle deadline.
            }
        }
    }

    private func segment(_ type: MissileDamageType) -> some View {
        let fraction = model.missileDamage.fills[type, default: 0]
        let leader = model.missileDamage.leaders.contains(type)
        let color = type.paletteColor.swiftUIColor
        let border = leader
            ? Color(red: 0.91, green: 0.93, blue: 0.95)
            : Color(red: 0.31, green: 0.42, blue: 0.45)
                .opacity(colorSchemeContrast == .increased ? 1 : 0.72)
        let interiorLength = segmentLength - 2
        let interiorThickness = barThickness - 2

        return ZStack {
            Rectangle()
                .fill(Color(red: 0.018, green: 0.035, blue: 0.043)
                    .opacity(reduceTransparency ? 1 : 0.92))

            Rectangle()
                .fill(color)
                .frame(
                    width: isVertical ? interiorThickness : interiorLength * fraction,
                    height: isVertical ? interiorLength * fraction : interiorThickness
                )
                .frame(
                    width: isVertical ? interiorThickness : interiorLength,
                    height: isVertical ? interiorLength : interiorThickness,
                    alignment: isVertical ? .bottom : .leading
                )

            Rectangle().strokeBorder(border, lineWidth: 1)
        }
        .frame(
            width: isVertical ? barThickness : segmentLength,
            height: isVertical ? segmentLength : barThickness
        )
        .compositingGroup()
        .shadow(color: model.showsShadow ? .black.opacity(0.85) : .clear, radius: 2, y: 1)
    }
}
