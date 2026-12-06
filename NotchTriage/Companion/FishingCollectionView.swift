import SwiftUI

enum FishingPalette {
    static let cream = Color(red: 1, green: 0.93, blue: 0.81)
    static let wood = Color(red: 0.22, green: 0.14, blue: 0.17)
    static let background = Color(red: 0.13, green: 0.10, blue: 0.13)
    static let row = Color(red: 0.22, green: 0.16, blue: 0.20)
    static let gold = Color(red: 1, green: 0.79, blue: 0.45)
    static let teal = Color(red: 0.55, green: 0.84, blue: 0.76)
    static let muted = cream.opacity(0.69)
    static let border = cream.opacity(0.13)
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

struct FishingPanelSurface: ViewModifier {
    var accent: Color = FishingPalette.border

    func body(content: Content) -> some View {
        content
            .background(FishingPalette.row, in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9).strokeBorder(accent)
                    .allowsHitTesting(false)
            }
    }
}

struct FishingActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var accent: Color = FishingPalette.gold
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.caption, weight: .semibold))
            .foregroundStyle(enabled && prominent ? FishingPalette.background : accent.opacity(enabled ? 1 : 0.4))
            .padding(.horizontal, 10)
            .frame(minHeight: 27)
            .background(
                accent.opacity(enabled && prominent ? (configuration.isPressed ? 0.77 : 1)
                               : (configuration.isPressed ? 0.22 : 0.10)),
                in: RoundedRectangle(cornerRadius: 5))
            .overlay {
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(accent.opacity(enabled ? 0.34 : 0.14))
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
    }
}

struct FishingCollectionView: View {
    enum Section: CaseIterable {
        case basket, book, shop

        var title: LocalizedStringKey {
            switch self {
            case .basket: "鱼篓"
            case .book: "图鉴"
            case .shop: "小铺"
            }
        }

        var header: LocalizedStringKey {
            switch self {
            case .basket: "鱼篓"
            case .book: "鱼类图鉴"
            case .shop: "河岸小铺"
            }
        }

        var symbol: String {
            switch self {
            case .basket: "basket"
            case .book: "book.closed"
            case .shop: "storefront"
            }
        }

        var image: String {
            switch self {
            case .basket: "FishingUI-Basket"
            case .book: "FishingUI-Book"
            case .shop: "FishingUI-Shop"
            }
        }
    }

    @ObservedObject var state: FishingCabinState
    @State private var section: Section
    @State private var confirmsSale = false
    @State private var readsSecondVolume = false

    init(state: FishingCabinState, initialSection: Section = .basket) {
        self.state = state
        _section = State(initialValue: initialSection)
    }

    var body: some View {
        VStack(spacing: 10) {
            navigation
            header
            if state.storageIssue {
                Label("鱼获存档无法读取，进度暂停保存。", systemImage: "exclamationmark.triangle")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(FishingPalette.gold)
            }
            switch section {
            case .basket: basket
            case .book: book
            case .shop: FishingShopView(state: state)
            }
        }
        .padding(14)
        .foregroundStyle(FishingPalette.cream)
        .background(FishingPalette.background)
        .preferredColorScheme(.dark)
        .alert("卖出鱼篓里的所有鱼？", isPresented: $confirmsSale) {
            Button("取消", role: .cancel) {}
            Button("全部卖出") { state.sellAll() }
        } message: {
            Text("卖出 \(state.count) 条鱼，获得 \(state.basketValue.formatted()) 渔币。")
        }
    }

