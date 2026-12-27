import SwiftUI

// MARK: - Vector Asset Logos (pure paths, no text glyphs)

nonisolated enum WatchlistLogoKind: Equatable, Sendable {
    case bitcoin
    case bitcoinCash
    case ethereum
    case ethereumClassic
    case bnb
    case solana
    case xrp
    case dogecoin
    case cardano
    case tron
    case lido
    case avalanche
    case chainlink
    case polkadot
    case uniswap
    case litecoin
    case shiba
    case pepe
    case sui
    case near
    case cosmos
    case tether
    case usdCoin
    case total
    case total2
    case total3
    case btcDominance
    case usdtDominance
    case dominance
    case gold
    case silver
    case forex(String, String)
    case stockIndex
    case usStock
    case iranStock
    case generic

    private static let cryptoBaseMap: [String: WatchlistLogoKind] = [
        "BTC": .bitcoin, "BCH": .bitcoinCash, "ETH": .ethereum, "ETC": .ethereumClassic,
        "BNB": .bnb, "SOL": .solana, "XRP": .xrp, "DOGE": .dogecoin, "ADA": .cardano,
        "TRX": .tron, "LDO": .lido, "AVAX": .avalanche, "LINK": .chainlink, "DOT": .polkadot,
        "UNI": .uniswap, "LTC": .litecoin, "SHIB": .shiba, "PEPE": .pepe, "SUI": .sui,
        "NEAR": .near, "ATOM": .cosmos, "USDT": .tether, "USDC": .usdCoin
    ]

    private static let currencies: Set<String> = ["USD", "EUR", "GBP", "JPY", "CHF", "CAD", "AUD", "NZD", "CNY"]

    private static let usStocks: Set<String> = ["NVDA", "AAPL", "TSLA", "MSFT", "AMZN", "GOOGL", "META", "AMD"]

    static func resolve(symbolID raw: String, category: ChartMarketCategory) -> WatchlistLogoKind {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if category == .iranStocks || ChartSymbolCatalog.isIranStock(id) { return .iranStock }
        let upper = id.uppercased().replacingOccurrences(of: "/", with: "")
        switch upper {
        case "TOTAL", "TOTAL1": return .total
        case "TOTAL2", "OTHERS": return .total2
        case "TOTAL3": return .total3
        case "BTC.D": return .btcDominance
        case "USDT.D", "USDC.D": return .usdtDominance
        case "XAUUSD", "GOLD18IRR": return .gold
        case "XAGUSD": return .silver
        case "DXY", "SPX", "NDX": return .stockIndex
        default: break
        }
        if upper.hasSuffix(".D") { return .dominance }

        var base = upper
        if base.hasSuffix("USDT") && base.count > 4 { base = String(base.dropLast(4)) }
        else if base.hasSuffix("USDC") && base.count > 4 { base = String(base.dropLast(4)) }
        else if base.hasSuffix("BTC") && base.count > 3 { base = String(base.dropLast(3)) }
        if let known = cryptoBaseMap[base] { return known }
        if upper.hasSuffix("USDT") || upper.hasSuffix("USDC") || upper.hasSuffix("BTC") { return .generic }

        if upper.count == 6 {
            let b = String(upper.prefix(3))
            let q = String(upper.suffix(3))
            if currencies.contains(b) && currencies.contains(q) { return .forex(b, q) }
        }
        if category == .forex {
            return usStocks.contains(upper) ? .usStock : .stockIndex
        }
        return .generic
    }

    var backgroundStyle: AnyShapeStyle {
        switch self {
        case .bitcoin, .btcDominance:
            return AnyShapeStyle(Color(red: 0.969, green: 0.576, blue: 0.102)) // #F7931A
        case .bitcoinCash:
            return AnyShapeStyle(Color(red: 0.553, green: 0.765, blue: 0.318)) // #8DC351
        case .ethereum, .ethereumClassic:
            return AnyShapeStyle(Color(red: 0.384, green: 0.494, blue: 0.918)) // #627EEA
        case .bnb:
            return AnyShapeStyle(Color(red: 0.953, green: 0.729, blue: 0.184)) // #F3BA2F
        case .solana:
            return AnyShapeStyle(LinearGradient(
                colors: [Color(red: 0.6, green: 0.27, blue: 1.0), Color(red: 0.08, green: 0.95, blue: 0.58)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        case .xrp:
            return AnyShapeStyle(Color(red: 0.137, green: 0.161, blue: 0.184)) // #23292F
        case .dogecoin:
            return AnyShapeStyle(Color(red: 0.761, green: 0.651, blue: 0.2)) // #C2A633
        case .cardano:
            return AnyShapeStyle(Color(red: 0.0, green: 0.2, blue: 0.678)) // #0033AD
        case .tron:
            return AnyShapeStyle(Color(red: 0.937, green: 0.0, blue: 0.153)) // #EF0027
        case .lido:
            return AnyShapeStyle(Color(red: 0.0, green: 0.639, blue: 1.0)) // #00A3FF
        case .avalanche:
            return AnyShapeStyle(Color(red: 0.91, green: 0.255, blue: 0.259)) // #E84142
        case .chainlink:
            return AnyShapeStyle(Color(red: 0.165, green: 0.353, blue: 0.855)) // #2A5ADA
        case .polkadot:
            return AnyShapeStyle(Color(red: 0.902, green: 0.0, blue: 0.478)) // #E6007A
        case .uniswap:
            return AnyShapeStyle(Color(red: 1.0, green: 0.0, blue: 0.478)) // #FF007A
        case .litecoin:
            return AnyShapeStyle(Color(red: 0.204, green: 0.365, blue: 0.616)) // #345D9D
        case .shiba:
            return AnyShapeStyle(Color(red: 0.941, green: 0.02, blue: 0.0)) // #F00500
        case .pepe:
            return AnyShapeStyle(Color(red: 0.271, green: 0.545, blue: 0.227)) // #458B3A
        case .sui:
            return AnyShapeStyle(Color(red: 0.302, green: 0.635, blue: 1.0)) // #4DA2FF
        case .near:
            return AnyShapeStyle(Color(red: 0.035, green: 0.035, blue: 0.035))
        case .cosmos:
            return AnyShapeStyle(Color(red: 0.18, green: 0.192, blue: 0.282)) // #2E3148
        case .tether, .usdtDominance:
            return AnyShapeStyle(Color(red: 0.149, green: 0.631, blue: 0.482)) // #26A17B
        case .usdCoin:
            return AnyShapeStyle(Color(red: 0.153, green: 0.459, blue: 0.792)) // #2775CA
        case .total:
            return AnyShapeStyle(LinearGradient(
                colors: [Color(red: 0.22, green: 0.48, blue: 1.0), Color(red: 0.11, green: 0.28, blue: 0.85)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        case .total2:
            return AnyShapeStyle(LinearGradient(
                colors: [Color(red: 0.45, green: 0.36, blue: 0.96), Color(red: 0.26, green: 0.20, blue: 0.72)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        case .total3:
            return AnyShapeStyle(LinearGradient(
                colors: [Color(red: 0.08, green: 0.72, blue: 0.95), Color(red: 0.02, green: 0.45, blue: 0.76)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        case .dominance:
            return AnyShapeStyle(Color(red: 0.392, green: 0.455, blue: 0.545))
        case .gold:
            return AnyShapeStyle(LinearGradient(
                colors: [
                    Color(red: 1.0, green: 0.89, blue: 0.45),
                    Color(red: 0.91, green: 0.67, blue: 0.12),
                    Color(red: 0.72, green: 0.48, blue: 0.04)
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        case .silver:
            return AnyShapeStyle(LinearGradient(
                colors: [
                    Color(red: 0.95, green: 0.96, blue: 0.98),
                    Color(red: 0.73, green: 0.76, blue: 0.81),
                    Color(red: 0.48, green: 0.52, blue: 0.58)
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        case .forex:
            return AnyShapeStyle(Color(red: 0.12, green: 0.17, blue: 0.24))
        case .stockIndex:
            return AnyShapeStyle(Color(red: 0.2, green: 0.255, blue: 0.333))
        case .usStock:
            return AnyShapeStyle(Color(red: 0.118, green: 0.227, blue: 0.541))
        case .iranStock:
            return AnyShapeStyle(LinearGradient(
                colors: [Color(red: 0.06, green: 0.64, blue: 0.5), Color(red: 0.05, green: 0.45, blue: 0.56)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        case .generic:
            return AnyShapeStyle(Color(red: 0.392, green: 0.455, blue: 0.545))
        }
    }

    /// Flat color used for cut-outs inside a mark.
    var cutColor: Color {
        switch self {
        case .solana: return Color(red: 0.42, green: 0.49, blue: 0.95)
        case .gold: return Color(red: 0.87, green: 0.68, blue: 0.13)
        case .silver: return Color(red: 0.68, green: 0.7, blue: 0.74)
        case .iranStock: return Color(red: 0.055, green: 0.55, blue: 0.52)
        case .lido: return Color(red: 0.0, green: 0.639, blue: 1.0)
        case .sui: return Color(red: 0.302, green: 0.635, blue: 1.0)
        case .shiba: return Color(red: 0.941, green: 0.02, blue: 0.0)
        case .pepe: return Color(red: 0.271, green: 0.545, blue: 0.227)
        default: return Color(red: 0.392, green: 0.455, blue: 0.545)
        }
    }
}

// MARK: Path helpers (100x100 design space)

private func wlPoly(_ pts: [(CGFloat, CGFloat)]) -> Path {
    var p = Path()
    guard let first = pts.first else { return p }
    p.move(to: CGPoint(x: first.0, y: first.1))
    for pt in pts.dropFirst() {
        p.addLine(to: CGPoint(x: pt.0, y: pt.1))
    }
    p.closeSubpath()
    return p
}

private func wlCircle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
}

private func wlRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
    Path(CGRect(x: x, y: y, width: w, height: h))
}

private func wlRound(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
    Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
}

private func wlPath(_ body: (inout Path) -> Void) -> Path {
    var p = Path()
    body(&p)
    return p
}

private func wlRotateAboutCenter(_ degrees: CGFloat) -> CGAffineTransform {
    CGAffineTransform(translationX: 50, y: 50)
        .rotated(by: degrees * .pi / 180)
        .translatedBy(x: -50, y: -50)
}

// MARK: Asset Logo View

@MainActor
private enum WatchlistLogoImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 256
        return cache
    }()

    static func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    static func store(_ image: UIImage, for key: String) {
        cache.setObject(image, forKey: key as NSString)
    }
}

struct WatchlistAssetLogoView: View {
    let symbolID: String
    let category: ChartMarketCategory
    var size: CGFloat = 36

    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme

    private static let indexBadgeStyles: [String: (text: String, bg: AnyShapeStyle)] = [
        "OTHERS": ("OTH", AnyShapeStyle(LinearGradient(colors: [Color(red: 0.36, green: 0.41, blue: 0.52), Color(red: 0.20, green: 0.25, blue: 0.33)], startPoint: .topLeading, endPoint: .bottomTrailing)))
    ]

    private static let iranStockBadgeStyles: [String: AnyShapeStyle] = [
        "فولاد": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.14, green: 0.39, blue: 0.66), Color(red: 0.08, green: 0.24, blue: 0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "فملی": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.78, green: 0.39, blue: 0.14), Color(red: 0.55, green: 0.23, blue: 0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "شستا": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.05, green: 0.58, blue: 0.53), Color(red: 0.04, green: 0.38, blue: 0.40)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "فارس": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.08, green: 0.52, blue: 0.70), Color(red: 0.04, green: 0.33, blue: 0.52)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "وبملت": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.76, green: 0.16, blue: 0.22), Color(red: 0.52, green: 0.08, blue: 0.13)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "وتجارت": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.15, green: 0.36, blue: 0.74), Color(red: 0.09, green: 0.21, blue: 0.50)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "شبندر": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.40, green: 0.30, blue: 0.68), Color(red: 0.26, green: 0.18, blue: 0.48)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "شپنا": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.62, green: 0.26, blue: 0.52), Color(red: 0.42, green: 0.15, blue: 0.36)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "خودرو": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.10, green: 0.46, blue: 0.80), Color(red: 0.06, green: 0.28, blue: 0.56)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "خساپا": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.84, green: 0.45, blue: 0.06), Color(red: 0.62, green: 0.28, blue: 0.02)], startPoint: .topLeading, endPoint: .bottomTrailing))
    ]

    private static let defaultIranStockStyle = AnyShapeStyle(LinearGradient(
        colors: [Color(red: 0.06, green: 0.64, blue: 0.5), Color(red: 0.05, green: 0.45, blue: 0.56)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    ))

    var body: some View {
        let trimmed = symbolID.trimmingCharacters(in: .whitespacesAndNewlines)
        let isIran = category == .iranStocks || ChartSymbolCatalog.isIranStock(trimmed)
        let upperID = isIran ? "" : trimmed.replacingOccurrences(of: "/", with: "").uppercased()
        let kind = WatchlistLogoKind.resolve(symbolID: trimmed, category: category)
        let isBTCQuotePair = !isIran && upperID.hasSuffix("BTC") && upperID.count > 3
        let schemeTag: Int = {
            if case .forex = kind { return colorScheme == .dark ? 1 : 0 }
            return 0
        }()
        let cacheKey = "\(trimmed)|\(category.rawValue)|\(Int((size * 2).rounded()))|\(Int((displayScale * 2).rounded()))|\(schemeTag)"

        if let cached = WatchlistLogoImageCache.image(for: cacheKey) {
            Image(uiImage: cached)
                .frame(width: size, height: size)
        } else if let rendered = renderCachedImage(
            key: cacheKey,
            trimmed: trimmed,
            isIran: isIran,
            upperID: upperID,
            kind: kind,
            isBTCQuotePair: isBTCQuotePair
        ) {
            Image(uiImage: rendered)
                .frame(width: size, height: size)
        } else {
            logoContent(
                trimmed: trimmed,
                isIran: isIran,
                upperID: upperID,
                kind: kind,
                isBTCQuotePair: isBTCQuotePair
            )
            .frame(width: size, height: size)
        }
    }

    @MainActor
    private func renderCachedImage(
        key: String,
        trimmed: String,
        isIran: Bool,
        upperID: String,
        kind: WatchlistLogoKind,
        isBTCQuotePair: Bool
    ) -> UIImage? {
        let content = logoContent(
            trimmed: trimmed,
            isIran: isIran,
            upperID: upperID,
            kind: kind,
            isBTCQuotePair: isBTCQuotePair
        )
        .frame(width: size, height: size)
        .environment(\.colorScheme, colorScheme)

        let renderer = ImageRenderer(content: content)
        renderer.scale = max(1, displayScale)
        renderer.isOpaque = false
        renderer.proposedSize = ProposedViewSize(width: size, height: size)
        guard let image = renderer.uiImage else { return nil }
        WatchlistLogoImageCache.store(image, for: key)
        return image
    }

    @ViewBuilder
    private func logoContent(
        trimmed: String,
        isIran: Bool,
        upperID: String,
        kind: WatchlistLogoKind,
        isBTCQuotePair: Bool
    ) -> some View {
        Group {
            if case .forex(let base, let quote) = kind {
                ForexPairLogo(base: base, quote: quote, size: size)
            } else if let badge = Self.indexBadgeStyles[upperID] {
                ZStack {
                    Circle().fill(badge.bg)
                    Text(badge.text)
                        .font(.system(size: size * (badge.text.count >= 3 ? 0.29 : 0.38), weight: .bold))
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.65)
                        .lineLimit(1)
                }
                .frame(width: size, height: size)
                .clipShape(Circle())
            } else if isIran {
                ZStack {
                    Circle().fill(Self.iranStockBadgeStyles[trimmed] ?? Self.defaultIranStockStyle)
                    Text(String(trimmed.prefix(2)))
                        .font(.system(size: size * 0.36, weight: .bold))
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.65)
                        .lineLimit(1)
                }
                .frame(width: size, height: size)
                .clipShape(Circle())
            } else {
                ZStack {
                    Circle().fill(kind.backgroundStyle)
                    if kind == .gold || kind == .silver {
                        Circle()
                            .strokeBorder(.white.opacity(kind == .gold ? 0.35 : 0.45), lineWidth: max(0.8, size * 0.04))
                            .padding(size * 0.06)
                    }
                    if kind == .total || kind == .total2 || kind == .total3 {
                        VStack(spacing: 0) {
                            HStack(alignment: .firstTextBaseline, spacing: 0.5) {
                                Text("T")
                                    .font(.system(size: size * 0.42, weight: .black, design: .rounded))
                                if kind == .total2 || kind == .total3 {
                                    Text(kind == .total2 ? "2" : "3")
                                        .font(.system(size: size * 0.28, weight: .heavy, design: .rounded))
                                        .baselineOffset(-size * 0.04)
                                }
                            }
                            .foregroundStyle(.white)
                            HStack(alignment: .bottom, spacing: max(1.5, size * 0.05)) {
                                RoundedRectangle(cornerRadius: 1).frame(width: size * 0.08, height: size * 0.07)
                                RoundedRectangle(cornerRadius: 1).frame(width: size * 0.08, height: size * 0.11)
                                RoundedRectangle(cornerRadius: 1).frame(width: size * 0.08, height: size * 0.15)
                            }
                            .foregroundStyle(.white.opacity(0.85))
                            .offset(y: -size * 0.04)
                        }
                    } else {
                        WatchlistLogoMark(kind: kind)
                            .frame(width: size * 0.68, height: size * 0.68)
                    }
                    if kind == .btcDominance || kind == .usdtDominance {
                        Text(kind == .btcDominance ? "₿" : "₮")
                            .font(.system(size: size * 0.30, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay(alignment: .bottomTrailing) {
                    if isBTCQuotePair {
                        ZStack {
                            Circle()
                                .fill(Color(red: 0.969, green: 0.576, blue: 0.102))
                            Text("₿")
                                .font(.system(size: size * 0.24, weight: .heavy))
                                .foregroundStyle(.white)
                        }
                        .frame(width: size * 0.42, height: size * 0.42)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .offset(x: 2, y: 2)
                    }
                }
            }
        }
    }
}

private struct WatchlistLogoMark: View {
    let kind: WatchlistLogoKind

    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 100.0
            let t = CGAffineTransform(scaleX: s, y: s)
            let solidWhite = Color.white
            let cut = kind.cutColor

            switch kind {
            case .bitcoin:
                drawBitcoinMark(context, transform: t, rotation: 14)
            case .bitcoinCash:
                drawBitcoinMark(context, transform: t, rotation: -14)
            case .ethereum, .ethereumClassic:
                let top = wlPoly([(50, 6), (80, 50), (50, 62), (20, 50)])
                let low = wlPoly([(50, 70), (78, 56), (50, 94), (22, 56)])
                context.fill(top.applying(t), with: .color(solidWhite))
                context.fill(low.applying(t), with: .color(solidWhite.opacity(0.82)))
            case .bnb:
                let dark = Color(red: 0.12, green: 0.13, blue: 0.15)
                context.fill(wlPoly([(50, 32), (66, 48), (50, 64), (34, 48)]).applying(t), with: .color(dark))
                context.fill(wlPoly([(50, 6), (60, 16), (50, 26), (40, 16)]).applying(t), with: .color(dark))
                context.fill(wlPoly([(50, 70), (60, 80), (50, 90), (40, 80)]).applying(t), with: .color(dark))
                context.fill(wlPoly([(8, 48), (18, 38), (28, 48), (18, 58)]).applying(t), with: .color(dark))
                context.fill(wlPoly([(72, 48), (82, 38), (92, 48), (82, 58)]).applying(t), with: .color(dark))
            case .solana:
                context.fill(wlPoly([(30, 20), (80, 20), (70, 34), (20, 34)]).applying(t), with: .color(solidWhite))
                context.fill(wlPoly([(20, 44), (70, 44), (80, 58), (30, 58)]).applying(t), with: .color(solidWhite))
                context.fill(wlPoly([(30, 68), (80, 68), (70, 82), (20, 82)]).applying(t), with: .color(solidWhite))
            case .xrp:
                let arc1 = wlPath { p in
                    p.move(to: CGPoint(x: 24, y: 26))
                    p.addQuadCurve(to: CGPoint(x: 76, y: 26), control: CGPoint(x: 50, y: 62))
                }
                let arc2 = wlPath { p in
                    p.move(to: CGPoint(x: 24, y: 74))
                    p.addQuadCurve(to: CGPoint(x: 76, y: 74), control: CGPoint(x: 50, y: 38))
                }
                let stroke = StrokeStyle(lineWidth: 11 * s, lineCap: .round, lineJoin: .round)
                context.stroke(arc1.applying(t), with: .color(solidWhite), style: stroke)
                context.stroke(arc2.applying(t), with: .color(solidWhite), style: stroke)
            case .dogecoin:
                var outer = wlPath { p in
                    p.move(to: CGPoint(x: 34, y: 20))
                    p.addLine(to: CGPoint(x: 52, y: 20))
                    p.addCurve(to: CGPoint(x: 52, y: 80), control1: CGPoint(x: 88, y: 20), control2: CGPoint(x: 88, y: 80))
                    p.addLine(to: CGPoint(x: 34, y: 80))
                    p.closeSubpath()
                }
                outer.addPath(wlPath { p in
                    p.move(to: CGPoint(x: 48, y: 32))
                    p.addLine(to: CGPoint(x: 54, y: 32))
                    p.addCurve(to: CGPoint(x: 54, y: 68), control1: CGPoint(x: 74, y: 32), control2: CGPoint(x: 74, y: 68))
                    p.addLine(to: CGPoint(x: 48, y: 68))
                    p.closeSubpath()
                })
                context.fill(outer.applying(t), with: .color(solidWhite), style: FillStyle(eoFill: true))
                context.fill(wlRound(22, 45, 44, 10, 3).applying(t), with: .color(solidWhite))
            case .cardano:
                var dots = wlCircle(50, 50, 9)
                for i in 0..<6 {
                    let a = Double(i) * Double.pi / 3.0 + Double.pi / 6.0
                    dots.addPath(wlCircle(50 + CGFloat(cos(a)) * 27, 50 + CGFloat(sin(a)) * 27, 5.5))
                }
                context.fill(dots.applying(t), with: .color(solidWhite))
            case .tron:
                let tri = wlPoly([(50, 16), (86, 80), (14, 80)])
                context.stroke(tri.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 11 * s, lineJoin: .round))
            case .lido:
                var drop = wlCircle(50, 62, 25)
                drop.addPath(wlPoly([(50, 8), (28, 58), (72, 58)]))
                context.fill(drop.applying(t), with: .color(solidWhite))
                context.fill(wlCircle(50, 62, 12).applying(t), with: .color(cut))
            case .avalanche:
                var tri = wlPoly([(50, 14), (90, 84), (10, 84)])
                tri.addPath(wlPoly([(50, 46), (70, 82), (30, 82)]))
                context.fill(tri.applying(t), with: .color(solidWhite), style: FillStyle(eoFill: true))
            case .chainlink:
                var hex = wlPoly([(50, 10), (84, 30), (84, 70), (50, 90), (16, 70), (16, 30)])
                hex.addPath(wlPoly([(50, 28), (68, 38), (68, 62), (50, 72), (32, 62), (32, 38)]))
                context.fill(hex.applying(t), with: .color(solidWhite), style: FillStyle(eoFill: true))
            case .polkadot:
                var dots = Path()
                for i in 0..<6 {
                    let a = Double(i) * Double.pi / 3.0 - Double.pi / 2.0
                    dots.addPath(wlCircle(50 + CGFloat(cos(a)) * 27, 50 + CGFloat(sin(a)) * 27, 11))
                }
                context.fill(dots.applying(t), with: .color(solidWhite))
            case .uniswap:
                let arc = wlPath { p in
                    p.move(to: CGPoint(x: 24, y: 36))
                    p.addCurve(to: CGPoint(x: 76, y: 36), control1: CGPoint(x: 26, y: 94), control2: CGPoint(x: 74, y: 94))
                }
                context.stroke(arc.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 15 * s, lineCap: .round))
                context.fill(wlCircle(50, 24, 7).applying(t), with: .color(solidWhite))
            case .litecoin:
                let stroke = StrokeStyle(lineWidth: 13 * s, lineCap: .round, lineJoin: .round)
                let stem = wlPath { p in
                    p.move(to: CGPoint(x: 40, y: 18))
                    p.addLine(to: CGPoint(x: 40, y: 80))
                    p.addLine(to: CGPoint(x: 76, y: 80))
                }
                let slash = wlPath { p in
                    p.move(to: CGPoint(x: 24, y: 62))
                    p.addLine(to: CGPoint(x: 66, y: 50))
                }
                context.stroke(stem.applying(t), with: .color(solidWhite), style: stroke)
                context.stroke(slash.applying(t), with: .color(solidWhite), style: stroke)
            case .shiba:
                var mark = wlCircle(50, 58, 26)
                mark.addPath(wlPoly([(26, 44), (36, 14), (48, 40)]))
                mark.addPath(wlPoly([(74, 44), (64, 14), (52, 40)]))
                context.fill(mark.applying(t), with: .color(solidWhite))
                var eyes = wlCircle(40, 56, 4.5)
                eyes.addPath(wlCircle(60, 56, 4.5))
                eyes.addPath(wlRound(42, 66, 16, 8, 4))
                context.fill(eyes.applying(t), with: .color(cut))
            case .pepe:
                var head = wlCircle(50, 62, 26)
                head.addPath(wlCircle(36, 38, 14))
                head.addPath(wlCircle(64, 38, 14))
                context.fill(head.applying(t), with: .color(solidWhite))
                var pupils = wlCircle(36, 38, 5)
                pupils.addPath(wlCircle(64, 38, 5))
                pupils.addPath(wlRound(30, 68, 40, 7, 3.5))
                context.fill(pupils.applying(t), with: .color(cut))
            case .sui:
                var drop = wlCircle(50, 62, 26)
                drop.addPath(wlPoly([(50, 8), (26, 60), (74, 60)]))
                context.fill(drop.applying(t), with: .color(solidWhite))
                var wave = wlPath { p in
                    p.move(to: CGPoint(x: 32, y: 60))
                    p.addQuadCurve(to: CGPoint(x: 50, y: 60), control: CGPoint(x: 41, y: 52))
                    p.addQuadCurve(to: CGPoint(x: 68, y: 60), control: CGPoint(x: 59, y: 68))
                }
                wave.addPath(wlPath { p in
                    p.move(to: CGPoint(x: 32, y: 74))
                    p.addQuadCurve(to: CGPoint(x: 50, y: 74), control: CGPoint(x: 41, y: 66))
                    p.addQuadCurve(to: CGPoint(x: 68, y: 74), control: CGPoint(x: 59, y: 82))
                })
                context.stroke(wave.applying(t), with: .color(cut), style: StrokeStyle(lineWidth: 6 * s, lineCap: .round))
            case .near:
                var bars = wlRound(18, 16, 16, 68, 8)
                bars.addPath(wlRound(66, 16, 16, 68, 8))
                context.fill(bars.applying(t), with: .color(solidWhite))
                context.fill(wlPoly([(26, 24), (44, 24), (74, 76), (56, 76)]).applying(t), with: .color(solidWhite))
            case .cosmos:
                let stroke = StrokeStyle(lineWidth: 7 * s, lineCap: .round)
                for deg in [0.0, 60.0, 120.0] {
                    let orbit = Path(ellipseIn: CGRect(x: 14, y: 34, width: 72, height: 32))
                    let rot = wlRotateAboutCenter(CGFloat(deg))
                    context.stroke(orbit.applying(rot).applying(t), with: .color(solidWhite), style: stroke)
                }
                context.fill(wlCircle(50, 50, 9).applying(t), with: .color(solidWhite))
            case .tether:
                context.fill(wlRound(20, 22, 60, 14, 4).applying(t), with: .color(solidWhite))
                context.fill(wlRound(43, 22, 14, 60, 4).applying(t), with: .color(solidWhite))
                let ring = Path(ellipseIn: CGRect(x: 16, y: 38, width: 68, height: 26))
                context.stroke(ring.applying(t), with: .color(cut), style: StrokeStyle(lineWidth: 7 * s))
            case .usdCoin:
                let ring = Path(ellipseIn: CGRect(x: 16, y: 16, width: 68, height: 68))
                context.stroke(ring.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 9 * s))
                let curve = wlPath { p in
                    p.move(to: CGPoint(x: 62, y: 34))
                    p.addQuadCurve(to: CGPoint(x: 38, y: 50), control: CGPoint(x: 32, y: 34))
                    p.addQuadCurve(to: CGPoint(x: 62, y: 66), control: CGPoint(x: 68, y: 50))
                }
                context.stroke(curve.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 8 * s, lineCap: .round))
            case .total, .total2, .total3:
                var bars = wlRound(18, 62, 16, 24, 4)
                bars.addPath(wlRound(42, 46, 16, 40, 4))
                bars.addPath(wlRound(66, 28, 16, 58, 4))
                context.fill(bars.applying(t), with: .color(solidWhite))
                let arrow = wlPath { p in
                    p.move(to: CGPoint(x: 66, y: 16))
                    p.addLine(to: CGPoint(x: 82, y: 16))
                    p.addLine(to: CGPoint(x: 82, y: 32))
                }
                context.stroke(arrow.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 6 * s, lineCap: .round, lineJoin: .round))
            case .btcDominance, .usdtDominance, .dominance:
                let track = Path(ellipseIn: CGRect(x: 10, y: 10, width: 80, height: 80))
                context.stroke(track.applying(t), with: .color(solidWhite.opacity(0.32)), style: StrokeStyle(lineWidth: 11 * s))
                var arc = Path()
                arc.addArc(center: CGPoint(x: 50, y: 50), radius: 40, startAngle: .degrees(-90), endAngle: .degrees(145), clockwise: false)
                context.stroke(arc.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 11 * s, lineCap: .round))
                if kind == .dominance {
                    context.fill(wlCircle(50, 50, 10).applying(t), with: .color(solidWhite))
                }
            case .gold, .silver:
                let isGold = kind == .gold
                let topFace = isGold
                    ? Color(red: 1.0, green: 0.96, blue: 0.74)
                    : Color(red: 0.98, green: 0.99, blue: 1.0)
                let frontFace = isGold
                    ? Color(red: 0.94, green: 0.72, blue: 0.16)
                    : Color(red: 0.80, green: 0.83, blue: 0.88)
                let shadowFace = isGold
                    ? Color(red: 0.58, green: 0.38, blue: 0.02)
                    : Color(red: 0.42, green: 0.46, blue: 0.52)

                let bodyPath = wlPoly([(12, 72), (88, 72), (76, 36), (24, 36)])
                context.fill(bodyPath.applying(t), with: .color(shadowFace.opacity(0.32)))

                let topPath = wlPoly([(24, 36), (76, 36), (82, 52), (18, 52)])
                context.fill(topPath.applying(t), with: .color(topFace))

                let frontPath = wlPoly([(18, 52), (82, 52), (88, 72), (12, 72)])
                context.fill(frontPath.applying(t), with: .color(frontFace))

                let bevel = wlPath { p in
                    p.move(to: CGPoint(x: 18, y: 52))
                    p.addLine(to: CGPoint(x: 82, y: 52))
                }
                context.stroke(bevel.applying(t), with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 2.5 * s, lineCap: .round))

                let sheen = wlPoly([(31, 36), (44, 36), (37, 72), (24, 72)])
                context.fill(sheen.applying(t), with: .color(.white.opacity(0.28)))

                context.stroke(bodyPath.applying(t), with: .color(shadowFace.opacity(0.55)), style: StrokeStyle(lineWidth: 3 * s, lineJoin: .round))

                let stamp = isGold ? "Au" : "Ag"
                context.draw(
                    Text(stamp)
                        .font(.system(size: 16 * s, weight: .black, design: .rounded))
                        .foregroundColor(shadowFace.opacity(0.88)),
                    at: CGPoint(x: 50 * s, y: 62 * s),
                    anchor: .center
                )
            case .stockIndex:
                let zig = wlPath { p in
                    p.move(to: CGPoint(x: 14, y: 70))
                    p.addLine(to: CGPoint(x: 36, y: 48))
                    p.addLine(to: CGPoint(x: 52, y: 60))
                    p.addLine(to: CGPoint(x: 80, y: 26))
                }
                context.stroke(zig.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 9 * s, lineCap: .round, lineJoin: .round))
                context.fill(wlCircle(80, 26, 8).applying(t), with: .color(solidWhite))
            case .usStock:
                var bars = wlRound(20, 54, 14, 30, 3)
                bars.addPath(wlRound(43, 40, 14, 44, 3))
                bars.addPath(wlRound(66, 24, 14, 60, 3))
                context.fill(bars.applying(t), with: .color(solidWhite))
            case .iranStock:
                let st = StrokeStyle(lineWidth: 13 * s, lineCap: .round, lineJoin: .round)
                let c1 = wlPath { p in
                    p.move(to: CGPoint(x: 20, y: 54))
                    p.addLine(to: CGPoint(x: 50, y: 26))
                    p.addLine(to: CGPoint(x: 80, y: 54))
                }
                let c2 = wlPath { p in
                    p.move(to: CGPoint(x: 20, y: 80))
                    p.addLine(to: CGPoint(x: 50, y: 52))
                    p.addLine(to: CGPoint(x: 80, y: 80))
                }
                context.stroke(c1.applying(t), with: .color(solidWhite), style: st)
                context.stroke(c2.applying(t), with: .color(solidWhite.opacity(0.78)), style: st)
            case .forex, .generic:
                let hex = wlPoly([(50, 14), (82, 50), (50, 86), (18, 50)])
                context.stroke(hex.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 9 * s, lineJoin: .round))
                context.fill(wlCircle(50, 50, 9).applying(t), with: .color(solidWhite))
            }
        }
    }
}

