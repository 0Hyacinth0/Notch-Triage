import SwiftUI

extension FishingRod {
    var finish: (outline: Color, shaft: Color, wrap: Color) {
        switch self {
        case .twig: (Color(red: 0.27, green: 0.14, blue: 0.15), Color(red: 0.93, green: 0.69, blue: 0.45), .clear)
        case .bamboo: (Color(red: 0.13, green: 0.30, blue: 0.22), Color(red: 0.71, green: 0.87, blue: 0.43),
                      Color(red: 0.95, green: 0.72, blue: 0.40))
        case .copper: (Color(red: 0.37, green: 0.15, blue: 0.11), Color(red: 1, green: 0.57, blue: 0.33),
                      Color(red: 0.99, green: 0.81, blue: 0.48))
        case .starlight: (Color(red: 0.20, green: 0.16, blue: 0.40), Color(red: 0.74, green: 0.71, blue: 1),
                         Color(red: 0.55, green: 0.91, blue: 0.95))
        }
    }
}

struct FishingShopView: View {
    private enum Shelf {
        case rods, bait, volumes
    }

    @ObservedObject var state: FishingCabinState
    @State private var shelf = Shelf.rods

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("小铺货架", selection: $shelf) {
                Text("鱼竿").tag(Shelf.rods)
                Text("鱼饵").tag(Shelf.bait)
                Text("图鉴下册").tag(Shelf.volumes)
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 225)

            ScrollView {
                switch shelf {
                case .rods:
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 169), spacing: 8)], spacing: 8) {
                        ForEach(FishingRod.allCases) { rod in rodCard(rod) }
                    }
                case .bait:
                    VStack(alignment: .leading, spacing: 7) {
                        Text("付费鱼饵在鱼入篓时消耗，耗尽后自动换回面团饵。")
                            .font(.caption)
                            .foregroundStyle(FishingPalette.muted)
                        ForEach(FishingBait.allCases) { bait in baitRow(bait) }
                    }
                case .volumes:
                    FishingVolumeOffer(state: state)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func rodCard(_ rod: FishingRod) -> some View {
        let selected = state.shop.equippedRod == rod
        let color = rod.finish.shaft
        return VStack(alignment: .leading, spacing: 7) {
            Image(rod.artwork)
                .resizable()
                .interpolation(.none)
                .scaledToFit()
                .frame(width: 58, height: 58)
                .padding(6)
                .frame(maxWidth: .infinity)
                .background(FishingPalette.background, in: RoundedRectangle(cornerRadius: 5))
                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(color.opacity(0.23)) }
                .accessibilityHidden(true)
            HStack(spacing: 4) {
                Text(rod.name).font(.callout.weight(.semibold))
                Spacer(minLength: 0)
                Text("\(rod.level) 级").font(.caption).foregroundStyle(color)
            }
            Text(rod == .twig ? "初始鱼竿" : "收线速度 +\(rod.speedBonus)%")
                .font(.caption).foregroundStyle(FishingPalette.muted)
            HStack(spacing: 5) {
                if selected {
                    Label(state.castRod == rod ? "已装备" : "下次抛竿装备", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(FishingPalette.teal)
                } else if state.shop.ownedRods.contains(rod) {
                    Button("装备") { state.equipRod(rod) }
                        .buttonStyle(FishingActionStyle(accent: FishingPalette.teal))
                        .disabled(state.storageIssue)
                } else {
                    Button("购买 · \(rod.price.formatted())") { state.buyRod(rod) }
                        .buttonStyle(FishingActionStyle())
                        .disabled(state.coins < rod.price || state.storageIssue)
                }
            }
            .frame(minHeight: 27)
        }
        .padding(8)
        .modifier(FishingPanelSurface(accent: selected ? FishingPalette.teal.opacity(0.55) : FishingPalette.border))
    }

    private func baitRow(_ bait: FishingBait) -> some View {
        let stock = state.baitCount(bait)
        let selected = state.shop.equippedBait == bait
        let effect = switch bait {
        case .simple: "无限供应"
        case .worm: "更容易咬钩"
        case .glow: "更容易遇到稀有及以上鱼种"
        }
        return ShopRow(
            title: "\(bait.name) · \(bait.level) 级",
            detail: bait == .simple ? effect : "\(effect) · 剩 \(stock) 份",
            selected: selected,
            icon: {
                Image(bait.artwork).resizable().interpolation(.none).scaledToFit().padding(4)
            },
            actions: {
                if selected {
                    Text("使用中").font(.caption).foregroundStyle(FishingPalette.teal)
                } else if bait == .simple || stock > 0 {
                    Button("使用") { state.equipBait(bait) }
                        .buttonStyle(FishingActionStyle(accent: FishingPalette.teal))
                        .disabled(state.storageIssue)
                }
                if bait != .simple {
                    Button("+\(FishingBait.packSize) 份 · \(bait.price.formatted())") { state.buyBait(bait) }
                        .buttonStyle(FishingActionStyle())
                        .help("购买 \(FishingBait.packSize) 份\(bait.name)，花费 \(bait.price.formatted()) 渔币")
                        .disabled(state.coins < bait.price || state.storageIssue)
                }
            }
        )
    }
}

struct FishingVolumeOffer: View {
    @ObservedObject var state: FishingCabinState

    var body: some View {
        let price = FishingShopProgress.secondVolumePrice
        ShopRow(
            title: "鱼类图鉴下册",
            detail: "查看另外 \(CabinFish.allCases.filter(\.inSecondVolume).count) 种鱼的图鉴与纪录",
            selected: state.shop.hasSecondVolume,
            icon: {
                Image(systemName: state.shop.hasSecondVolume ? "book.closed.fill" : "lock.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(FishingPalette.gold)
            },
            actions: {
                if state.shop.hasSecondVolume {
                    Text("已解锁").font(.caption).foregroundStyle(FishingPalette.teal)
                } else {
                    Button("解锁 · \(price.formatted())") { state.buySecondVolume() }
                        .buttonStyle(FishingActionStyle(prominent: true))
                        .disabled(state.coins < price || state.storageIssue)
                }
            }
        )
    }
}

private struct ShopRow<Icon: View, Actions: View>: View {
    let title: String
    let detail: String
    let selected: Bool
    @ViewBuilder var icon: () -> Icon
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 9) {
            icon()
                .frame(width: 43, height: 36)
                .background(FishingPalette.background, in: RoundedRectangle(cornerRadius: 5))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.caption).foregroundStyle(FishingPalette.muted)
            }
            Spacer(minLength: 5)
            HStack(spacing: 5, content: actions)
                .fixedSize()
        }
        .padding(8)
        .modifier(FishingPanelSurface(accent: selected ? FishingPalette.teal.opacity(0.48) : FishingPalette.border))
    }
}
