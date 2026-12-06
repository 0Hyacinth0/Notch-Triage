import XCTest
@testable import NotchTriage

final class FishingCabinTests: XCTestCase {
    @MainActor func testFishingPhasesPauseAndLandExactlyOnce() {
        let suite = "FishingCabinTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let fish = FishSize(species: .koi, length: 51)
        let cabin = FishingCabinState(defaults: defaults, makeFish: { fish }, rollForBite: { true })

        cabin.update(now: 100)
        XCTAssertEqual(cabin.phase, .casting)
        cabin.update(now: 101)
        XCTAssertEqual(cabin.phase, .waiting)
        cabin.update(now: 104)
        XCTAssertEqual(cabin.phase, .biting)
        cabin.update(now: 106)
        XCTAssertEqual(cabin.phase, .reeling)
        XCTAssertEqual(cabin.count, 0)
        cabin.suspend(now: 107)
        XCTAssertFalse(cabin.active)
        cabin.update(now: 3_600)
        XCTAssertEqual(cabin.phase, .reeling)
        XCTAssertEqual(cabin.count, 0)
        cabin.update(now: 3_601)
        XCTAssertEqual(cabin.phase, .landed)
        XCTAssertEqual(cabin.quantity(fish), 1)
        cabin.update(now: 3_602)
        XCTAssertEqual(cabin.quantity(fish), 1)
        XCTAssertEqual(cabin.longest(for: .koi), 51)
        cabin.update(now: 3_605)
        XCTAssertEqual(cabin.phase, .casting)
        XCTAssertNil(cabin.hookedFish)

        cabin.miniature = true
        let reopened = FishingCabinState(defaults: defaults)
        XCTAssertEqual(reopened.quantity(fish), 1)
        XCTAssertEqual(reopened.width, 136)
        reopened.sellOne(fish)
        XCTAssertEqual(reopened.quantity(fish), 0)
        XCTAssertEqual(reopened.catchCount(for: .koi), 1)
        XCTAssertEqual(reopened.longest(for: .koi), 51)
    }

    @MainActor func testBiteCanMissRepeatedlyBeforeAnIndependentRollSucceeds() {
        let suite = "FishingCabinTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var rolls = 0
        let cabin = FishingCabinState(defaults: defaults, rollForBite: {
            rolls += 1
            return rolls == 3
        })

        cabin.update(now: 100)
        cabin.update(now: 101)
        cabin.update(now: 103)
        XCTAssertEqual(rolls, 0)
        cabin.update(now: 104)
        cabin.update(now: 107)
        XCTAssertEqual(rolls, 2)
        XCTAssertEqual(cabin.phase, .waiting)
        XCTAssertNil(cabin.hookedFish)
        cabin.update(now: 110)
        XCTAssertEqual(rolls, 3)
        XCTAssertEqual(cabin.phase, .biting)
        XCTAssertNotNil(cabin.hookedFish)
    }

    @MainActor func testHiddenFishRevealPersistsAfterSaleAndHighlightsLargerCatch() {
        let suite = "FishingCabinTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var nextFish = FishSize(species: .aurora, length: 63)
        let cabin = FishingCabinState(defaults: defaults, makeFish: { nextFish }, rollForBite: { true })

        for now in [100.0, 101, 104, 106] { cabin.update(now: now) }
        XCTAssertTrue(cabin.isConcealed(.aurora))
        XCTAssertFalse(cabin.hasHiddenCatch)
        XCTAssertFalse(cabin.isConcealed(.eel))
        cabin.update(now: 108)
        XCTAssertFalse(cabin.isConcealed(.aurora))
        XCTAssertEqual(cabin.catchHighlight, .hiddenDiscovery)
        cabin.sellAll()
        let reopened = FishingCabinState(defaults: defaults)
        XCTAssertFalse(reopened.isConcealed(.aurora))
        XCTAssertTrue(reopened.hasHiddenCatch)
        XCTAssertTrue(reopened.isConcealed(.glassfin))
        XCTAssertEqual(reopened.longest(for: .aurora), 63)

        nextFish = FishSize(species: .aurora, length: 90)
        cabin.update(now: 112)
        XCTAssertNil(cabin.catchHighlight)
        for now in [113.0, 116, 118, 120] { cabin.update(now: now) }
        XCTAssertEqual(cabin.catchHighlight, .record)
        XCTAssertEqual(cabin.longest(for: .aurora), 90)
    }

