import SwiftUI

enum FishingPalette {
    static let cream = Color(red: 1, green: 0.93, blue: 0.81)
    static let wood = Color(red: 0.22, green: 0.14, blue: 0.17)
    static let background = Color(red: 0.17, green: 0.13, blue: 0.17)
    static let row = Color(red: 0.25, green: 0.19, blue: 0.24)
    static let gold = Color(red: 1, green: 0.79, blue: 0.45)
}

extension FishRarity {
    var tint: Color {
        switch self {
        case .common: Color(red: 0.79, green: 0.87, blue: 0.87)
        case .uncommon: Color(red: 0.64, green: 0.87, blue: 0.67)
        case .rare: Color(red: 0.64, green: 0.80, blue: 1)
        case .epic: Color(red: 0.88, green: 0.68, blue: 1)
        case .legendary: FishingPalette.gold
        }
    }
}

struct FishPortrait: View {
    let species: CabinFish

    var body: some View {
        Image(species.artwork)
            .resizable()
            .interpolation(.none)
            .scaledToFit()
            .accessibilityHidden(true)
    }
}

struct FishingCollectionView: View {
    private enum Section {
        case basket, book
    }
    @ObservedObject var state: FishingCabinState
    @State private var section = Section.basket
    @State private var confirmsSale = false

    private let cream = FishingPalette.cream

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Picker("查看", selection: $section) {
                    Label("鱼篓", systemImage: "basket").tag(Section.basket)
                    Label("图鉴", systemImage: "book.closed").tag(Section.book)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 196)
                Spacer()
                Label("\(state.coins.formatted()) 渔币", systemImage: "circle.hexagongrid.fill")
                    .font(.system(.callout, design: .monospaced, weight: .semibold))
                    .foregroundStyle(FishingPalette.gold)
                    .help("售卖鱼获获得渔币")
            }

            if state.storageIssue {
                Text("鱼获存档无法读取，进度暂停保存。")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(FishingPalette.gold)
            }

            if section == .basket {
                basket
            } else {
                book
            }
        }
        .padding(16)
        .foregroundStyle(cream)
        .background(FishingPalette.background)
        .preferredColorScheme(.dark)
        .alert("卖出鱼篓里的所有鱼？", isPresented: $confirmsSale) {
            Button("取消", role: .cancel) {}
            Button("全部卖出") { state.sellAll() }
        } message: {
            Text("卖出 \(state.count) 条鱼，获得 \(state.basketValue) 渔币。")
        }
    }

    private var basket: some View {
        VStack(spacing: 12) {
            if state.inventory.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "basket").font(.system(size: 30, weight: .light))
                    Text("鱼篓还是空的").font(.headline)
                    Text("小屋钓到的鱼会自动放进来。").font(.callout).foregroundStyle(cream.opacity(0.70))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(state.inventory, id: \.self) { fish in
                            HStack(spacing: 10) {
                                portrait(fish.species)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 5) {
                                        Text(fish.species.name).fontWeight(.semibold)
                                        rarity(fish.species)
                                    }
                                    Text("\(fish.lengthLabel) · \(state.quantity(fish)) 条")
                                        .font(.caption).foregroundStyle(cream.opacity(0.72))
                                }
                                Spacer()
                                Button {
                                    state.sellOne(fish)
                                } label: {
                                    Text("卖 1 条 · \(fish.price)")
                                }
                                .help("卖出一条，获得 \(fish.price) 渔币")
                                .disabled(state.storageIssue)
                            }
                            .padding(8)
                            .background(FishingPalette.row, in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                }
            }
            HStack {
                Text("\(state.count) 条鱼 · 共值 \(state.basketValue.formatted()) 渔币")
                    .font(.caption).foregroundStyle(cream.opacity(0.72))
                Spacer()
                Button("全部卖出") { confirmsSale = true }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.60, green: 0.33, blue: 0.39))
                    .disabled(state.count == 0 || state.storageIssue)
            }
        }
    }

    private var book: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("已发现 \(state.discovered) / \(CabinFish.allCases.count) 种")
                .font(.caption).foregroundStyle(cream.opacity(0.72))
            ScrollView {
                LazyVStack(spacing: 7) {
                    ForEach(CabinFish.allCases) { species in
                        let count = state.catchCount(for: species)
                        HStack(spacing: 10) {
                            portrait(species).opacity(count > 0 ? 1 : 0.30)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Text(species.name).fontWeight(.semibold)
                                    rarity(species)
                                }
                                Text("体长 \(species.lengths.lowerBound)–\(species.lengths.upperBound) cm")
                                    .font(.caption).foregroundStyle(cream.opacity(0.68))
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(count == 0 ? "未发现" : "钓到 \(count) 条")
                                if let best = state.longest(for: species) {
                                    Text("最长 \(best) cm")
                                } else if count > 0 {
                                    Text("最长未测量")
                                }
                            }
                            .font(.caption).foregroundStyle(cream.opacity(0.74))
                        }
                        .padding(8)
                        .background(FishingPalette.row, in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func portrait(_ species: CabinFish) -> some View {
        FishPortrait(species: species)
            .frame(width: 47, height: 31)
            .padding(4)
            .background(FishingPalette.background, in: RoundedRectangle(cornerRadius: 5))
    }

    private func rarity(_ species: CabinFish) -> some View {
        Text(species.rarity.rawValue)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(species.rarity.tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(species.rarity.tint.opacity(0.12), in: Capsule())
    }
}
