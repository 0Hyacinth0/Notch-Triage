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
    @ObservedObject var state: FishingCabinState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("鱼竿").font(.headline)
                    ForEach(FishingRod.allCases) { rod in rodRow(rod) }
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text("鱼饵").font(.headline)
                    Text("每条鱼入篓时消耗 1 份，耗尽后换回面团饵。")
                        .font(.caption)
                        .foregroundStyle(FishingPalette.cream.opacity(0.74))
                    ForEach(FishingBait.allCases) { bait in baitRow(bait) }
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text("图鉴").font(.headline)
                    FishingVolumeOffer(state: state)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func rodRow(_ rod: FishingRod) -> some View {
        let selected = state.shop.equippedRod == rod
        return ShopRow(
            title: "\(rod.name) · \(rod.level) 级",
            detail: rod == .twig ? "初始鱼竿" : "收线速度 +\(rod.speedBonus)%",
            icon: {
                gearIcon(rod.artwork)
            },
            actions: {
                if selected {
                    Text(state.castRod == rod ? "已装备" : "下次抛竿装备")
                        .font(.caption)
                        .foregroundStyle(FishingPalette.cream.opacity(0.73))
                } else if state.shop.ownedRods.contains(rod) {
                    Button("装备") { state.equipRod(rod) }
                        .disabled(state.storageIssue)
                } else {
                    Button("购买 · \(rod.price.formatted())") { state.buyRod(rod) }
                        .disabled(state.coins < rod.price || state.storageIssue)
                }
            }
        )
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
            icon: {
                gearIcon(bait.artwork)
            },
            actions: {
                if selected {
                    Text("使用中").font(.caption).foregroundStyle(FishingPalette.cream.opacity(0.73))
                } else if bait == .simple || stock > 0 {
                    Button("使用") { state.equipBait(bait) }.disabled(state.storageIssue)
                }
                if bait != .simple {
                    Button("+\(FishingBait.packSize) 份 · \(bait.price.formatted())") { state.buyBait(bait) }
                        .help("购买 \(FishingBait.packSize) 份\(bait.name)，花费 \(bait.price.formatted()) 渔币")
                        .disabled(state.coins < bait.price || state.storageIssue)
                }
            }
        )
    }
    private func gearIcon(_ name: String) -> some View {
        Image(name)
            .resizable()
            .interpolation(.none)
            .scaledToFit()
            .padding(3)
    }

}

struct FishingVolumeOffer: View {
    @ObservedObject var state: FishingCabinState

    var body: some View {
        let price = FishingShopProgress.secondVolumePrice
        ShopRow(
            title: "鱼类图鉴下册",
            detail: "查看另外 \(CabinFish.allCases.filter(\.inSecondVolume).count) 种鱼的图鉴与纪录",
            icon: {
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(FishingPalette.gold)
            },
            actions: {
                if state.shop.hasSecondVolume {
                    Text("已解锁").font(.caption).foregroundStyle(FishingPalette.cream.opacity(0.73))
                } else {
                    Button("解锁 · \(price.formatted())") { state.buySecondVolume() }
                        .disabled(state.coins < price || state.storageIssue)
                }
            }
        )
    }
}

private struct ShopRow<Icon: View, Actions: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var icon: () -> Icon
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 9) {
            icon()
                .frame(width: 33, height: 30)
                .background(FishingPalette.background, in: RoundedRectangle(cornerRadius: 5))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.caption).foregroundStyle(FishingPalette.cream.opacity(0.74))
            }
            Spacer(minLength: 6)
            HStack(spacing: 5, content: actions)
                .controlSize(.small)
                .fixedSize()
        }
        .padding(8)
        .background(FishingPalette.row, in: RoundedRectangle(cornerRadius: 9))
    }
}