    @MainActor func testSellingTransfersValueAndKeepsCollectionWithMigratedFish() {
        let suite = "FishingCabinTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["minnow": 2, "carp": 1, "unknown": 8], forKey: "NotchTriage.Fishing.basket")

        let cabin = FishingCabinState(defaults: defaults)
        let minnow = FishSize(species: .minnow, length: nil)
        let value = cabin.basketValue
        XCTAssertEqual(cabin.count, 3)
        XCTAssertEqual(cabin.discovered, 2)
        XCTAssertNil(cabin.longest(for: .minnow))

        cabin.sellOne(minnow)
        XCTAssertEqual(cabin.coins, minnow.price)
        XCTAssertEqual(cabin.quantity(minnow), 1)
        cabin.sellAll()
        cabin.sellAll()
        XCTAssertEqual(cabin.coins, value)
        XCTAssertEqual(cabin.count, 0)
        XCTAssertEqual(cabin.catchCount(for: .minnow), 2)

        let reopened = FishingCabinState(defaults: defaults)
        XCTAssertEqual(reopened.coins, value)
        XCTAssertEqual(reopened.count, 0)
        XCTAssertEqual(reopened.discovered, 2)
    }

    @MainActor func testShopChargesOnceAndRestoresPurchases() {
        let suite = "FishingCabinTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["carp": 300], forKey: "NotchTriage.Fishing.basket")
        let original = FishingCabinState(defaults: defaults)
        original.sellAll()
        let cabin = FishingCabinState(defaults: defaults)
        XCTAssertEqual(cabin.coins, 5_400)

        cabin.buyRod(.starlight)
        XCTAssertFalse(cabin.shop.ownedRods.contains(.starlight))
        XCTAssertEqual(cabin.coins, 5_400)
        cabin.buyRod(.bamboo)
        cabin.buyRod(.bamboo)
        cabin.buySecondVolume()
        cabin.buySecondVolume()
        cabin.buyBait(.glow)
        XCTAssertEqual(cabin.coins, 1_570)
        XCTAssertEqual(cabin.castRod, .bamboo)
        cabin.equipRod(.twig)

        let reopened = FishingCabinState(defaults: defaults)
        XCTAssertEqual(reopened.coins, 1_570)
        XCTAssertEqual(reopened.shop.ownedRods, [.twig, .bamboo])
        XCTAssertEqual(reopened.shop.equippedRod, .twig)
        XCTAssertEqual(reopened.shop.equippedBait, .glow)
        XCTAssertEqual(reopened.baitCount(.glow), FishingBait.packSize)
        XCTAssertTrue(reopened.shop.hasSecondVolume)
        XCTAssertEqual(reopened.catchCount(for: .carp), 300)
    }

    @MainActor func testBaitConsumptionWaitsForLandingAndFallsBackWhenEmpty() {
        let suite = "FishingCabinTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["carp": 40], forKey: "NotchTriage.Fishing.basket")
        var rolls = 0
        let fish = FishSize(species: .minnow, length: 9)
        let cabin = FishingCabinState(defaults: defaults, makeFish: { fish }, rollForBite: {
            rolls += 1
            return rolls > 1
        })
        cabin.sellAll()
        cabin.buyRod(.bamboo)
        cabin.buyBait(.worm)
        for now in [100.0, 101, 104, 107, 109] { cabin.update(now: now) }
        XCTAssertEqual(cabin.phase, .reeling)
        XCTAssertEqual(cabin.phaseDuration, FishingRod.bamboo.reelDuration)
        XCTAssertEqual(cabin.baitCount(.worm), FishingBait.packSize)
        cabin.update(now: 111)
        XCTAssertEqual(cabin.baitCount(.worm), FishingBait.packSize - 1)

        for index in 0..<(FishingBait.packSize - 1) {
            let cast = 115.0 + Double(index * 12)
            for offset in [0.0, 1, 4, 6, 8] { cabin.update(now: cast + offset) }
        }
        XCTAssertEqual(cabin.quantity(fish), FishingBait.packSize)
        XCTAssertEqual(cabin.baitCount(.worm), 0)
        XCTAssertEqual(cabin.shop.equippedBait, .simple)
        XCTAssertEqual(FishingCabinState(defaults: defaults).baitCount(.worm), 0)
    }

