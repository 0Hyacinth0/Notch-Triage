import AppKit
import SwiftUI

private enum CabinFish: String, CaseIterable, Identifiable {
    case minnow, perch, carp, koi, moonfish

    var id: String { rawValue }
    var name: String {
        switch self {
        case .minnow: "小银鱼"
        case .perch: "青纹鲈"
        case .carp: "红尾鲤"
        case .koi: "樱花锦鲤"
        case .moonfish: "月光鱼"
        }
    }
    var color: Color {
        switch self {
        case .minnow: Color(red: 0.74, green: 0.87, blue: 0.89)
        case .perch: Color(red: 0.63, green: 0.80, blue: 0.68)
        case .carp: Color(red: 0.96, green: 0.63, blue: 0.45)
        case .koi: Color(red: 1.00, green: 0.67, blue: 0.76)
        case .moonfish: Color(red: 0.79, green: 0.71, blue: 0.99)
        }
    }

    static func catchFish() -> Self {
        switch Int.random(in: 0..<100) {
        case 0..<44: .minnow
        case 44..<70: .perch
        case 70..<88: .carp
        case 88..<98: .koi
        default: .moonfish
        }
    }
}

@MainActor final class FishingCabinState: ObservableObject {
    private static let miniatureKey = "NotchTriage.Fishing.miniature"
    private static let basketKey = "NotchTriage.Fishing.basket"

    @Published var miniature: Bool {
        didSet { defaults.set(miniature, forKey: Self.miniatureKey) }
    }
    @Published private(set) var basket: [String: Int]
    @Published private(set) var active = false
    @Published private(set) var bite = false
    @Published fileprivate private(set) var recentFish: CabinFish?

    private let defaults: UserDefaults
    private var nextCatch: TimeInterval?
    private var celebrateUntil: TimeInterval = 0
    private var remaining: TimeInterval?

    var count: Int { basket.values.reduce(0, +) }
    var width: CGFloat { miniature ? 136 : 302 }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        miniature = defaults.bool(forKey: Self.miniatureKey)
        basket = defaults.dictionary(forKey: Self.basketKey) as? [String: Int] ?? [:]
    }

    func update(now: TimeInterval) {
        if !active { active = true }
        let deadline = nextCatch ?? now + (remaining ?? Double.random(in: 12...18))
        nextCatch = deadline
        if now >= deadline {
            let fish = CabinFish.catchFish()
            basket[fish.rawValue, default: 0] += 1
            defaults.set(basket, forKey: Self.basketKey)
            recentFish = fish
            celebrateUntil = now + 3.5
            nextCatch = now + Double.random(in: 26...46)
        } else if recentFish != nil, now >= celebrateUntil {
            recentFish = nil
        }
        let biting = now >= deadline - 2 && now < deadline
        if bite != biting { bite = biting }
    }

    func suspend(now: TimeInterval) {
        guard active else { return }
        active = false
        bite = false
        recentFish = nil
        remaining = nextCatch.map { max(0, $0 - now) }
        nextCatch = nil
    }
}

@MainActor final class FishingCabinController: NSObject {
    private struct Placement: Codable {
        var displayID: UInt32
        var x: CGFloat
        var y: CGFloat

        func origin(in frame: CGRect, panelSize: CGSize) -> CGPoint {
            CGPoint(
                x: frame.minX + x * max(0, frame.width - panelSize.width),
                y: frame.minY + y * max(0, frame.height - panelSize.height))
        }
    }
    private static let placementKey = "NotchTriage.Fishing.placement"
    private let panel = NSPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
    private let state = FishingCabinState()
    private var placement: Placement?
    private var lastVisibleFrame: CGRect?
    private var dragOffset: CGPoint?

    init(store: CompanionStore) {
        if let data = UserDefaults.standard.data(forKey: Self.placementKey) {
            placement = try? JSONDecoder().decode(Placement.self, from: data)
        }
        super.init()
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let host = FishingCabinHostingView(rootView: FishingCabinView(
            store: store, state: state,
            onResize: { [weak self] in self?.resize() },
            onDrag: { [weak self] event in self?.drag(with: event) }))
        host.sizingOptions = []
        panel.contentView = host
        panel.setAccessibilityLabel("钓鱼小屋")
    }

    var display: NSScreen? {
        guard let placement else { return nil }
        return NSScreen.screens.first { displayID(for: $0) == placement.displayID }
    }

