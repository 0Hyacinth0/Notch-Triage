import SwiftUI

struct CompanionSettingsView: View {
    @ObservedObject var store: CompanionStore

    var body: some View {
        SettingsPage(title: "桌面伙伴", subtitle: "挑一只精灵，在桌面一角陪你钓鱼。", symbol: "pawprint") {
            Toggle("开启桌面伙伴", isOn: Binding(get: { store.enabled }, set: store.enable))
                .toggleStyle(.switch)

            SettingsGroup(title: "伙伴小窝") {
                HStack(spacing: 18) {
                    Image(nsImage: CompanionArtwork.sprite(
                        family: store.companion.family, form: store.companion.form))
                        .resizable()
                        .interpolation(.none)
                        .frame(width: 76, height: 76)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 7) {
                        Picker("陪伴你的精灵", selection: Binding(get: { store.companion.id }, set: store.select)) {
                            ForEach(store.companions) { companion in
                                Text(companion.name).tag(companion.id)
                            }
                        }
                        .fixedSize()
                        LabeledContent("来源", value: store.companion.source.rawValue)
                        LabeledContent("位置", value: store.restingInNest || !store.enabled ? "在小窝休息" : "在钓鱼小屋")
                        Button(store.restingInNest || !store.enabled ? "带去钓鱼" : "回小窝", action: store.toggleNest)
                    }
                }
            }

            HStack {
                Button(store.fishingCabinHidden ? "显示钓鱼小屋" : "隐藏钓鱼小屋") {
                    store.setFishingCabinHidden(!store.fishingCabinHidden)
                }
                .disabled(!store.enabled)
                Button("打开鱼篓、图鉴和小铺") { store.openFishBasket?() }
            }
        }
    }
}