private func drawBitcoinMark(_ context: GraphicsContext, transform t: CGAffineTransform, rotation: CGFloat) {
    let rot = wlRotateAboutCenter(rotation).concatenating(t)
    var body = wlRound(31, 20, 16, 60, 5)
    body.addPath(wlRound(31, 20, 38, 28, 14))
    body.addPath(wlRound(31, 50, 44, 30, 15))
    body.addPath(wlRound(38, 10, 7, 14, 3))
    body.addPath(wlRound(52, 10, 7, 14, 3))
    body.addPath(wlRound(38, 76, 7, 14, 3))
    body.addPath(wlRound(52, 76, 7, 14, 3))
    context.fill(body.applying(rot), with: .color(.white))

    var holes = wlRound(47, 28, 14, 12, 4)
    holes.addPath(wlRound(47, 58, 18, 12, 4))
    var cutCtx = context
    cutCtx.blendMode = .destinationOut
    cutCtx.fill(holes.applying(rot), with: .color(.white))
}

// MARK: Forex Pair Logo (two overlapping vector flags)

private struct ForexPairLogo: View {
    let base: String
    let quote: String
    var size: CGFloat = 36

    var body: some View {
        let flagSize = size * 0.66
        ZStack {
            Circle().fill(Color(red: 0.12, green: 0.17, blue: 0.24))
            CurrencyFlagView(code: base)
                .frame(width: flagSize, height: flagSize)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 1.5))
                .offset(x: -size * 0.13, y: -size * 0.13)
            CurrencyFlagView(code: quote)
                .frame(width: flagSize, height: flagSize)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 1.5))
                .offset(x: size * 0.13, y: size * 0.13)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

