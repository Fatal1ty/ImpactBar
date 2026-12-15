import XCTest
@testable import ImpactBar

@MainActor
final class MissileDamageTests: XCTestCase {
    func testPercentagesUseTheObservedMaximumAndMarkTies() {
        let tied = MissileDamageSnapshot(damage: [.electromagnetic: 70, .thermal: 70, .kinetic: 70, .explosive: 70])
        XCTAssertEqual(tied.leaders, Set(MissileDamageType.allCases))
        for type in MissileDamageType.allCases {
            XCTAssertEqual(tied.fills[type], 1)
            XCTAssertEqual(tied.percentage(for: type), 100)
        }

        let mixed = MissileDamageSnapshot(damage: [.electromagnetic: 1_000, .thermal: 999, .kinetic: 642])
        XCTAssertEqual(mixed.percentage(for: .electromagnetic), 100)
        XCTAssertEqual(mixed.percentage(for: .thermal), 99)
        XCTAssertEqual(mixed.percentage(for: .kinetic), 64)
        XCTAssertNil(mixed.percentage(for: .explosive))

        let noDamage = MissileDamageSnapshot(damage: [.electromagnetic: 0, .thermal: 0])
        XCTAssertEqual(noDamage.percentage(for: .electromagnetic), 0)
        XCTAssertTrue(noDamage.leaders.isEmpty)
    }

    func testHighlightsThreeTiedLeadersAndExcludesTheLowerResult() {
        let model = makeModel()
        for (damage, ammo) in [
            ("100", "Mjolnir"), ("80", "Inferno"), ("100", "Scourge"), ("100", "Nova")
        ] {
            model.consume(logLine: hit(damage, "\(ammo) Rage Heavy Assault Missile"))
        }

        XCTAssertEqual(model.missileDamage.leaders, [.electromagnetic, .kinetic, .explosive])
        XCTAssertEqual(model.missileDamage.percentage(for: .thermal), 80)
    }

    func testHoverHitsOnlySegmentsAndUsesBottomToTopOrderVertically() {
        let horizontal = CGRect(x: 200, y: 200, width: 202, height: 32)
        let vertical = CGRect(x: 200, y: 200, width: 32, height: 202)
        for (index, type) in MissileDamageType.allCases.enumerated() {
            let position = 231 + CGFloat(index) * 45.5
            XCTAssertEqual(
                MissileOverlayLayout.damageType(at: CGPoint(x: position, y: 216), in: horizontal, orientation: .horizontal),
                type
            )
            XCTAssertEqual(
                MissileOverlayLayout.damageType(at: CGPoint(x: 216, y: position), in: vertical, orientation: .vertical),
                type
            )
        }
        XCTAssertNil(MissileOverlayLayout.damageType(at: CGPoint(x: 255, y: 216), in: horizontal, orientation: .horizontal))
        XCTAssertNil(MissileOverlayLayout.damageType(at: CGPoint(x: 231, y: 221), in: horizontal, orientation: .horizontal))
    }

    func testLatestHitsRescaleSegmentsAndCanChangeTheLeader() {
        let model = makeModel()
        let start = Date()
        model.consume(logLine: hit("640", "Mjolnir Rage Heavy Assault Missile"), at: start)
        XCTAssertEqual(model.missileDamage.fills, [.electromagnetic: 1])
        XCTAssertTrue(model.missileDamage.leaders.isEmpty)

        model.consume(logLine: hit("1,000", "Inferno Rage Heavy Assault Missile"), at: start.addingTimeInterval(10))
        XCTAssertEqual(model.missileDamage.fills, [.electromagnetic: 0.64, .thermal: 1])
        XCTAssertEqual(model.missileDamage.leaders, [.thermal])

        model.consume(logLine: hit("640", "Inferno Rage Heavy Assault Missile"), at: start.addingTimeInterval(15))
        XCTAssertEqual(model.missileDamage.fills, [.electromagnetic: 1, .thermal: 1])
        XCTAssertEqual(model.missileDamage.leaders, [.electromagnetic, .thermal])

        model.consume(logLine: hit("320", "Inferno Rage Heavy Assault Missile"), at: start.addingTimeInterval(20))
        XCTAssertEqual(model.missileDamage.fills, [.electromagnetic: 1, .thermal: 0.5])
        XCTAssertEqual(model.missileDamage.leaders, [.electromagnetic])
        XCTAssertNil(model.rollingScore)
    }

