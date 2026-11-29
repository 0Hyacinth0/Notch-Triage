import SwiftUI

struct LyricsInterludeView: View {
    var appearance: LyricsAppearance
    var viewport: CGFloat
    var centerY: CGFloat
    var progress: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { context, size in
            let gap = appearance.sideEffectGap
            let width = min(appearance.sideEffectWidth, size.width / 2 - viewport / 2 - gap - 4)
            guard width >= 10 else { return }
            let position = reduceMotion ? 0.75 : progress * progress * (3 - 2 * progress)
            let fade = reduceMotion ? 0.85 : min(1, progress * 9, (1 - progress) * 12)
            let opacity = appearance.sideOpacity * (0.64 + 0.32 * position) * fade
            let length = width * (0.70 + 0.24 * position)
            let height = min(13, width * 0.24, appearance.font.pointSize * 0.37) * (1.06 - 0.27 * position)
            for direction in [-1.0, 1.0] {
                let edge = size.width / 2 + direction * (viewport / 2 + gap)
                let tip = edge + direction * width * 0.27 * (1 - position)
                LyricsCueArtwork(
                    tip: CGPoint(x: tip, y: centerY), direction: direction,
                    length: length, height: height, opacity: opacity, appearance: appearance
                ).draw(in: context, phase: position)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Soft light and small particles share a stable seed per side. Their positions
/// change continuously with the cue or audio level, without per-frame randomness.
private struct LyricsCueArtwork {
    let tip: CGPoint
    let direction: CGFloat
    let length: CGFloat
    let height: CGFloat
    let opacity: Double
    let appearance: LyricsAppearance

    private var primary: Color { appearance.highlight.color }
    private var tail: Color { appearance.endColor.color }
    private var seed: Double { direction < 0 ? 0.65 : 2.9 }

    func draw(in context: GraphicsContext, phase: Double) {
        let drift = sin(phase * 3.8 + seed)
        switch appearance.resolvedCueStyle {
        case .blade: drawFlame(in: context, phase: phase, drift: drift)
        case .orbit: drawMist(in: context, phase: phase, drift: drift)
        case .prism: drawSparks(in: context, phase: phase, drift: drift)
        case .comet: drawEmbers(in: context, phase: phase, drift: drift)
        }
    }

    private func drawFlame(in context: GraphicsContext, phase: Double, drift: Double) {
        for index in (0..<11).reversed() {
            let t = (Double(index) + scatter(index, channel: 0) * 0.48) / 10.9
            let crest = sin(t * 4.8 + seed + phase * 1.6)
            let x = 0.09 + t * 0.84
            let y = crest * (0.23 + 0.40 * t) + drift * 0.12
            let intensity = 0.75 * pow(1 - t, 0.63) + 0.10
            let color = index % 3 == 2 ? tail : primary
            stamp(in: context, at: (x, y), radius: (0.14 + t * 0.07, 0.14 + t * 0.30),
                  tilt: 12 - 31 * crest, color: color, intensity: intensity, soft: true)
            if index < 7 {
                stamp(in: context, at: (x + 0.034, y - 0.045), radius: (0.105, 0.09 + 0.05 * t),
                      tilt: 12 - 24 * crest, color: index < 2 ? .white : color,
                      intensity: intensity * 0.77, soft: false)
            }
        }
        stamp(in: context, at: (0.60, -0.32 + drift * 0.32), radius: (0.39, 0.58),
              tilt: -12, color: tail, intensity: 0.39 * appearance.glow, soft: true)
    }

    private func drawMist(in context: GraphicsContext, phase: Double, drift: Double) {
        for index in 0..<13 {
            let spread = scatter(index, channel: 1)
            let vertical = scatter(index, channel: 2) - 0.5
            let turn = seed + Double(index) * 0.92 + phase * 1.9
            let x = 0.19 + 0.66 * spread + 0.075 * cos(turn)
            let y = vertical * (1.40 - phase * 0.33) + cos(turn) * 0.18 + drift * spread * 0.10
            let opacity = (0.14 + scatter(index, channel: 3) * 0.32) * (0.72 + appearance.glow * 0.28)
            stamp(in: context, at: (x, y),
                  radius: (0.18 + 0.17 * scatter(index, channel: 0), 0.26 + spread * 0.36),
                  tilt: sin(turn) * 29, color: index % 3 == 0 ? primary : tail,
                  intensity: opacity, soft: true)
        }
        stamp(in: context, at: (0.35 - 0.05 * phase, 0.08 + drift * 0.16), radius: (0.23, 0.24),
              tilt: 17 * drift, color: primary, intensity: 0.56, soft: true)
    }

    private func drawSparks(in context: GraphicsContext, phase: Double, drift: Double) {
        stamp(in: context, at: (0.43, -0.08 + drift * 0.10), radius: (0.44, 0.56),
              tilt: -17, color: tail, intensity: 0.30 * appearance.glow, soft: true)
        for index in 0..<25 {
            let scatterX = scatter(index, channel: 0)
            let scatterY = scatter(index, channel: 1) - 0.5
            let turn = seed + Double(index) * 1.9 + phase * 2.1
            let size = pow(scatter(index, channel: 2), 2)
            let x = 0.14 + scatterX * (0.83 - phase * 0.13) + cos(turn) * 0.025
            let y = scatterY * (1.65 - phase * 0.37) + sin(turn) * 0.15
            let color = index % 7 == 0 ? Color.white : (index % 3 == 0 ? tail : primary)
            let intensity = (0.29 + size * 0.69) * (1 - 0.40 * scatterX)
            stamp(in: context, at: (x, y), radius: (0.017 + size * 0.080, 0.072 + size * 0.135),
                  tilt: 21 + sin(turn) * 35, color: color, intensity: intensity, soft: false)
        }
    }

    private func drawEmbers(in context: GraphicsContext, phase: Double, drift: Double) {
        stamp(in: context, at: (0.54, -0.21 - phase * 0.23), radius: (0.46, 0.78),
              tilt: -19, color: tail, intensity: 0.20 + appearance.glow * 0.19, soft: true)
        stamp(in: context, at: (0.28, 0.21 - phase * 0.20), radius: (0.25, 0.38),
              tilt: 13, color: primary, intensity: 0.55 - phase * 0.17, soft: true)
        for index in 0..<18 {
            let age = scatter(index, channel: 1)
            let grain = scatter(index, channel: 3)
            let turn = seed + age * 4.2 + phase * 3.1
            let x = 0.21 + age * 0.61 + (scatter(index, channel: 0) - 0.5) * 0.21 + cos(turn) * 0.041
            let y = 0.48 - age * 1.12 + (scatter(index, channel: 2) - 0.5) * (0.49 + age * 0.21)
                - phase * 0.26 + sin(turn) * 0.13 + drift * 0.08
            let color: Color = index % 6 == 0 ? .white : (age < 0.44 ? primary : tail)
            stamp(in: context, at: (x, y), radius: (0.028 + grain * 0.046, 0.059 + grain * 0.113),
                  tilt: -35 + grain * 22, color: color, intensity: (0.47 + grain * 0.48) * (1 - age * 0.61), soft: false)
        }
    }

    private func stamp(
        in context: GraphicsContext,
        at position: (x: Double, y: Double),
        radius: (x: Double, y: Double),
        tilt: Double,
        color: Color,
        intensity: Double,
        soft: Bool
    ) {
        let span = direction < 0 ? length : length * 0.92
        let offset = direction < 0 ? -0.09 : 0.13
        var brush = context
        brush.translateBy(x: tip.x + direction * span * position.x,
                          y: tip.y + height * (position.y + offset))
        brush.rotate(by: .degrees(tilt * direction))
        brush.scaleBy(x: max(0.6, span * radius.x), y: max(0.5, height * radius.y))
        let strength = max(0, min(1, opacity * intensity))
        let gradient = Gradient(stops: [
            .init(color: color.opacity(strength), location: 0),
            .init(color: color.opacity(strength * (soft ? 0.27 : 0.74)), location: 0.39),
            .init(color: color.opacity(strength * (soft ? 0.04 : 0.12)), location: 0.74),
            .init(color: color.opacity(0), location: 1)
        ])
        brush.fill(Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)), with: .radialGradient(
            gradient, center: .zero, startRadius: 0, endRadius: 1
        ))
    }

    private func scatter(_ index: Int, channel: Int) -> Double {
        let value = sin(Double(index + 1) * 127.1 + Double(channel) * 311.7 + seed * 47.3) * 43_758.5453
        return value - floor(value)
    }
}

struct LyricsOrnamentsView: View {
    var appearance: LyricsAppearance
    var viewport: CGFloat
    var centerY: CGFloat
    var spectrum: LyricsSpectrum?
    var demonstration: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Group {
            if let spectrum, !demonstration {
                LiveLyricsOrnaments(appearance: appearance, viewport: viewport, centerY: centerY, spectrum: spectrum, reduceMotion: reduceMotion)
            } else {
                LyricsOrnamentCanvas(appearance: appearance, viewport: viewport, centerY: centerY, frame: .silent, demonstration: demonstration, reduceMotion: reduceMotion)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
private struct LiveLyricsOrnaments: View {
    var appearance: LyricsAppearance
    var viewport: CGFloat
    var centerY: CGFloat
    @ObservedObject var spectrum: LyricsSpectrum
    var reduceMotion: Bool
    var body: some View {
        LyricsOrnamentCanvas(appearance: appearance, viewport: viewport, centerY: centerY, frame: spectrum.frame, demonstration: false, reduceMotion: reduceMotion)
    }
}
private struct LyricsOrnamentCanvas: View {
    var appearance: LyricsAppearance
    var viewport: CGFloat
    var centerY: CGFloat
    var frame: LyricsSpectrumFrame
    var demonstration: Bool
    var reduceMotion: Bool
    var body: some View {
        let silent = !demonstration && frame.bands.allSatisfy { $0 < 0.001 }
            && frame.previous.allSatisfy { $0 < 0.001 }
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion || silent)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let levels = levels(at: time).map { min(1, $0 * appearance.sideSensitivity) }
            Canvas { context, size in
                let gap = appearance.sideEffectGap
                let width = min(appearance.sideEffectWidth, size.width / 2 - viewport / 2 - gap - 4)
                let height = appearance.sideEffectHeight
                let energy = levels.reduce(0, +) / Double(levels.count)
                guard width >= 10, energy > 0.005 else { return }
                for side in 0..<2 {
                    let edge = size.width / 2 + (side == 0 ? -1 : 1) * (viewport / 2 + gap)
                    let origin = side == 0 ? edge - width : edge
                    let rect = CGRect(x: origin, y: centerY - height / 2, width: width, height: height)
                    let colors = side == 0 ? [appearance.endColor.color, appearance.highlight.color] : [appearance.highlight.color, appearance.endColor.color]
                    let gradient = GraphicsContext.Shading.linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: rect.minX, y: rect.midY), endPoint: CGPoint(x: rect.maxX, y: rect.midY))
                    switch appearance.ornament {
                    case .pulse:
                        let response = sqrt(energy)
                        let length = width * (0.48 + response * 0.50)
                        let height = min(13, width * 0.24, appearance.font.pointSize * 0.37) * (0.55 + response * 0.45)
                        LyricsCueArtwork(
                            tip: CGPoint(x: edge, y: centerY), direction: side == 0 ? -1 : 1,
                            length: length, height: height,
                            opacity: min(0.94, 0.22 + response * 0.75), appearance: appearance
                        ).draw(in: context, phase: response)
                    case .spectrum:
                        let pitch = width / Double(levels.count)
                        for i in levels.indices {
                            let index = side == 0 ? levels.count - 1 - i : i
                            let amplitude = levels[index]
                            let h = max(2, height * amplitude)
                            let path = Path(roundedRect: CGRect(x: rect.minX + (Double(i) + 0.5) * pitch - max(1.5, pitch * 0.36) / 2, y: rect.midY - h / 2, width: max(1.5, pitch * 0.36), height: h), cornerRadius: pitch / 2)
                            fill(path, context: context, gradient: gradient, activation: amplitude)
                        }
                    case .waveform:
                        for trace in 0..<3 {
                            var path = Path()
                            for step in 0...80 {
                                let u = Double(step) / 80
                                let position = (side == 0 ? 1 - u : u) * Double(levels.count - 1)
                                let index = min(levels.count - 1, Int(position))
                                let next = min(levels.count - 1, index + 1)
                                let blend = position - Double(index)
                                let smooth = blend * blend * (3 - 2 * blend)
                                let amplitude = levels[index] + (levels[next] - levels[index]) * smooth
                                let envelope = sin(u * .pi)
                                let phase = reduceMotion || energy < 0.005 ? 0 : time * (1.5 + energy * 2)
                                let displacement = sin(u * .pi * 4 - phase + Double(trace) * 0.65) * amplitude * height * 0.42 * envelope
                                let point = CGPoint(x: rect.minX + width * u, y: rect.midY + displacement)
                                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                            }
                            stroke(path, context: context, gradient: gradient, width: trace == 0 ? 1.8 : 1, opacity: trace == 0 ? 0.9 : 0.35, activation: energy)
                        }
                    case .ripple:
                        for ring in 0..<4 {
                            let phase = (time * 0.55 + Double(ring) / 4).truncatingRemainder(dividingBy: 1)
                            let scale = 0.16 + phase * 0.84
                            let waveHeight = height * scale * (0.35 + energy * 0.65)
                            let waveWidth = width * scale
                            let path = Path(ellipseIn: CGRect(x: rect.midX - waveWidth / 2, y: rect.midY - waveHeight / 2, width: waveWidth, height: waveHeight))
                            stroke(path, context: context, gradient: gradient, width: 1.1 + energy, opacity: (1 - phase) * (0.3 + energy * 0.7), activation: energy)
                        }
                    }
                }
            }
            .opacity(appearance.sideOpacity)
        }
    }
    private func levels(at time: Double) -> [Double] {
        if reduceMotion { return [Double](repeating: 0, count: 14) }
        if !demonstration { return frame.interpolated(at: ProcessInfo.processInfo.systemUptime) }
        return (0..<14).map { index -> Double in
            let band = Double(index)
            let slow = 0.4 * sin(time * 2.4 + band * 0.52)
            let fast = 0.16 * sin(time * 4.1 - band * 0.3)
            return max(0, 0.22 + slow + fast)
        }
    }
    private func fill(_ path: Path, context: GraphicsContext, gradient: GraphicsContext.Shading, activation: Double) {
        var glow = context
        glow.opacity = appearance.glow * activation * 0.7
        glow.addFilter(.blur(radius: 4))
        glow.drawLayer { $0.fill(path, with: gradient) }
        var core = context; core.opacity = 0.18 + activation * 0.82
        core.fill(path, with: gradient)
    }
    private func stroke(_ path: Path, context: GraphicsContext, gradient: GraphicsContext.Shading, width: Double, opacity: Double, activation: Double) {
        var glow = context; glow.opacity = appearance.glow * activation * opacity * 0.6
        glow.addFilter(.blur(radius: 4))
        glow.drawLayer { $0.stroke(path, with: gradient, style: StrokeStyle(lineWidth: width + 1, lineCap: .round)) }
        var core = context; core.opacity = opacity
        core.stroke(path, with: gradient, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
}
