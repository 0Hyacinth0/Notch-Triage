import Combine
import Foundation

struct CabinCompanion: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let family: Int
    let form: Int

    static let standard = [
        CabinCompanion(id: "sprout", name: "团芽", family: 0, form: 0),
        CabinCompanion(id: "cloud", name: "云绒", family: 1, form: 0),
        CabinCompanion(id: "lantern", name: "灯芽", family: 2, form: 0)
    ]
}

@MainActor final class CompanionStore: ObservableObject {
    private struct LegacyArchive: Decodable {
        struct Pet: Decodable {
            let id: UUID
            let name: String
            let family: Int
            let form: Int
        }
        struct Preferences: Decodable {
            let enabled: Bool
            let screenID: UInt32?
        }
        let pets: [Pet]
        let selected: UUID?
        let preferences: Preferences
    }
    private static let enabledKey = "NotchTriage.LoFi.enabled"
    private static let companionKey = "NotchTriage.LoFi.companion"
    private static let hiddenKey = "NotchTriage.Fishing.hidden"

    @Published private(set) var enabled: Bool
    @Published private(set) var fishingCabinHidden: Bool
    @Published private(set) var companion: CabinCompanion
    let companions: [CabinCompanion]
    let preferredDisplayID: UInt32?
    var openFishBasket: (() -> Void)?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, legacyURL: URL? = nil) {
        self.defaults = defaults
        let url = legacyURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchTriage/Companion/archive.json")
        let legacy = Self.readLegacy(url) ?? Self.readLegacy(url.appendingPathExtension("backup"))
        let oldPets = (legacy?.pets ?? []).compactMap { pet -> CabinCompanion? in
            guard (0..<3).contains(pet.family), (0..<4).contains(pet.form) else { return nil }
            return CabinCompanion(id: pet.id.uuidString, name: pet.name, family: pet.family, form: pet.form)
        }
        let choices = CabinCompanion.standard + oldPets
        companions = choices
        preferredDisplayID = legacy?.preferences.screenID
        let selection = defaults.string(forKey: Self.companionKey) ?? legacy?.selected?.uuidString
        companion = choices.first { $0.id == selection } ?? CabinCompanion.standard[2]
        enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? legacy?.preferences.enabled ?? false
        fishingCabinHidden = defaults.bool(forKey: Self.hiddenKey)
    }

    func enable(_ value: Bool) {
        enabled = value
        defaults.set(value, forKey: Self.enabledKey)
        if value { setFishingCabinHidden(false) }
    }

    func select(_ id: String) {
        guard let choice = companions.first(where: { $0.id == id }) else { return }
        companion = choice
        defaults.set(id, forKey: Self.companionKey)
    }

    func setFishingCabinHidden(_ hidden: Bool) {
        fishingCabinHidden = hidden
        defaults.set(hidden, forKey: Self.hiddenKey)
    }

    private static func readLegacy(_ url: URL) -> LegacyArchive? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 8_000_000,
              let data = try? Data(contentsOf: url), data.count <= 8_000_000 else { return nil }
        return try? JSONDecoder().decode(LegacyArchive.self, from: data)
    }
}
