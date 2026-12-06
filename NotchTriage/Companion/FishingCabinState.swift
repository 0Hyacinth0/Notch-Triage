import Foundation
import Combine

enum FishRarity: String {
    case common = "普通", uncommon = "少见", rare = "稀有", epic = "史诗", legendary = "传说"
}

enum CabinFish: String, CaseIterable, Codable, Identifiable {
    case minnow, perch, carp, koi, moonfish
    case bitterling, goby, loach, puffer, eel, catfish, glassfin, aurora

    private struct Profile {
        let name: String
        let rarity: FishRarity
        let lengths: ClosedRange<Int>
        let price: Int
        let weight: Int
        var hidden = false
    }

    private var profile: Profile {
        switch self {
        case .minnow: Profile(name: "小银鱼", rarity: .common, lengths: 5...16, price: 4, weight: 28700)
        case .perch: Profile(name: "青纹鲈", rarity: .uncommon, lengths: 15...38, price: 9, weight: 14500)
        case .carp: Profile(name: "红尾鲤", rarity: .rare, lengths: 24...66, price: 18, weight: 5600)
        case .koi: Profile(name: "樱花锦鲤", rarity: .epic, lengths: 32...78, price: 38, weight: 180)
        case .moonfish: Profile(name: "月光鱼", rarity: .legendary, lengths: 18...52, price: 85, weight: 30)
        case .bitterling: Profile(name: "金鳍鳑鲏", rarity: .common, lengths: 4...12, price: 5, weight: 19000)
        case .goby: Profile(name: "黑纹虾虎", rarity: .common, lengths: 6...18, price: 6, weight: 17300)
        case .loach: Profile(name: "铜纹泥鳅", rarity: .uncommon, lengths: 9...27, price: 10, weight: 10700)
        case .puffer: Profile(name: "青点河豚", rarity: .rare, lengths: 8...24, price: 20, weight: 2400)
        case .eel: Profile(name: "蓝带鳗", rarity: .rare, lengths: 30...96, price: 24, weight: 1500)
        case .catfish: Profile(name: "赤须鲶", rarity: .epic, lengths: 24...94, price: 44, weight: 65)
        case .glassfin: Profile(name: "星砂玻璃鱼", rarity: .legendary, lengths: 9...31, price: 110, weight: 20, hidden: true)
        case .aurora: Profile(name: "极光龙鱼", rarity: .legendary, lengths: 44...121, price: 180, weight: 5, hidden: true)
        }
    }

    var id: String { rawValue }
    var artwork: String { "FishingFish-" + rawValue }
    var name: String { profile.name }
    var rarity: FishRarity { profile.rarity }
    var lengths: ClosedRange<Int> { profile.lengths }
    var basePrice: Int { profile.price }
    var isHidden: Bool { profile.hidden }

    var inSecondVolume: Bool {
        switch self {
        case .puffer, .eel, .catfish, .glassfin, .aurora: true
        default: false
        }
    }

    func catchWeight(using bait: FishingBait) -> Int {
        switch rarity {
        case .common, .uncommon: profile.weight
        case .rare, .epic, .legendary: profile.weight * bait.rareWeightPercent / 100
        }
    }

    static func roll(using bait: FishingBait) -> Self {
        let total = allCases.reduce(0) { $0 + $1.catchWeight(using: bait) }
        var ticket = Int.random(in: 0..<total)
        for fish in allCases {
            ticket -= fish.catchWeight(using: bait)
            if ticket < 0 { return fish }
        }
        return .minnow
    }
}

enum FishCatchHighlight: Equatable {
    case discovery, record, hiddenDiscovery

    var title: String {
        switch self {
        case .discovery: "首次发现"
        case .record: "刷新体长纪录"
        case .hiddenDiscovery: "发现隐藏鱼"
        }
    }
}

struct FishSize: Hashable, Codable {
    let species: CabinFish
    let length: Int?

