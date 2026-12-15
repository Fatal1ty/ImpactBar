import Foundation

struct TurretHitEvent: Equatable {
    let quality: HitQuality
    let weapon: String
    let target: String
}

struct NeutralizerEvent: Equatable {
    let amountGJ: Int
    let targetKey: String
    let module: String
}

struct CombatLogParser {
    private static let qualityPattern = "Grazes|Glances Off|Hits|Penetrates|Smashes|Wrecks"

    private static let hitRegex = try! NSRegularExpression(
        pattern: #"^([-+]?\d[\d ,.]*?)\s+to\s+(.+)\s+-\s+(.+)\s+-\s+("# + qualityPattern + #")$"#,
        options: [.caseInsensitive]
    )

    private static let missileRegex = try! NSRegularExpression(
        pattern: #"^(?:(\S+(?: \S+)*) )?(Mjolnir|Inferno|Scourge|Nova) ((?:(?:Rage|Fury|Javelin|Precision|Auto-Targeting) )?(?:(?:Light|Heavy|Heavy Assault|Cruise|XL Cruise) Missile|Rocket|Torpedo|XL Torpedo)(?: I)?)$"#,
        options: [.caseInsensitive]
    )

    private static let missRegex = try! NSRegularExpression(
        pattern: #"^Your(?: group of)?\s+.+\s+misses\s+(.+)\s+completely\s+-\s+(.+)$"#,
        options: [.caseInsensitive]
    )

    private static let neutralizerRegex = try! NSRegularExpression(
        pattern: #"^([\d ,.]+)\s+GJ\s+energy neutralized\s+(.+)\s+-\s+(.+Energy Neutralizer.*)$"#,
        options: [.caseInsensitive]
    )

    private static let characterRegex = try! NSRegularExpression(
        pattern: #"\[([^\]]+)\]"#
    )

    func parse(_ rawLine: String) -> TurretHitEvent? {
        guard rawLine.contains("(combat)") else { return nil }

        let plain = stripMarkup(from: rawLine)
        guard let message = plain.components(separatedBy: "(combat)").last?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !message.isEmpty else {
            return nil
        }

        if let groups = captures(in: message, using: Self.hitRegex),
           groups.count == 4,
           let quality = HitQuality(logLabel: groups[3]) {
            return TurretHitEvent(
                quality: quality,
                weapon: groups[2].trimmingCharacters(in: .whitespaces),
                target: groups[1].trimmingCharacters(in: .whitespaces)
            )
        }

        if let groups = captures(in: message, using: Self.missRegex),
           groups.count == 2 {
            return TurretHitEvent(
                quality: .miss,
                weapon: groups[1].trimmingCharacters(in: .whitespaces),
                target: groups[0].trimmingCharacters(in: .whitespaces)
            )
        }

        return nil
    }

    func parseMissile(_ rawLine: String) -> MissileHitEvent? {
        guard let combat = rawLine.range(of: "(combat)") else { return nil }
        let message = stripMarkup(from: String(rawLine[combat.upperBound...]))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let hit = captures(in: message, using: Self.hitRegex),
              hit[3].caseInsensitiveCompare("Hits") == .orderedSame,
              let damage = Double(hit[0].filter { $0 != "," && !$0.isWhitespace }),
              damage.isFinite, damage >= 0,
              let ammo = captures(
                  in: hit[2].trimmingCharacters(in: .whitespaces),
                  using: Self.missileRegex
              ),
              let type = MissileDamageType(rawValue: ammo[1].lowercased()) else {
            return nil
        }

        return MissileHitEvent(
            target: hit[1].trimmingCharacters(in: .whitespaces),
            family: "\(ammo[0]) \(ammo[2])".trimmingCharacters(in: .whitespaces).lowercased(),
            type: type,
            damage: damage
        )
    }

    func parseNeutralizer(_ rawLine: String) -> NeutralizerEvent? {
        guard let combat = rawLine.range(of: "(combat)") else { return nil }

        let markedUpMessage = rawLine[combat.upperBound...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // EVE uses the amount's color to distinguish outgoing and incoming neutralization.
        guard markedUpMessage.range(of: "<color=0xff7fffff>", options: [.anchored, .caseInsensitive]) != nil else {
            return nil
        }

        let message = stripMarkup(from: markedUpMessage)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let groups = captures(in: message, using: Self.neutralizerRegex),
              groups.count == 3 else {
            return nil
        }

        let normalizedAmount = groups[0].filter(\.isNumber)
        guard let amountGJ = Int(normalizedAmount) else { return nil }

        let rawTarget = groups[1].trimmingCharacters(in: .whitespaces)
        let targetKey = captures(in: rawTarget, using: Self.characterRegex)?.first
            ?? rawTarget.replacingOccurrences(
                of: #"\s+-\s*$"#,
                with: "",
                options: .regularExpression
            )

        return NeutralizerEvent(
            amountGJ: amountGJ,
            targetKey: targetKey,
            module: groups[2].trimmingCharacters(in: .whitespaces)
        )
    }

    func indicatesUndocking(_ rawLine: String) -> Bool {
        let plain = stripMarkup(from: rawLine)
        guard let range = plain.range(of: "(None)") else { return false }
        let message = plain[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return message.hasPrefix("Undocking from ")
    }

    func indicatesTargetGone(_ rawLine: String) -> Bool {
        guard rawLine.contains("(notify)") else { return false }

        let message = stripMarkup(from: rawLine).lowercased()

        // Drone notifications are deliberately ignored in this version.
        guard !message.contains("drone") else { return false }

        return message.contains("the target is no longer present")
            || message.contains("the item it was targeted at is no longer present")
    }

    private func stripMarkup(from line: String) -> String {
        line.replacingOccurrences(
            of: #"<[^>]+>"#,
            with: "",
            options: .regularExpression
        )
    }

    private func captures(
        in text: String,
        using regex: NSRegularExpression
    ) -> [String]? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.range.location != NSNotFound else {
            return nil
        }

        return (1..<match.numberOfRanges).map { index in
            guard let range = Range(match.range(at: index), in: text) else { return "" }
            return String(text[range])
        }
    }
}
