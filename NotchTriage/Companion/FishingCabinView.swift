import AppKit
import SwiftUI

struct FishingCabinView: View {
    static let toolbarHeight: CGFloat = 30
    @ObservedObject var store: CompanionStore
    @ObservedObject var state: FishingCabinState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onResize: () -> Void
    let onDrag: (NSEvent) -> Void

    private let cream = FishingPalette.cream

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Image("FishingCabinScene").resizable().interpolation(.none)
                TimelineView(.animation(minimumInterval: state.miniature ? 1.0 / 15 : 1.0 / 24,
                                        paused: reduceMotion || !state.active)) { _ in
                    let now = ProcessInfo.processInfo.systemUptime
                    FishingAnimation(
                        companion: store.companion, phase: state.phase, fish: state.hookedFish,
                        progress: reduceMotion ? 0.65 : state.progress(at: now),
                        clock: reduceMotion ? 0 : now, reduced: reduceMotion, width: state.width)
                }
                if state.phase == .landed, let fish = state.hookedFish {
                    HStack(spacing: 4) {
                        FishPortrait(species: fish.species)
                            .frame(width: state.miniature ? 17 : 23, height: state.miniature ? 12 : 17)
                        Text(fish.species.name).fontWeight(.semibold)
                        Text(fish.lengthLabel).foregroundStyle(cream.opacity(0.75))
                    }
                    .font(.system(size: state.miniature ? 8 : 11))
                    .foregroundStyle(cream)
                    .padding(.horizontal, state.miniature ? 5 : 8)
                    .padding(.vertical, 4)
                    .background(FishingPalette.wood, in: Capsule())
                    .overlay(Capsule().strokeBorder(fish.species.rarity.tint.opacity(0.75)))
                    .position(x: state.width * 0.60, y: state.width * 0.38)
                    .accessibilityLabel("钓到\(fish.species.name)，\(fish.lengthLabel)")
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
                .frame(width: state.miniature ? 19 : 23, height: 25)
                .help("拖动小屋")
                if !state.miniature {
                    Text(state.phase.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(cream.opacity(0.80))
                        .frame(width: 52, alignment: .leading)
                }
                Button {
                    store.openFishBasket?()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "basket.fill").font(.system(size: 9))
                        Text("鱼篓").fontWeight(.semibold)
                        Text(state.count > 99 ? "99+" : String(state.count)).monospacedDigit()
                    }
                    .font(.system(size: 10))
                    .padding(.horizontal, 4)
                    .frame(height: 22)
                    .background(cream.opacity(0.13), in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).fixedSize()
                .help("打开鱼篓和图鉴")
                .accessibilityLabel("打开鱼篓和图鉴，\(state.count) 条鱼")

                control(state.miniature ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
                        title: state.miniature ? "放大小屋" : "缩成迷你小屋", action: onResize)
                control("xmark", title: "隐藏钓鱼小屋") { store.setFishingCabinHidden(true) }
            }
            .foregroundStyle(cream)
            .padding(.horizontal, state.miniature ? 3 : 4)
            .frame(height: Self.toolbarHeight - 3)
            .background(FishingPalette.wood, in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(cream.opacity(0.37)).allowsHitTesting(false)
            }
            .padding(.bottom, 3)
        }
        .frame(width: state.width, height: state.width + Self.toolbarHeight)
    }

    private func control(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: state.miniature ? 18 : 20, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}

struct FishingAnimation: View {
    let companion: CabinCompanion
    let phase: FishingPhase
    let fish: FishSize?
    let progress: Double
    let clock: TimeInterval
    let reduced: Bool
    let width: CGFloat

    private let cream = FishingPalette.cream

    var body: some View {
        let scene = motion
        let sprite = CompanionArtwork.sprite(family: companion.family, form: companion.form, pose: scene.pose)
        ZStack {
            Image(nsImage: sprite).resizable().interpolation(.none)
                .frame(width: width * 0.24, height: width * 0.24)
                .rotationEffect(.degrees(reduced ? 0 : scene.lean), anchor: .bottom)
                .position(x: width * 0.62, y: width * 0.55 + scene.lift)
            Canvas { context, _ in
                drawWater(in: context, splash: scene.splash)
                drawBasket(in: context)
                drawTackle(in: context, motion: scene)
            }
            if let fish, phase == .reeling || phase == .landed && progress < 0.23 {
                FishPortrait(species: fish.species)
                    .frame(width: width * 0.13, height: width * 0.085)
                    .scaleEffect(fishScale(fish))
                    .rotationEffect(.degrees(reduced ? 0 : -28 + sin(progress * 18) * 24))
                    .position(x: scene.hook.x, y: scene.hook.y + width * 0.028)
            }
        }
        .accessibilityHidden(true)
    }

    private struct Motion {
        let tip: CGPoint
        let hook: CGPoint
        var lean: Double = 0
        var lift: Double = 0
        var splash: Double = 0
        var pose: CompanionPose = .idle
        var lineVisible = true
    }

