import SwiftUI

/// Compact line sparkline used in the floating mini-ticker and watchlist rows.
struct MarketSparkline: View {
    let values: [Double]
    var color: Color = MarketTheme.bullish
    var lineWidth: CGFloat = 1.6
    var filled: Bool = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            if values.count >= 2 {
                let path = Self.path(for: values, in: size)
                if filled {
                    path
                        .closed(in: size)
                        .fill(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.0)], startPoint: .top, endPoint: .bottom))
                }
                path
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            } else {
                // Flat baseline for a single-value series.
                Path { p in
                    p.move(to: CGPoint(x: 0, y: size.height / 2))
                    p.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                }
                .stroke(color.opacity(0.5), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            }
        }
    }

    private static func path(for values: [Double], in size: CGSize) -> Path {
        let minV = values.min() ?? 0
        let maxV = values.max() ?? 1
        let span = max(maxV - minV, .ulpOfOne)
        let stepX = size.width / CGFloat(values.count - 1)
        var path = Path()
        for (i, v) in values.enumerated() {
            let x = CGFloat(i) * stepX
            let norm = (v - minV) / span
            let y = size.height - CGFloat(norm) * size.height
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        return path
    }
}

extension Path {
    /// Close the path down to the bottom corners for a filled sparkline.
    func closed(in size: CGSize) -> Path {
        var copy = self
        copy.addLine(to: CGPoint(x: size.width, y: size.height))
        copy.addLine(to: CGPoint(x: 0, y: size.height))
        copy.closeSubpath()
        return copy
    }
}
