import Foundation

enum MissileDamageType: String, CaseIterable {
    case electromagnetic = "mjolnir"
    case thermal = "inferno"
    case kinetic = "scourge"
    case explosive = "nova"
}

struct MissileHitEvent {
    let target: String
    let family: String
    let type: MissileDamageType
    let damage: Double
}

struct MissileDamageSnapshot: Equatable {
    let fills: [MissileDamageType: Double]
    let leaders: Set<MissileDamageType>

    init(damage: [MissileDamageType: Double]) {
        guard let maximum = damage.values.max(), maximum > 0 else {
            fills = damage.mapValues { _ in 0 }
            leaders = []
            return
        }

        fills = damage.mapValues { $0 / maximum }
        leaders = damage.count > 1
            ? Set(damage.keys.filter { damage[$0] == maximum })
            : []
    }

    func percentage(for type: MissileDamageType) -> Int? {
        guard let fill = fills[type] else { return nil }
        return fill == 1 ? 100 : min(99, Int((fill * 100).rounded()))
    }
}

struct MissileDamageTracker {
    private struct Engagement: Hashable {
        let target: String
        let family: String
    }

    private struct Hit {
        let damage: Double
        let date: Date
    }

    private static let sampleLifetime: TimeInterval = 90
    private var hits: [Engagement: [MissileDamageType: Hit]] = [:]

    mutating func record(_ event: MissileHitEvent, at date: Date) -> MissileDamageSnapshot {
        hits = hits.mapValues { samples in
            samples.filter { date.timeIntervalSince($0.value.date) < Self.sampleLifetime }
        }.filter { !$0.value.isEmpty }

        let engagement = Engagement(target: event.target, family: event.family)
        hits[engagement, default: [:]][event.type] = Hit(damage: event.damage, date: date)
        return MissileDamageSnapshot(damage: hits[engagement, default: [:]].mapValues(\.damage))
    }
}
