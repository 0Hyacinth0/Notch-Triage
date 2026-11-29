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
            let opacity = appearance.sideOpacity * 0.65 * fade
            let length = width * (0.68 - 0.4 * position)
            let colors = Gradient(colors: [
                appearance.endColor.color.opacity(0),
                appearance.highlight.color.opacity(opacity * 0.45),
                appearance.highlight.color.opacity(opacity)
            ])
            for direction in [-1.0, 1.0] {
                let edge = size.width / 2 + direction * (viewport / 2 + gap)
                let inner = edge + direction * width * 0.28 * (1 - position)
                let outer = inner + direction * length
                let path = Path(roundedRect: CGRect(x: min(inner, outer), y: centerY - 0.9, width: length, height: 1.8), cornerRadius: 0.9)
                context.fill(path, with: .linearGradient(
                    colors,
                    startPoint: CGPoint(x: outer, y: centerY),
                    endPoint: CGPoint(x: inner, y: centerY)
                ))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
                        let length = width * (0.35 + energy * 0.65)
                        let x = side == 0 ? edge - length : edge
                        let path = Path(roundedRect: CGRect(x: x, y: centerY - 1, width: length, height: 2), cornerRadius: 1)
                        var ink = context
                        ink.opacity = min(0.8, 0.30 + energy * 0.65)
                        ink.fill(path, with: gradient)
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
