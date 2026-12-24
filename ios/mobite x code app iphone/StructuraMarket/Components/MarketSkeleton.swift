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

/// Candlestick chart skeleton: axis column + scattered candle silhouettes.
struct MarketChartSkeleton: View {
    var body: some View {
        GeometryReader { proxy in
            let w = max(proxy.size.width, 0)
            let h = max(proxy.size.height, 0)
            let axisWidth: CGFloat = 56
            let plotW = max(w - axisWidth, 0)
            let bars = 28
            let spacing = max(2, (plotW - CGFloat(bars) * 6) / CGFloat(max(bars - 1, 1)))

            ZStack(alignment: .topLeading) {
                // Horizontal grid placeholders
                ForEach(0..<5, id: \.self) { row in
                    let y = h * CGFloat(row + 1) / 6.0
                    Rectangle()
                        .fill(MarketTheme.hairline)
                        .frame(width: plotW, height: 1)
                        .offset(x: 0, y: y)
                }

                // Candle silhouettes with deterministic pseudo-height
                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(0..<bars, id: \.self) { i in
                        let seed = sin(Double(i) * 1.7) * 0.5 + 0.5
                        let bodyH = 14 + seed * (h * 0.42)
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(MarketTheme.chip)
                                .frame(width: 6, height: bodyH)
                                .padding(.bottom, 18 + CGFloat(i % 3) * 10)
                        }
                    }
                }
                .frame(width: plotW, height: h, alignment: .bottomLeading)

                // Right price axis placeholders
                VStack(alignment: .leading, spacing: max(8, h / 7.0)) {
                    ForEach(0..<5, id: \.self) { _ in
                        MarketSkeletonBar(width: 40, height: 8, radius: 4, shimmer: false)
                    }
                }
                .offset(x: plotW + 10, y: 12)
            }
            .frame(width: w, height: h, alignment: .topLeading)
            .marketShimmer()
        }
    }
}