    private func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * width, y: y * width) }
    private func mix(_ from: Double, _ to: Double, _ t: Double) -> Double { from + (to - from) * t }

    private func fishScale(_ fish: FishSize) -> Double {
        guard let length = fish.length else { return 1 }
        let range = fish.species.lengths
        return 0.84 + 0.30 * Double(length - range.lowerBound) / Double(range.upperBound - range.lowerBound)
    }

    private var motion: Motion {
        let t = progress
        let bob = reduced ? 0 : sin(clock * 4) * 0.005
        switch phase {
        case .casting:
            let reach = min(1, t * 1.7)
            return Motion(tip: point(mix(0.55, 0.77, reach), 0.54 - sin(t * .pi) * 0.19),
                          hook: point(mix(0.56, 0.80, t), mix(0.56, 0.75, t) - sin(t * .pi) * 0.29),
                          lean: mix(-15, 12, reach), lift: -sin(t * .pi) * width * 0.026,
                          splash: max(0, (t - 0.75) * 4), pose: .stretch)
        case .waiting:
            return Motion(tip: point(0.76, 0.54 + bob * 0.6), hook: point(0.80, 0.75 + bob),
                          lift: bob * width * 0.35)
        case .biting:
            let tug = reduced ? 1 : abs(sin(t * .pi * 4))
            return Motion(tip: point(0.77 + tug * 0.035, 0.54 + tug * 0.09),
                          hook: point(0.80 + tug * 0.035, 0.75 + tug * 0.035),
                          lean: 18 * tug, lift: -width * tug * 0.011, splash: tug, pose: .stretch)
        case .reeling:
            return Motion(tip: point(mix(0.79, 0.59, t), mix(0.60, 0.39, t)),
                          hook: point(mix(0.83, 0.59, t), mix(0.78, 0.52, t) - sin(t * .pi) * 0.21),
                          lean: mix(14, -18, t), lift: -width * sin(t * .pi) * 0.044,
                          splash: max(0, 0.9 - t * 2), pose: .stretch)
        case .landed:
            let jump = reduced ? 0 : sin(min(1, t * 4) * .pi)
            let drop = min(1, t * 4.4)
            return Motion(tip: point(0.72, 0.49), hook: point(mix(0.59, 0.545, drop), mix(0.52, 0.625, drop)),
                          lean: 6 * jump, lift: -width * jump * 0.04,
                          pose: t < 0.7 ? .wave : .idle, lineVisible: false)
        }
    }

    private func drawBasket(in context: GraphicsContext) {
        let origin = point(0.518, 0.642)
        let unit = width / 145
        func tile(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ tint: Color) {
            let pixel = CGRect(x: origin.x + x * unit, y: origin.y + y * unit, width: w * unit, height: h * unit)
            context.fill(Path(pixel), with: .color(tint))
        }
        let outline = Color(red: 0.36, green: 0.20, blue: 0.17)
        tile(1, 1, 7, 4, outline)
        tile(0, 0, 9, 2, outline)
        tile(2, 2, 5, 2, Color(red: 0.77, green: 0.49, blue: 0.29))
        tile(1, 0, 7, 1, Color(red: 0.93, green: 0.73, blue: 0.44))
        tile(3, 2, 1, 2, outline.opacity(0.5))
        tile(5, 2, 1, 2, outline.opacity(0.5))
    }

    private func drawWater(in context: GraphicsContext, splash: Double) {
        let surface = point(0.81, 0.75)
        let pulse = reduced ? 0.35 : (sin(clock * 3.5) + 1) / 2
        for ring in 0..<(splash > 0.1 ? 2 : 1) {
            let radius = width * (0.02 + pulse * 0.014 + splash * 0.05 + Double(ring) * 0.02)
            let ripple = CGRect(x: surface.x - radius, y: surface.y - radius * 0.25,
                               width: radius * 2, height: radius * 0.5)
            context.stroke(Path(ellipseIn: ripple), with: .color(cream.opacity(0.28 + splash * 0.44)),
                           lineWidth: max(0.8, width / 200))
        }
        if splash > 0.1 {
            for (index, offset) in [-0.055, -0.026, 0.022, 0.052].enumerated() {
                let drop = point(0.81 + offset * splash,
                                 0.75 - splash * (index.isMultiple(of: 2) ? 0.045 : 0.075))
                let pixel = max(1.5, width / 120)
                context.fill(Path(CGRect(x: drop.x, y: drop.y, width: pixel, height: 2 * pixel)),
                             with: .color(Color(red: 0.72, green: 0.96, blue: 0.91)))
            }
        }
    }

    private func drawTackle(in context: GraphicsContext, motion: Motion) {
        let hand = point(0.665, 0.61)
        let grip = CGPoint(x: hand.x, y: hand.y + motion.lift)
        var rod = Path()
        rod.move(to: grip)
        rod.addQuadCurve(to: motion.tip, control: CGPoint(x: (grip.x + motion.tip.x) / 2 + width * 0.01,
                                                          y: motion.tip.y - width * 0.016))
        context.stroke(rod, with: .color(Color(red: 0.27, green: 0.14, blue: 0.15)),
                       style: StrokeStyle(lineWidth: max(1.7, width / 104), lineCap: .round))
        context.stroke(rod, with: .color(Color(red: 0.93, green: 0.69, blue: 0.45)),
                       style: StrokeStyle(lineWidth: max(0.7, width / 280), lineCap: .round))
        if motion.lineVisible {
            var line = Path()
            line.move(to: motion.tip)
            line.addLine(to: motion.hook)
            context.stroke(line, with: .color(cream.opacity(0.9)), lineWidth: max(0.7, width / 320))
        }
        if phase == .casting || phase == .waiting || phase == .biting {
            let pixel = max(1.6, width / 94)
            let hook = motion.hook
            context.fill(Path(CGRect(x: hook.x - pixel, y: hook.y - 2 * pixel, width: 2 * pixel, height: pixel)),
                         with: .color(cream))
            context.fill(Path(CGRect(x: hook.x - pixel, y: hook.y - pixel, width: 2 * pixel, height: pixel)),
                         with: .color(Color(red: 1, green: 0.39, blue: 0.43)))
        }
    }
}
