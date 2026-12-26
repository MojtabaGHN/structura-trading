import SwiftUI

// MARK: - Shimmer Skeleton Placeholder
//
// Shown while a symbol switch or initial chart load is in-flight. It reserves the
// exact final layout dimensions so transitions never shift or flash stale data.

struct MarketShimmerModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content
                .overlay {
                    GeometryReader { proxy in
                        let w = max(proxy.size.width, 1)
                        LinearGradient(
                            colors: [.clear, MarketTheme.shimmerHighlight, .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: w * 0.55)
                        .offset(x: phase * w)
                    }
                    .clipped()
                    .allowsHitTesting(false)
                }
                .onAppear {
                    phase = -0.6
                    withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) {
                        phase = 1.4
                    }
                }
        }
    }
}

extension View {
    func marketShimmer() -> some View {
        modifier(MarketShimmerModifier())
    }
}

/// A single rounded skeleton bar.
struct MarketSkeletonBar: View {
    var width: CGFloat? = nil
    var height: CGFloat = 12
    var radius: CGFloat = 5
    var shimmer: Bool = true

    var body: some View {
        let base = RoundedRectangle(cornerRadius: radius)
            .fill(MarketTheme.chip)
            .frame(width: width, height: height)
        if shimmer {
            base.marketShimmer()
        } else {
            base
        }
    }
}

/// Candlestick chart skeleton: grid, right price axis, time axis and a
/// deterministic wave of soft candle silhouettes (wick + body) that read as
/// "chart loading" rather than a volume histogram.
struct MarketChartSkeleton: View {
    var priceAxisOnLeading: Bool = false
    /// Matches `MarketCandleChartView` layout so the skeleton → chart swap is seamless.
    private let axisWidth: CGFloat = 68
    private let timeAxisHeight: CGFloat = 24

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let plotW = max(size.width - axisWidth, 0)
            let plotH = max(size.height - timeAxisHeight, 0)
            let plotMinX: CGFloat = priceAxisOnLeading ? axisWidth : 0
            let axisDividerX: CGFloat = priceAxisOnLeading ? plotMinX : plotW

            Canvas { context, _ in
                guard plotW > 12, plotH > 12 else { return }

                // Horizontal gridlines + price-axis placeholder pills.
                let gridRows = 5
                var gridPath = Path()
                for row in 0...gridRows {
                    let y = plotH * CGFloat(row) / CGFloat(gridRows)
                    gridPath.move(to: CGPoint(x: plotMinX, y: y))
                    gridPath.addLine(to: CGPoint(x: plotMinX + plotW, y: y))
                    let pillY = min(max(y - 4, 2), plotH - 8)
                    let pillX: CGFloat = priceAxisOnLeading ? 12 : (plotW + 8)
                    let pill = CGRect(x: pillX, y: pillY, width: 42, height: 8)
                    context.fill(Path(roundedRect: pill, cornerRadius: 4), with: .color(MarketTheme.chip))
                }
                context.stroke(gridPath, with: .color(MarketTheme.gridLine), lineWidth: 1)

                // Axis divider lines.
                var divider = Path()
                divider.move(to: CGPoint(x: axisDividerX, y: 0))
                divider.addLine(to: CGPoint(x: axisDividerX, y: plotH))
                divider.move(to: CGPoint(x: plotMinX, y: plotH))
                divider.addLine(to: CGPoint(x: plotMinX + plotW, y: plotH))
                context.stroke(divider, with: .color(MarketTheme.hairline), lineWidth: 0.75)

                // Candle silhouettes with wicks, arranged along a gentle wave.
                let candleCount = 26
                let slot = plotW / CGFloat(candleCount)
                let bodyWidth = max(min(slot * 0.62, 9), 2.5)
                let corner = min(bodyWidth / 4, 1.2)

                for i in 0..<candleCount {
                    let t = Double(i)
                    let wave = 0.5
                        + 0.21 * sin(t * 0.42 + 0.6)
                        + 0.10 * sin(t * 1.37 + 2.1)
                        + (t / Double(max(candleCount - 1, 1)) - 0.5) * 0.20
                    let centerFrac = min(max(wave, 0.20), 0.80)
                    let bodyFrac = 0.05 + abs(sin(t * 1.9 + 0.3)) * 0.09
                    let bodyHeight = max(bodyFrac * plotH, 5)
                    let centerX = plotMinX + (CGFloat(i) + 0.5) * slot
                    let centerY = plotH * (1 - CGFloat(centerFrac))
                    let wickReach = bodyHeight * (0.30 + 0.28 * abs(cos(t * 2.4)))

                    let wickTop = max(centerY - bodyHeight / 2 - wickReach, 2)
                    let wickBottom = min(centerY + bodyHeight / 2 + wickReach, plotH - 2)
                    var wick = Path()
                    wick.move(to: CGPoint(x: centerX, y: wickTop))
                    wick.addLine(to: CGPoint(x: centerX, y: wickBottom))

                    let bullish = sin(t * 2.3 + 0.8) > 0
                    let tint = (bullish ? MarketTheme.bullish : MarketTheme.bearish).opacity(0.28)
                    context.stroke(wick, with: .color(tint), lineWidth: 1)

                    let bodyRect = CGRect(
                        x: centerX - bodyWidth / 2,
                        y: centerY - bodyHeight / 2,
                        width: bodyWidth,
                        height: bodyHeight
                    )
                    context.fill(Path(roundedRect: bodyRect, cornerRadius: corner), with: .color(tint))
                }

                // Time-axis placeholder pills below the plot.
                let timePillCount = 4
                for i in 0..<timePillCount {
                    let progress = CGFloat(i) / CGFloat(max(timePillCount - 1, 1))
                    let pillX = plotMinX + min(max(progress * (plotW - 28), 2), max(plotW - 28, 2))
                    let pill = CGRect(x: pillX, y: plotH + 9, width: 26, height: 6)
                    context.fill(Path(roundedRect: pill, cornerRadius: 3), with: .color(MarketTheme.chip))
                }
            }
            .frame(width: size.width, height: size.height)
            .marketShimmer()
        }
    }
}

#Preview("Chart Skeleton") {
    MarketChartSkeleton()
        .frame(width: 390, height: 300)
        .padding(4)
        .background(MarketTheme.canvas)
        .preferredColorScheme(.dark)
}
