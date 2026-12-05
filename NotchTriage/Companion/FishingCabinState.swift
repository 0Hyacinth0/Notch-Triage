import Foundation
import Combine

enum FishRarity: String {
    case common = "普通", uncommon = "少见", rare = "稀有", epic = "史诗", legendary = "传说"
}

enum CabinFish: String, CaseIterable, Codable, Identifiable {
    case minnow, perch, carp, koi, moonfish

    var id: String { rawValue }
    var artwork: String { "FishingFish-" + rawValue }
    var name: String {
        switch self {
        case .minnow: "小银鱼"
        case .perch: "青纹鲈"
        case .carp: "红尾鲤"
        case .koi: "樱花锦鲤"
        case .moonfish: "月光鱼"
        }
    }
    var rarity: FishRarity {
        switch self {
        case .minnow: .common
        case .perch: .uncommon
        case .carp: .rare
        case .koi: .epic
        case .moonfish: .legendary
        }
    }
    var lengths: ClosedRange<Int> {
        switch self {
        case .minnow: 5...16
        case .perch: 15...38
        case .carp: 24...66
        case .koi: 32...78
        case .moonfish: 18...52
        }
    }
    var basePrice: Int {
        switch self {
        case .minnow: 4
        case .perch: 9
        case .carp: 18
        case .koi: 38
        case .moonfish: 85
        }
    }

    static func roll() -> Self {
        switch Int.random(in: 0..<100) {
        case 0..<44: .minnow
        case 44..<70: .perch
        case 70..<88: .carp
        case 88..<98: .koi
        default: .moonfish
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

    static func catchFish() -> Self {
        let species = CabinFish.roll()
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

    @Published var miniature: Bool {
        didSet { defaults.set(miniature, forKey: Self.miniatureKey) }
    }
    @Published private var save: FishingSave
    @Published private(set) var active = false
    @Published private(set) var phase = FishingPhase.casting
    @Published private(set) var hookedFish: FishSize?
    @Published private(set) var storageIssue = false
    private(set) var phaseStarted: TimeInterval = 0
    private(set) var phaseDuration: TimeInterval = 0.85

    private let defaults: UserDefaults
    private let makeFish: () -> FishSize
    private let waitDuration: (Bool) -> TimeInterval
    private var suspendedAt: TimeInterval?
    private var hasLanded = false

    var width: CGFloat { miniature ? 136 : 302 }
    var count: Int { save.basket.values.reduce(0, +) }
    var coins: Int { save.coins }
    var discovered: Int { save.records.count }
    var basketValue: Int { save.basket.reduce(0) { $0 + $1.key.price * $1.value } }
    var inventory: [FishSize] {
        CabinFish.allCases.flatMap { species in
            save.basket.keys.filter { $0.species == species }.sorted { ($0.length ?? 0) > ($1.length ?? 0) }
        }
    }

    init(defaults: UserDefaults = .standard, makeFish: @escaping () -> FishSize = FishSize.catchFish,
         waitDuration: @escaping (Bool) -> TimeInterval = { first in
             first ? .random(in: 4...7) : .random(in: 12...22)
         }) {
        self.defaults = defaults
        self.makeFish = makeFish
        self.waitDuration = waitDuration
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
    }

    func quantity(_ fish: FishSize) -> Int { save.basket[fish, default: 0] }
    func catchCount(for fish: CabinFish) -> Int { save.records[fish]?.total ?? 0 }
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
            enter(.waiting, now, waitDuration(!hasLanded))
        case .waiting:
            hookedFish = makeFish()
            enter(.biting, now, 1.15)
        case .biting:
            enter(.reeling, now, 1.45)
        case .reeling:
            if let fish = hookedFish { land(fish) }
            hasLanded = true
            enter(.landed, now, 3.2)
        case .landed:
            hookedFish = nil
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
        record.total += 1
        if let length = fish.length {
            record.longest = max(record.longest ?? 0, length)
        }
        updated.records[fish.species] = record
        save = updated
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(save) else { return }
        defaults.set(data, forKey: Self.saveKey)
    }
}
