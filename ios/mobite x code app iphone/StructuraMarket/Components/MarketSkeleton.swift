import SwiftUI

// MARK: - Shimmer Skeleton Placeholder
//
// Shown while a symbol switch or initial chart load is in-flight. It reserves the
// exact final layout dimensions so transitions never shift or flash stale data.

struct MarketShimmerModifier: ViewModifier {
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { proxy in
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(0.75), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: proxy.size.width * 0.55)
                    .offset(x: phase * proxy.size.width)
                }
                .mask(content)
                .allowsHitTesting(false)
            }
            .onAppear {
                withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) {
                    phase = 1.6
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

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(MarketTheme.chip)
            .frame(width: width, height: height)
            .marketShimmer()
    }
}

/// Candlestick chart skeleton: axis column + scattered candle silhouettes.
struct MarketChartSkeleton: View {
    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let axisWidth: CGFloat = 56
            let plotW = w - axisWidth
            let bars = 28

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
                HStack(alignment: .bottom, spacing: max(2, (plotW - CGFloat(bars) * 6) / CGFloat(max(bars - 1, 1)))) {
                    ForEach(0..<bars, id: \.self) { i in
                        let seed = sin(Double(i) * 1.7) * 0.5 + 0.5
                        let bodyH = 14 + seed * (h * 0.42)
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(MarketTheme.chip)
                                .frame(width: 6, height: bodyH)
                                .padding(.bottom, 18 + CGFloat((i % 3)) * 10)
                        }
                    }
                }
                .frame(width: plotW, height: h, alignment: .bottomLeading)
                .marketShimmer()

                // Right price axis placeholders
                VStack(alignment: .leading, spacing: h / 7.0) {
                    ForEach(0..<5, id: \.self) { _ in
                        MarketSkeletonBar(width: 40, height: 8, radius: 4)
                    }
                }
                .offset(x: plotW + 10, y: 12)
            }
        }
    }
}

/// Skeleton rows used while a watchlist loads for the first time.
struct MarketRowSkeleton: View {
    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(MarketTheme.chip)
                .frame(width: 36, height: 36)
                .marketShimmer()
            VStack(alignment: .leading, spacing: 6) {
                MarketSkeletonBar(width: 76, height: 12)
                MarketSkeletonBar(width: 104, height: 9)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                MarketSkeletonBar(width: 70, height: 12)
                MarketSkeletonBar(width: 52, height: 9)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
