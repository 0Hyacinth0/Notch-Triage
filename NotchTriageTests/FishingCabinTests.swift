import XCTest
@testable import NotchTriage

final class FishingCabinTests: XCTestCase {
    @MainActor func testFishingPhasesPauseAndLandExactlyOnce() {
        let suite = "FishingCabinTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let fish = FishSize(species: .koi, length: 51)
        let cabin = FishingCabinState(defaults: defaults, makeFish: { fish }, waitDuration: { _ in 3 })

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
        XCTAssertEqual(store.preferredDisplayID, 12)
        store.select("sprout")
        XCTAssertEqual(CompanionStore(defaults: defaults, legacyURL: archive).companion.id, "sprout")
        XCTAssertEqual(try Data(contentsOf: archive), data)
    }

    func testLargerFishSellForMoreWithinSpecies() {
        for species in CabinFish.allCases {
            let small = FishSize(species: species, length: species.lengths.lowerBound)
            let large = FishSize(species: species, length: species.lengths.upperBound)
            XCTAssertGreaterThan(large.price, small.price)
        }
    }
}