    var lengthLabel: String { length.map { "\($0) cm" } ?? "未测量" }
    var price: Int {
        guard let length else { return species.basePrice }
        let range = species.lengths
        return species.basePrice + species.basePrice * (length - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    static func catchFish(using bait: FishingBait) -> Self {
        let species = CabinFish.roll(using: bait)
        return Self(species: species, length: .random(in: species.lengths))
    }
}

private struct FishRecord: Codable {
    var total = 0
    var longest: Int?
}

private struct FishingSave: Codable {
    var basket: [FishSize: Int] = [:]
    var records: [CabinFish: FishRecord] = [:]
    var coins = 0
    var shop: FishingShopProgress?
}

enum FishingPhase: CaseIterable {
    case casting, waiting, biting, reeling, landed

    var label: String {
        switch self {
        case .casting: "抛竿"
        case .waiting: "静候鱼讯"
        case .biting: "鱼咬钩了"
        case .reeling: "收线"
        case .landed: "鱼儿入篓"
        }
    }
}

@MainActor final class FishingCabinState: ObservableObject {
    private static let miniatureKey = "NotchTriage.Fishing.miniature"
    private static let saveKey = "NotchTriage.Fishing.collection"
    private static let oldBasketKey = "NotchTriage.Fishing.basket"
    private static let biteCheckInterval: TimeInterval = 3

    @Published var miniature: Bool {
        didSet { defaults.set(miniature, forKey: Self.miniatureKey) }
    }
    @Published private var save: FishingSave
    @Published private(set) var active = false
    @Published private(set) var phase = FishingPhase.casting
    @Published private(set) var hookedFish: FishSize?
    @Published private(set) var castRod = FishingRod.twig
    @Published private(set) var catchHighlight: FishCatchHighlight?
    @Published private(set) var storageIssue = false
    private(set) var phaseStarted: TimeInterval = 0
    private(set) var phaseDuration: TimeInterval = 0.85

    private let defaults: UserDefaults
    private let makeFish: (FishingBait) -> FishSize
    private let rollForBite: (FishingBait) -> Bool
    private var hookedBait = FishingBait.simple
    private var suspendedAt: TimeInterval?

    var width: CGFloat { miniature ? 136 : 302 }
    var count: Int { save.basket.values.reduce(0, +) }
    var coins: Int { save.coins }
    var shop: FishingShopProgress { save.shop ?? FishingShopProgress() }
    var visibleBait: FishingBait { phase == .biting ? hookedBait : shop.equippedBait }
    var discovered: Int { save.records.count }
    var hasHiddenCatch: Bool { save.records.keys.contains(where: \.isHidden) }
    var basketValue: Int { save.basket.reduce(0) { $0 + $1.key.price * $1.value } }
    var inventory: [FishSize] {
        CabinFish.allCases.flatMap { species in
            save.basket.keys.filter { $0.species == species }.sorted { ($0.length ?? 0) > ($1.length ?? 0) }
        }
    }

    init(defaults: UserDefaults = .standard, makeFish: (() -> FishSize)? = nil,
         rollForBite: (() -> Bool)? = nil) {
        self.defaults = defaults
        self.makeFish = { bait in makeFish?() ?? FishSize.catchFish(using: bait) }
        self.rollForBite = { bait in rollForBite?() ?? (Int.random(in: 0..<100) < bait.biteChance) }
        miniature = defaults.bool(forKey: Self.miniatureKey)
        if let data = defaults.data(forKey: Self.saveKey) {
            let restored = try? JSONDecoder().decode(FishingSave.self, from: data)
            save = restored ?? FishingSave()
            storageIssue = restored == nil
        } else {
            let oldBasket = defaults.dictionary(forKey: Self.oldBasketKey) as? [String: Int] ?? [:]
            var migrated = FishingSave()
            for fish in CabinFish.allCases {
                guard let count = oldBasket[fish.rawValue], count > 0 else { continue }
                migrated.basket[FishSize(species: fish, length: nil)] = count
                migrated.records[fish] = FishRecord(total: count)
            }
            save = migrated
            if !migrated.basket.isEmpty { persist() }
        }
        castRod = shop.equippedRod
    }

    func quantity(_ fish: FishSize) -> Int { save.basket[fish, default: 0] }
    func catchCount(for fish: CabinFish) -> Int { save.records[fish]?.total ?? 0 }
    func isConcealed(_ fish: CabinFish) -> Bool { fish.isHidden && catchCount(for: fish) == 0 }
    func longest(for fish: CabinFish) -> Int? { save.records[fish]?.longest }

    func sellOne(_ fish: FishSize) {
        let count = quantity(fish)
        guard !storageIssue, count > 0 else { return }
        var updated = save
        updated.basket[fish] = count > 1 ? count - 1 : nil
        updated.coins += fish.price
        save = updated
        persist()
    }

    func sellAll() {
        guard !storageIssue, !save.basket.isEmpty else { return }
        var updated = save
        updated.coins += basketValue
        updated.basket.removeAll()
        save = updated
        persist()
    }

    func baitCount(_ bait: FishingBait) -> Int { shop.baitStock[bait, default: 0] }

    func buyRod(_ rod: FishingRod) {
        guard !shop.ownedRods.contains(rod) else { return }
        updateShop(cost: rod.price) {
            $0.ownedRods.insert(rod)
            $0.equippedRod = rod
        }
    }

    func equipRod(_ rod: FishingRod) {
        guard shop.ownedRods.contains(rod), shop.equippedRod != rod else { return }
        updateShop { $0.equippedRod = rod }
    }

    func buyBait(_ bait: FishingBait) {
        guard bait != .simple else { return }
        updateShop(cost: bait.price) {
            $0.baitStock[bait, default: 0] += FishingBait.packSize
            $0.equippedBait = bait
        }
    }

    func equipBait(_ bait: FishingBait) {
        guard bait == .simple || baitCount(bait) > 0 else { return }
        guard shop.equippedBait != bait else { return }
        updateShop { $0.equippedBait = bait }
    }

    func buySecondVolume() {
        guard !shop.hasSecondVolume else { return }
        updateShop(cost: FishingShopProgress.secondVolumePrice) { $0.hasSecondVolume = true }
    }

    private func updateShop(cost: Int = 0, _ edit: (inout FishingShopProgress) -> Void) {
        guard !storageIssue, save.coins >= cost else { return }
        var updated = save
        var gear = shop
        edit(&gear)
        updated.coins -= cost
        updated.shop = gear
        save = updated
        persist()
        if phase == .casting { castRod = gear.equippedRod }
    }

    func update(now: TimeInterval) {
        if !active {
            phaseStarted = suspendedAt.map { phaseStarted + max(0, now - $0) } ?? now
            suspendedAt = nil
            active = true
            return
        }
        guard now - phaseStarted >= phaseDuration else { return }
        switch phase {
        case .casting:
            enter(.waiting, now, Self.biteCheckInterval)
        case .waiting:
            let selectedBait = shop.equippedBait
            let bait = baitCount(selectedBait) > 0 ? selectedBait : .simple
            guard rollForBite(bait) else {
                phaseStarted = now
                return
            }
            hookedBait = bait
            hookedFish = makeFish(bait)
            enter(.biting, now, 1.15)
        case .biting:
            enter(.reeling, now, castRod.reelDuration)
        case .reeling:
            if let fish = hookedFish { land(fish) }
            enter(.landed, now, 3.2)
        case .landed:
            hookedFish = nil
            catchHighlight = nil
            castRod = shop.equippedRod
            enter(.casting, now, 0.85)
        }
    }

    func suspend(now: TimeInterval) {
        guard active else { return }
        suspendedAt = now
        active = false
    }

    func progress(at now: TimeInterval) -> Double {
        let time = suspendedAt ?? now
        return min(1, max(0, (time - phaseStarted) / phaseDuration))
    }

    private func enter(_ next: FishingPhase, _ now: TimeInterval, _ duration: TimeInterval) {
        phaseStarted = now
        phaseDuration = duration
        phase = next
    }

    private func land(_ fish: FishSize) {
        guard !storageIssue else { return }
        var updated = save
        updated.basket[fish, default: 0] += 1
        var record = updated.records[fish.species] ?? FishRecord()
        if record.total == 0 {
            catchHighlight = fish.species.isHidden ? .hiddenDiscovery : .discovery
        } else if let length = fish.length, let longest = record.longest, length > longest {
            catchHighlight = .record
        }
        record.total += 1
        if let length = fish.length {
            record.longest = max(record.longest ?? 0, length)
        }
        updated.records[fish.species] = record
        if hookedBait != .simple, var gear = updated.shop,
            let remaining = gear.baitStock[hookedBait], remaining > 0
        {
            gear.baitStock[hookedBait] = remaining - 1
            if remaining == 1, gear.equippedBait == hookedBait { gear.equippedBait = .simple }
            updated.shop = gear
        }
        save = updated
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(save) else { return }
        defaults.set(data, forKey: Self.saveKey)
    }
}
