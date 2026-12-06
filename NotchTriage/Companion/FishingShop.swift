import Foundation

enum FishingRod: String, Codable, CaseIterable, Identifiable {
    case twig, bamboo, copper, starlight

    var id: Self { self }
    var artwork: String { "FishingRod-" + rawValue }

    private var details: (name: String, level: Int, price: Int, reelDuration: TimeInterval) {
        switch self {
        case .twig: ("木枝竿", 1, 0, 1.45)
        case .bamboo: ("青竹竿", 2, 450, 1.34)
        case .copper: ("铜铃竿", 3, 4200, 1.22)
        case .starlight: ("星纹竿", 4, 24000, 1.12)
        }
    }

    var name: String { details.name }
    var level: Int { details.level }
    var price: Int { details.price }
    var reelDuration: TimeInterval { details.reelDuration }
    var speedBonus: Int { Int(((Self.twig.reelDuration / reelDuration - 1) * 100).rounded()) }
}

enum FishingBait: String, Codable, CaseIterable, Identifiable {
    case simple, worm, glow

    var id: Self { self }
    var artwork: String { "FishingBait-" + rawValue }
    static let packSize = 5

    private var details: (name: String, level: Int, price: Int, biteChance: Int, rareWeightPercent: Int) {
        switch self {
        case .simple: ("面团饵", 1, 0, 12, 100)
        case .worm: ("红虫饵", 2, 30, 17, 100)
        case .glow: ("星萤饵", 3, 180, 12, 150)
        }
    }

    var name: String { details.name }
    var level: Int { details.level }
    var price: Int { details.price }
    var biteChance: Int { details.biteChance }
    var rareWeightPercent: Int { details.rareWeightPercent }
}

struct FishingShopProgress: Codable {
    static let secondVolumePrice = 3200
    var ownedRods: Set<FishingRod> = [.twig]
    var equippedRod = FishingRod.twig
    var baitStock: [FishingBait: Int] = [:]
    var equippedBait = FishingBait.simple
    var hasSecondVolume = false
}