    func testSeparatesTargetsAndAmmoFamiliesAndExpiresOldHits() {
        let model = makeModel()
        let start = Date()
        model.consume(logLine: hit("800", "Mjolnir Rage Heavy Assault Missile"), at: start)
        model.consume(logLine: hit("600", "Nova Rage Heavy Assault Missile", target: "Other"), at: start.addingTimeInterval(15))
        XCTAssertEqual(model.missileDamage.fills, [.explosive: 1])

        model.consume(logLine: hit("500", "Caldari Navy Scourge Heavy Assault Missile"), at: start.addingTimeInterval(20))
        XCTAssertEqual(model.missileDamage.fills, [.kinetic: 1])

        model.consume(logLine: hit("400", "Nova Rage Heavy Assault Missile"), at: start.addingTimeInterval(25))
        XCTAssertEqual(model.missileDamage.fills, [.electromagnetic: 1, .explosive: 0.5])

        model.consume(logLine: hit("380", "Nova Rage Heavy Assault Missile"), at: start.addingTimeInterval(90))
        XCTAssertEqual(model.missileDamage.fills, [.explosive: 1])
    }

    func testIgnoresIncomingAndNonMissileHitsAndResetsWhenDisabled() {
        let model = makeModel()
        model.turretFeatureEnabled = false
        let incoming = hit("700", "Mjolnir Rage Heavy Assault Missile")
            .replacingOccurrences(of: " to ", with: " from ")
        model.consume(logLine: incoming)
        model.consume(logLine: hit("200", "Warrior II"))
        model.consume(logLine: hit("100", "Dual Light Pulse Laser II"))
        XCTAssertNil(model.missileLastEventAt)
        XCTAssertNil(model.rollingScore)

        model.consume(logLine: hit("140", "Nova Javelin Rocket"))
        XCTAssertEqual(model.missileDamage.fills, [.explosive: 1])

        model.missileFeatureEnabled = false
        model.turretFeatureEnabled = true
        XCTAssertNil(model.missileLastEventAt)
        XCTAssertTrue(model.missileDamage.fills.isEmpty)
        model.consume(logLine: hit("200", "Nova Javelin Rocket"))
        XCTAssertNil(model.rollingScore)
    }

    func testMigratesSingleOverlaySettingsAndPersistsIndependentChoices() {
        let suite = "MissileDamageTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(false, forKey: "ImpactBar.Features.Turrets.Enabled")
        XCTAssertFalse(ImpactBarModel(defaults: defaults).turretFeatureEnabled)

        defaults.set("missiles", forKey: "ImpactBar.WeaponOverlayMode")
        defaults.set("vertical", forKey: "ImpactBar.Orientation")
        let model = ImpactBarModel(defaults: defaults)
        XCTAssertFalse(model.turretFeatureEnabled)
        XCTAssertTrue(model.missileFeatureEnabled)
        XCTAssertEqual(model.missileOrientation, .vertical)

        model.turretFeatureEnabled = true
        model.missileOrientation = .horizontal

        let restored = ImpactBarModel(defaults: defaults)
        XCTAssertTrue(restored.turretFeatureEnabled)
        XCTAssertTrue(restored.missileFeatureEnabled)
        XCTAssertEqual(restored.orientation, .vertical)
        XCTAssertEqual(restored.missileOrientation, .horizontal)
    }

    func testTracksTurretsAndMissilesAtTheSameTime() {
        let model = makeModel()
        model.consume(logLine: hit("100", "Dual Light Pulse Laser II"))
        model.consume(logLine: hit("640", "Mjolnir Rage Heavy Assault Missile"))
        model.consume(logLine: hit("1,000", "Inferno Rage Heavy Assault Missile"))

        XCTAssertEqual(model.quality, .hits)
        XCTAssertEqual(model.missileDamage.leaders, [.thermal])

        model.missileFeatureEnabled = false
        model.consume(logLine: hit("200", "Scourge Rage Heavy Assault Missile"))
        model.consume(logLine: hit("200", "Dual Light Pulse Laser II").replacingOccurrences(of: " - Hits", with: " - Smashes"))

        XCTAssertTrue(model.missileDamage.fills.isEmpty)
        XCTAssertEqual(model.quality, .smashes)
    }

    func testPreviewEnablesMissilesAlongsideTurretsAndKeepsSampleDamageOutOfCombat() {
        let model = makeModel()
        model.missileFeatureEnabled = false

        model.previewMissileDamage()

        XCTAssertTrue(model.missileFeatureEnabled)
        XCTAssertTrue(model.turretFeatureEnabled)
        XCTAssertEqual(model.missileDamage.fills.count, 4)
        XCTAssertEqual(model.missileDamage.leaders, [.thermal])
        XCTAssertNotNil(model.missileLastEventAt)

        model.consume(logLine: hit("640", "Mjolnir Rage Heavy Assault Missile"))

        XCTAssertEqual(model.missileDamage.fills, [.electromagnetic: 1])
        XCTAssertTrue(model.missileDamage.leaders.isEmpty)
    }

    private func makeModel() -> ImpactBarModel {
        let suite = "MissileDamageTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let model = ImpactBarModel(defaults: defaults)
        model.missileFeatureEnabled = true
        return model
    }

    private func hit(_ amount: String, _ ammo: String, target: String = "Gila [Example]") -> String {
        "[ 2026.12.13 12:00:00 ] (combat) <color=0xff00ffff><b>\(amount)</b><color=0x77ffffff> to <b>\(target)</b> - \(ammo) - Hits"
    }
}
