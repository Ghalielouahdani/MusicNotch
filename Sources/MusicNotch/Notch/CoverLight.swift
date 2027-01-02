import AppKit
import SwiftUI

/// A 4×4 mesh of the album's colors that flows like liquid: inner points swirl on
/// out-of-step loops, edge points slide along their edge, and each spot slowly blends
/// toward a neighboring color, so nothing repeats in an obvious way.
struct AlbumColorsBackground: View {
    let colors: [Color]
    let animated: Bool

    var body: some View {
        ZStack {
            mesh
                .id(colors)
                .transition(.opacity)
            // Keeps white text readable on light covers.
            LinearGradient(colors: [.black.opacity(0.08), .black.opacity(0.32)], startPoint: .top, endPoint: .bottom)
        }
        // A new song's colors melt in rather than cut.
        .animation(.easeInOut(duration: 1.4), value: colors)
        .ignoresSafeArea()
    }

    private var mesh: some View {
        TimelineView(.animation(paused: !animated)) { context in
            let t = animated ? context.date.timeIntervalSinceReferenceDate : 0
            MeshGradient(
                width: Self.side, height: Self.side,
                points: Self.points(at: t),
                colors: colors(at: t),
                smoothsColors: true
            )
        }
    }

    private static let side = 4

    /// Sixteen spots from four colors, spread so no color sits next to itself, each
    /// drifting toward the next color and back.
    private func colors(at t: TimeInterval) -> [Color] {
        let palette = (0..<4).map { colors[$0 % colors.count] }
        return (0..<(Self.side * Self.side)).map { index in
            let row = index / Self.side, column = index % Self.side
            let base = (row + column * 2) % 4
            // In steps with explicit types: as one expression it times out Swift 6.1's type checker.
            let period: Double = 9 + Double(index % 5) * 1.7
            let phase: Double = Double(index) * 1.9
            let blend: Double = (sin(t * 2 * Double.pi / period + phase) + 1) / 2
            return palette[base].mix(with: palette[(base + 1) % 4], by: blend * 0.7)
        }
    }

    private static func points(at t: TimeInterval) -> [SIMD2<Float>] {
        let last = side - 1
        let step = 1 / Double(last)
        // Two waves at unrelated speeds make a swirl instead of a back-and-forth.
        func swirl(_ seed: Double, _ amount: Double) -> Double {
            amount * (0.65 * sin(t * 2 * .pi / (7 + seed.truncatingRemainder(dividingBy: 5)) + seed)
                    + 0.35 * sin(t * 2 * .pi / (3.1 + seed.truncatingRemainder(dividingBy: 2.3)) + seed * 2.7))
        }
        var points: [SIMD2<Float>] = []
        for row in 0...last {
            for column in 0...last {
                let seed = Double(row * side + column) * 1.37 + 0.5
                var x = Double(column) * step, y = Double(row) * step
                let onVerticalEdge = column == 0 || column == last
                let onHorizontalEdge = row == 0 || row == last
                // Corners stay pinned so the screen edges are always covered.
                if !onVerticalEdge { x += swirl(seed, step * 0.42) }
                if !onHorizontalEdge { y += swirl(seed + 3.3, step * 0.42) }
                points.append([Float(x), Float(y)])
            }
        }
        return points
    }
}

/// The open notch's backdrop: the same flowing album colors as the full-screen
/// player, but dimmed and faded out toward the top, so the band beside the
/// hardware notch stays black and the pill still reads as part of it.
struct NotchAlbumBackground: View {
    let palette: [NSColor]
    /// Where the hardware notch's band ends, as a fraction of the height.
    let blackBand: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let strength = 0.34

    var body: some View {
        ZStack {
            if !palette.isEmpty {
                AlbumColorsBackground(colors: palette.map { Color(nsColor: $0) }, animated: !reduceMotion)
                    .opacity(Self.strength)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: blackBand * 0.6),
                                .init(color: .black, location: min(1, blackBand + 0.45)),
                            ],
                            startPoint: .top, endPoint: .bottom
                        )
                    }
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: palette.isEmpty)
        .allowsHitTesting(false)
    }
}

/// Light in the cover's color behind the artwork that swells with each drum hit
/// and glows back out between them: a wide halo, plus a tight bright rim that only
/// shows on the strongest hits.
struct CoverGlow: View {
    let pulse: AudioPulse
    let color: Color
    let cornerRadius: CGFloat
    let blur: CGFloat
    /// How bright the halo is between hits.
    let restingOpacity: Double
    let isPlaying: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Redraws only while sound can arrive; otherwise it rests at no cost.
        let isActive = isPlaying && pulse.isListening && !reduceMotion
        TimelineView(.animation(paused: !isActive)) { _ in
            let intensity = isActive ? pulse.meter.intensity() : 0
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            ZStack {
                shape.fill(color)
                    .blur(radius: blur)
                    .opacity(restingOpacity + (1 - restingOpacity) * intensity)
                    .scaleEffect(1 + 0.07 * intensity)
                shape.fill(color)
                    .blur(radius: blur * 0.35)
                    .opacity(0.9 * intensity * intensity)
                    .scaleEffect(1 + 0.025 * intensity)
            }
        }
        // Adds light to what's behind instead of painting over it.
        .blendMode(.plusLighter)
        .allowsHitTesting(false)
    }
}