private struct CurrencyFlagView: View {
    let code: String

    private var upper: String { code.uppercased() }

    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 100.0
            let t = CGAffineTransform(scaleX: s, y: s)
            let full = wlRect(0, 0, 100, 100)

            switch upper {
            case "USD":
                context.fill(full.applying(t), with: .color(.white))
                for i in stride(from: 0, to: 7, by: 2) {
                    context.fill(wlRect(0, CGFloat(i) * 100 / 7, 100, 100 / 7).applying(t), with: .color(Color(red: 0.72, green: 0.12, blue: 0.2)))
                }
                context.fill(wlRect(0, 0, 52, 44).applying(t), with: .color(Color(red: 0.1, green: 0.19, blue: 0.42)))
                for r in 0..<2 {
                    for c in 0..<3 {
                        context.fill(wlCircle(12 + CGFloat(c) * 14, 12 + CGFloat(r) * 16, 3.2).applying(t), with: .color(.white))
                    }
                }
            case "EUR":
                context.fill(full.applying(t), with: .color(Color(red: 0.0, green: 0.2, blue: 0.6)))
                for i in 0..<8 {
                    let a = Double(i) * Double.pi / 4.0
                    context.fill(wlCircle(50 + CGFloat(cos(a)) * 27, 50 + CGFloat(sin(a)) * 27, 5).applying(t), with: .color(Color(red: 1.0, green: 0.82, blue: 0.16)))
                }
            case "GBP":
                context.fill(full.applying(t), with: .color(Color(red: 0.0, green: 0.13, blue: 0.4)))
                let diagStroke = StrokeStyle(lineWidth: 17 * s)
                let d1 = wlPath { p in
                    p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 100, y: 100))
                }
                let d2 = wlPath { p in
                    p.move(to: CGPoint(x: 100, y: 0)); p.addLine(to: CGPoint(x: 0, y: 100))
                }
                context.stroke(d1.applying(t), with: .color(.white), style: diagStroke)
                context.stroke(d2.applying(t), with: .color(.white), style: diagStroke)
                let thinRed = StrokeStyle(lineWidth: 8 * s)
                context.stroke(d1.applying(t), with: .color(Color(red: 0.78, green: 0.07, blue: 0.18)), style: thinRed)
                context.stroke(d2.applying(t), with: .color(Color(red: 0.78, green: 0.07, blue: 0.18)), style: thinRed)
                context.fill(wlRect(38, 0, 24, 100).applying(t), with: .color(.white))
                context.fill(wlRect(0, 38, 100, 24).applying(t), with: .color(.white))
                context.fill(wlRect(43, 0, 14, 100).applying(t), with: .color(Color(red: 0.78, green: 0.07, blue: 0.18)))
                context.fill(wlRect(0, 43, 100, 14).applying(t), with: .color(Color(red: 0.78, green: 0.07, blue: 0.18)))
            case "JPY":
                context.fill(full.applying(t), with: .color(.white))
                context.fill(wlCircle(50, 50, 28).applying(t), with: .color(Color(red: 0.74, green: 0.0, blue: 0.16)))
            case "CHF":
                context.fill(full.applying(t), with: .color(Color(red: 0.84, green: 0.08, blue: 0.12)))
                context.fill(wlRect(42, 22, 16, 56).applying(t), with: .color(.white))
                context.fill(wlRect(22, 42, 56, 16).applying(t), with: .color(.white))
            case "CAD":
                context.fill(full.applying(t), with: .color(.white))
                context.fill(wlRect(0, 0, 26, 100).applying(t), with: .color(Color(red: 0.85, green: 0.1, blue: 0.15)))
                context.fill(wlRect(74, 0, 26, 100).applying(t), with: .color(Color(red: 0.85, green: 0.1, blue: 0.15)))
                context.fill(wlPoly([(50, 26), (58, 42), (70, 38), (64, 54), (72, 62), (56, 62), (52, 78), (50, 84), (48, 78), (44, 62), (28, 62), (36, 54), (30, 38), (42, 42)]).applying(t), with: .color(Color(red: 0.85, green: 0.1, blue: 0.15)))
            case "AUD", "NZD":
                context.fill(full.applying(t), with: .color(Color(red: 0.0, green: 0.14, blue: 0.49)))
                let jk = StrokeStyle(lineWidth: 9 * s)
                var c1 = wlPath { p in p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 46, y: 46)) }
                var c2 = wlPath { p in p.move(to: CGPoint(x: 46, y: 0)); p.addLine(to: CGPoint(x: 0, y: 46)) }
                context.stroke(c1.applying(t), with: .color(.white), style: jk)
                context.stroke(c2.applying(t), with: .color(.white), style: jk)
                c1 = wlPath { p in p.move(to: CGPoint(x: 23, y: 0)); p.addLine(to: CGPoint(x: 23, y: 46)) }
                c2 = wlPath { p in p.move(to: CGPoint(x: 0, y: 23)); p.addLine(to: CGPoint(x: 46, y: 23)) }
                context.stroke(c1.applying(t), with: .color(.white), style: jk)
                context.stroke(c2.applying(t), with: .color(.white), style: jk)
                let starColor: Color = upper == "AUD" ? .white : Color(red: 0.8, green: 0.1, blue: 0.15)
                context.fill(wlCircle(72, 22, 6).applying(t), with: .color(starColor))
                context.fill(wlCircle(82, 42, 4.5).applying(t), with: .color(starColor))
                context.fill(wlCircle(72, 62, 4.5).applying(t), with: .color(starColor))
                context.fill(wlCircle(56, 78, 5).applying(t), with: .color(starColor))
            case "CNY":
                context.fill(full.applying(t), with: .color(Color(red: 0.87, green: 0.16, blue: 0.06)))
                context.fill(wlCircle(28, 30, 15).applying(t), with: .color(Color(red: 1.0, green: 0.87, blue: 0.26)))
                context.fill(wlCircle(56, 16, 5).applying(t), with: .color(Color(red: 1.0, green: 0.87, blue: 0.26)))
                context.fill(wlCircle(64, 30, 5).applying(t), with: .color(Color(red: 1.0, green: 0.87, blue: 0.26)))
                context.fill(wlCircle(60, 46, 5).applying(t), with: .color(Color(red: 1.0, green: 0.87, blue: 0.26)))
                context.fill(wlCircle(50, 60, 5).applying(t), with: .color(Color(red: 1.0, green: 0.87, blue: 0.26)))
            default:
                context.fill(full.applying(t), with: .color(Color(red: 0.39, green: 0.45, blue: 0.55)))
                context.fill(wlCircle(50, 50, 30).applying(t), with: .color(.white.opacity(0.85)))
                context.fill(Path(ellipseIn: CGRect(x: 38, y: 20, width: 24, height: 60)).applying(t), with: .color(Color(red: 0.39, green: 0.45, blue: 0.55)))
                context.fill(wlRect(20, 46, 60, 8).applying(t), with: .color(Color(red: 0.39, green: 0.45, blue: 0.55)))
            }
        }
    }
}