    private var navigation: some View {
        HStack(spacing: 8) {
            Picker("钓鱼小屋页面", selection: $section) {
                ForEach(Section.allCases, id: \.self) { tab in
                    Label(tab.title, systemImage: tab.symbol).tag(tab)
                }
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 225)

            Spacer(minLength: 0)
            Label("\(state.coins.formatted()) 渔币", systemImage: "circle.hexagongrid.fill")
                .font(.system(.callout, design: .monospaced, weight: .semibold))
                .foregroundStyle(FishingPalette.gold)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 10)
                .frame(minHeight: 26)
                .background(FishingPalette.gold.opacity(0.10), in: Capsule())
                .help("售卖鱼获获得渔币")
        }
    }

    private var header: some View {
        Color.clear
            .frame(height: 86)
            .background(alignment: .trailing) {
                GeometryReader { proxy in
                    Image(section.image)
                        .resizable()
                        .interpolation(.none)
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .trailing)
                        .clipped()
                }
                .overlay {
                    LinearGradient(colors: [FishingPalette.background.opacity(0.96), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                }
            }
            .overlay(alignment: .leading) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(section.header).font(.system(size: 25, weight: .semibold, design: .serif))
                        .accessibilityAddTraits(.isHeader)
                    Group {
                        switch section {
                        case .basket: Text("\(state.count) 条鱼在篓中")
                        case .book: Text("已发现 \(state.discovered) / \(CabinFish.allCases.count) 种")
                        case .shop: Text("已装备 \(state.shop.equippedRod.name) · \(state.shop.equippedBait.name)")
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(FishingPalette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: 310, alignment: .leading)
            }
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9).strokeBorder(FishingPalette.border)
                    .allowsHitTesting(false)
            }
    }

    private var basket: some View {
        VStack(spacing: 8) {
            if state.inventory.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "basket").font(.system(size: 27, weight: .light))
                        .foregroundStyle(FishingPalette.teal)
                    Text("鱼篓还是空的").font(.headline)
                    Text("小屋钓到的鱼会自动放进来。").font(.callout).foregroundStyle(FishingPalette.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(FishingPanelSurface())
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(state.inventory, id: \.self) { fish in
                            HStack(spacing: 10) {
                                specimen(fish.species, discovered: true)
                                    .frame(width: 67, height: 40)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(fish.species.name).fontWeight(.semibold)
                                        rarity(fish.species)
                                    }
                                    Text("\(fish.lengthLabel) · \(state.quantity(fish)) 条")
                                        .font(.caption).foregroundStyle(FishingPalette.muted)
                                }
                                Spacer(minLength: 5)
                                Button {
                                    state.sellOne(fish)
                                } label: {
                                    Text("卖 1 条 · \(fish.price.formatted())")
                                }
                                .buttonStyle(FishingActionStyle())
                                .disabled(state.storageIssue)
                            }
                            .padding(7)
                            .modifier(FishingPanelSurface())
                        }
                    }
                }
            }
            HStack {
                Text("鱼获总值 \(state.basketValue.formatted()) 渔币")
                    .font(.callout).foregroundStyle(FishingPalette.gold)
                Spacer()
                Button("全部卖出") { confirmsSale = true }
                    .buttonStyle(FishingActionStyle(prominent: true))
                    .disabled(state.count == 0 || state.storageIssue)
            }
            .padding(8)
            .modifier(FishingPanelSurface())
        }
    }

    private var book: some View {
        let entries = CabinFish.allCases.filter { $0.inSecondVolume == readsSecondVolume }
        let discovered = entries.count { state.catchCount(for: $0) > 0 }
        let unlocked = !readsSecondVolume || state.shop.hasSecondVolume
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("图鉴分册", selection: $readsSecondVolume) {
                    Text("上册").tag(false)
                    Text("下册").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 132)
                Spacer()
                if unlocked {
                    ProgressView(value: Double(discovered), total: Double(entries.count))
                        .tint(FishingPalette.teal)
                        .frame(width: 70)
                        .accessibilityLabel("本册收集进度")
                    Text("\(discovered) / \(entries.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(FishingPalette.teal)
                }
            }
            if unlocked {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 176), spacing: 8)], spacing: 8) {
                        ForEach(entries) { species in bookCard(species) }
                    }
                }
            } else {
                FishingVolumeOffer(state: state)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func bookCard(_ species: CabinFish) -> some View {
        let count = state.catchCount(for: species)
        let concealed = state.isConcealed(species)
        return VStack(alignment: .leading, spacing: 6) {
            if concealed {
                Image(systemName: "questionmark")
                    .font(.system(size: 20, weight: .medium, design: .serif))
                    .foregroundStyle(FishingPalette.muted)
                    .frame(maxWidth: .infinity, minHeight: 59)
                    .background(FishingPalette.background, in: RoundedRectangle(cornerRadius: 5))
                    .accessibilityHidden(true)
                Text("未知鱼种").font(.callout.weight(.semibold))
                Text("首次钓到后揭晓").font(.caption).foregroundStyle(FishingPalette.muted)
            } else {
                specimen(species, discovered: count > 0)
                    .frame(height: 59)
                HStack(spacing: 5) {
                    Text(species.name).font(.callout.weight(.semibold))
                    Spacer(minLength: 2)
                    rarity(species)
                }
                Text("体长 \(species.lengths.lowerBound)–\(species.lengths.upperBound) cm")
                    .font(.caption).foregroundStyle(FishingPalette.muted)
            }
            HStack {
                Text(count > 0 ? "钓到 \(count) 条" : "未发现")
                Spacer(minLength: 3)
                if let best = state.longest(for: species) {
                    Text("最长 \(best) cm").foregroundStyle(FishingPalette.teal)
                } else if count > 0 {
                    Text("最长未测量")
                }
            }
            .font(.caption)
            .foregroundStyle(FishingPalette.muted)
        }
        .padding(8)
        .modifier(FishingPanelSurface(accent: count > 0 ? species.rarity.tint.opacity(0.38) : FishingPalette.border))
        .accessibilityElement(children: .combine)
    }

    private func specimen(_ species: CabinFish, discovered: Bool) -> some View {
        FishPortrait(species: species)
            .frame(maxWidth: 89)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .opacity(discovered ? 1 : 0.42)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 5).fill(FishingPalette.background)
                RoundedRectangle(cornerRadius: 5).fill(species.rarity.tint.opacity(discovered ? 0.13 : 0.06))
            }
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(species.rarity.tint.opacity(0.20)) }
    }

    private func rarity(_ species: CabinFish) -> some View {
        Text(species.rarity.rawValue)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(species.rarity.tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(species.rarity.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
    }
}