    func testPremiumBaitKeepsHiddenFishUncommon() {
        let fish = CabinFish.allCases
        let ordinaryTotal = fish.reduce(0) { $0 + $1.catchWeight(using: .simple) }
        let premiumTotal = fish.reduce(0) { $0 + $1.catchWeight(using: .glow) }
        let ordinaryHidden = fish.filter(\.isHidden).reduce(0) { $0 + $1.catchWeight(using: .simple) }
        let premiumHidden = fish.filter(\.isHidden).reduce(0) { $0 + $1.catchWeight(using: .glow) }
        let ordinaryRate = Double(ordinaryHidden) / Double(ordinaryTotal)
        let premiumRate = Double(premiumHidden) / Double(premiumTotal)

        XCTAssertEqual(ordinaryRate, 0.00025, accuracy: 0.000001)
        XCTAssertGreaterThan(premiumRate, ordinaryRate)
        XCTAssertLessThan(premiumRate, 0.0004)
        XCTAssertEqual(FishingBait.glow.biteChance, FishingBait.simple.biteChance)
        XCTAssertGreaterThan(FishingBait.worm.biteChance, FishingBait.simple.biteChance)
    }

    @MainActor func testLegacyPetRemainsAvailableAsLoFiCompanion() throws {
        let suite = "FishingCabinTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: archive) }
        let id = UUID().uuidString
        let data = try JSONSerialization.data(withJSONObject: [
            "pets": [["id": id, "name": "阿灯", "family": 2, "form": 3, "energy": 15]],
            "selected": id,
            "preferences": ["enabled": true, "screenID": 12]
        ])
        try data.write(to: archive)

        let store = CompanionStore(defaults: defaults, legacyURL: archive)
        XCTAssertTrue(store.enabled)
        XCTAssertEqual(store.companion.name, "阿灯")
        XCTAssertEqual(store.companion.form, 3)
        XCTAssertEqual(store.companion.source, .archive)
        XCTAssertEqual(store.preferredDisplayID, 12)
        store.select("sprout")
        XCTAssertEqual(CompanionStore(defaults: defaults, legacyURL: archive).companion.id, "sprout")
        XCTAssertEqual(try Data(contentsOf: archive), data)
    }

    @MainActor func testCompanionCanReturnToTheNestAndBringBackAnEncounteredCompanion() {
        let suite = "FishingCabinTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let missingArchive = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = CompanionStore(defaults: defaults, legacyURL: missingArchive)
        XCTAssertEqual(store.companion.source, .starter)
        XCTAssertFalse(store.companions.contains(.river))
        store.toggleNest()
        XCTAssertTrue(store.enabled)
        store.toggleNest()
        XCTAssertTrue(store.restingInNest)
        store.meetRiverCompanion()
        store.meetRiverCompanion()
        XCTAssertEqual(store.companions.filter { $0 == .river }.count, 1)
        store.select(CabinCompanion.river.id)

        let reopened = CompanionStore(defaults: defaults, legacyURL: missingArchive)
        XCTAssertEqual(reopened.companion.source, .river)
        XCTAssertTrue(reopened.restingInNest)
        reopened.toggleNest()
        XCTAssertFalse(reopened.restingInNest)
        XCTAssertFalse(reopened.fishingCabinHidden)
    }

    func testLargerFishSellForMoreWithinSpecies() {
        for species in CabinFish.allCases {
            let small = FishSize(species: species, length: species.lengths.lowerBound)
            let large = FishSize(species: species, length: species.lengths.upperBound)
            XCTAssertGreaterThan(large.price, small.price)
        }
    }
}