    private func displayID(for screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private func visibleFrame(for screen: NSScreen) -> CGRect {
        screen.visibleFrame.insetBy(dx: 4, dy: 4)
    }

    private var size: CGSize { CGSize(width: state.width, height: state.width + FishingCabinView.toolbarHeight) }

    func show(on screen: NSScreen) {
        let frame = visibleFrame(for: screen)
        if dragOffset == nil && (!panel.isVisible || lastVisibleFrame != frame) {
            let position = display == nil
                ? Placement(displayID: 0, x: 0.97, y: 0.08)
                : placement
            panel.setFrame(CGRect(origin: position?.origin(in: frame, panelSize: size) ?? frame.origin, size: size),
                           display: true)
            lastVisibleFrame = frame
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
        state.update(now: ProcessInfo.processInfo.systemUptime)
    }

    func hide() {
        if panel.isVisible { panel.orderOut(nil) }
        dragOffset = nil
        state.suspend(now: ProcessInfo.processInfo.systemUptime)
    }

    private func resize() {
        state.miniature.toggle()
        guard let screen = panel.screen else { return }
        let current = panel.frame
        let origin = CGPoint(x: current.midX - size.width / 2, y: current.minY)
        place(origin, on: screen)
    }

    private func drag(with event: NSEvent) {
        let pointer = panel.convertPoint(toScreen: event.locationInWindow)
        switch event.type {
        case .leftMouseDown:
            let origin = panel.frame.origin
            dragOffset = CGPoint(x: pointer.x - origin.x, y: pointer.y - origin.y)
        case .leftMouseDragged:
            guard let offset = dragOffset else { return }
            panel.setFrameOrigin(CGPoint(x: pointer.x - offset.x, y: pointer.y - offset.y))
        case .leftMouseUp:
            guard let offset = dragOffset else { return }
            dragOffset = nil
            let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? panel.screen
            guard let screen else { return }
            place(CGPoint(x: pointer.x - offset.x, y: pointer.y - offset.y), on: screen)
        default: break
        }
    }

    private func place(_ origin: CGPoint, on screen: NSScreen) {
        let frame = visibleFrame(for: screen)
        let spaceX = max(0, frame.width - size.width)
        let spaceY = max(0, frame.height - size.height)
        let offsetX = min(spaceX, max(0, origin.x - frame.minX))
        let offsetY = min(spaceY, max(0, origin.y - frame.minY))
        panel.setFrame(CGRect(x: frame.minX + offsetX, y: frame.minY + offsetY,
                              width: size.width, height: size.height), display: true)
        lastVisibleFrame = frame
        guard let id = displayID(for: screen) else { return }
        let position = Placement(displayID: id, x: spaceX > 0 ? offsetX / spaceX : 0,
                                 y: spaceY > 0 ? offsetY / spaceY : 0)
        placement = position
        if let data = try? JSONEncoder().encode(position) {
            UserDefaults.standard.set(data, forKey: Self.placementKey)
        }
    }
}

private final class FishingCabinHostingView: NSHostingView<FishingCabinView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct FishingCabinMenuButton: View {
    @ObservedObject var store: CompanionStore

    var body: some View {
        if store.preferences.enabled, store.usesFishingCabin {
            Button(store.fishingCabinHidden ? "显示钓鱼小屋" : "隐藏钓鱼小屋") {
                store.setFishingCabinHidden(!store.fishingCabinHidden)
            }
            Divider()
        }
    }
}

private struct FishingCabinView: View {
    static let toolbarHeight: CGFloat = 30
    @ObservedObject var store: CompanionStore
    @ObservedObject var state: FishingCabinState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onResize: () -> Void
    let onDrag: (NSEvent) -> Void

    private let cream = Color(red: 1.0, green: 0.92, blue: 0.77)

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Image("FishingCabinScene")
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                TimelineView(.animation(minimumInterval: 1.0 / 10, paused: reduceMotion || !state.active)) { timeline in
                    river(timeline.date)
                }
                if let fish = state.recentFish {
                    Label(fish.name, systemImage: "fish.fill")
                        .font(.system(size: state.miniature ? 9 : 12, weight: .semibold))
                        .foregroundStyle(cream)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.78), in: Capsule())
                        .position(x: state.width * 0.62, y: state.width * 0.42)
                        .accessibilityLabel("钓到\(fish.name)")
                }
            }
            .frame(width: state.width, height: state.width)
            .allowsHitTesting(false)

            HStack(spacing: 3) {
                ZStack {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 11, weight: .semibold))
                    FishingCabinDragArea(onDrag: onDrag)
                }
                .frame(width: 24, height: 25)
                .help("拖动小屋")
                if !state.miniature {
                    Text("钓鱼小屋")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.trailing, 3)
                }
                basket
                control(state.miniature ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
                        title: state.miniature ? "放大小屋" : "缩成迷你小屋", action: onResize)
                control("xmark", title: "隐藏钓鱼小屋") { store.setFishingCabinHidden(true) }
            }
            .foregroundStyle(cream)
            .padding(.horizontal, 5)
            .frame(height: Self.toolbarHeight - 3)
            .background(
                Color(red: 0.21, green: 0.13, blue: 0.16).opacity(0.97),
                in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(cream.opacity(0.37))
                    .allowsHitTesting(false)
            }
            .padding(.bottom, 3)
        }
        .frame(width: state.width, height: state.width + Self.toolbarHeight)
    }

    private var basket: some View {
        Menu {
            let known = CabinFish.allCases.filter { state.basket[$0.rawValue, default: 0] > 0 }
            Text("鱼种 \(known.count) / \(CabinFish.allCases.count)")
            if known.isEmpty {
                Text("鱼篓还是空的")
            } else {
                Divider()
                ForEach(known) { fish in
                    Text("\(fish.name) × \(state.basket[fish.rawValue, default: 0])")
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "fish.fill")
                    .foregroundStyle(state.recentFish?.color ?? cream)
                Text(state.count > 99 ? "99+" : String(state.count))
                    .monospacedDigit()
            }
            .font(.system(size: 10, weight: .semibold))
            .fixedSize()
            .padding(.horizontal, 3)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("鱼篓")
        .accessibilityLabel("鱼篓，\(state.count) 条鱼")
    }

    private func control(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private func river(_ date: Date) -> some View {
        let phase = reduceMotion ? 0 : date.timeIntervalSinceReferenceDate
        let width = state.width
        let pet = store.pet
        let sprite = CompanionArtwork.sprite(
            family: pet?.family ?? 2, form: pet?.form ?? 0,
            pose: state.recentFish == nil ? .idle : .wave)
        return ZStack {
            Image(nsImage: sprite)
                .resizable()
                .interpolation(.none)
                .frame(width: width * 0.23, height: width * 0.23)
                .position(x: width * 0.62, y: width * 0.55)
            Canvas { context, size in
                let w = size.width
                for (index, point) in [CGPoint(x: 0.73, y: 0.84), CGPoint(x: 0.86, y: 0.67)].enumerated() {
                    let wave = (sin(phase * 1.5 + Double(index) * 2) + 1) / 2
                    let glint = CGRect(x: w * point.x, y: w * point.y,
                                       width: w * (0.017 + wave * 0.024), height: max(1, w / 175))
                    context.fill(Path(glint), with: .color(cream.opacity(0.12 + wave * 0.22)))
                }
                let hand = CGPoint(x: w * 0.66, y: w * 0.61)
                let tip = CGPoint(x: w * 0.76, y: w * (state.recentFish == nil ? 0.54 : 0.49))
                let bobber = CGPoint(x: w * 0.80, y: w * (state.bite ? 0.77 : 0.75) + sin(phase * 3) * w * 0.004)
                var rod = Path()
                rod.move(to: hand)
                rod.addQuadCurve(to: tip, control: CGPoint(x: w * 0.73, y: w * 0.52))
                context.stroke(rod, with: .color(Color(red: 0.36, green: 0.20, blue: 0.20)), lineWidth: 2)
                if state.recentFish == nil {
                    var line = Path()
                    line.move(to: tip)
                    line.addLine(to: bobber)
                    context.stroke(line, with: .color(cream.opacity(0.84)), lineWidth: 0.65)
                    let wave = (sin(phase * 2.5) + 1) / 2
                    let radius = w * (0.019 + wave * 0.010)
                    let ripple = CGRect(x: bobber.x - radius, y: bobber.y - radius / 3,
                                       width: 2 * radius, height: 2 * radius / 3)
                    context.stroke(Path(ellipseIn: ripple), with: .color(cream.opacity(0.30 + wave * 0.20)),
                                   lineWidth: state.bite ? 1.4 : 0.7)
                    let pixel = max(1.5, w / 100)
                    context.fill(Path(CGRect(x: bobber.x - pixel, y: bobber.y - pixel * 2,
                                             width: pixel * 2, height: pixel)), with: .color(cream))
                    context.fill(Path(CGRect(x: bobber.x - pixel, y: bobber.y - pixel,
                                             width: pixel * 2, height: pixel)), with: .color(.pink))
                }
            }
        }
    }
}

private struct FishingCabinDragArea: NSViewRepresentable {
    let onDrag: (NSEvent) -> Void

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) { view.onDrag = onDrag }

    final class DragView: NSView {
        var onDrag: ((NSEvent) -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { onDrag?(event) }
        override func mouseDragged(with event: NSEvent) { onDrag?(event) }
        override func mouseUp(with event: NSEvent) { onDrag?(event) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
}
