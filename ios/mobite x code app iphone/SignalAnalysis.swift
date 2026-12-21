import SwiftUI

// All chart coordinates in this API are Unix seconds; metadata timestamps are milliseconds.
nonisolated struct SignalAnalysisResponse: Decodable {
    let ok: Bool
    let schemaVersion: String
    let timestampUnit: String
    let signal: AnalysisSignal
    let witness: AnalysisWitness?
}

nonisolated struct AnalysisSignal: Decodable {
    let signalId: String
    let stableZoneId: String?
    let symbol: String
    let timeframe: String
    let status: String
    let zoneMatchStatus: String?
    let geometry: AnalysisGeometry?
}

nonisolated struct AnalysisWitness: Decodable {
    let status: String
    let identificationStatus: String?
    let symbol: String?
    let timeframe: String?
    let stableZoneId: String?
    let reasonFa: String?
    let geometry: AnalysisGeometry?
}

nonisolated struct AnalysisGeometry: Decodable {
    let viewport: AnalysisViewport?
    let wave: AnalysisWave?
    let oteZone: AnalysisZone?
    let triggerBreak: AnalysisBreak?
    let breaks: [AnalysisBreak]?
    let pivots: [AnalysisPivot]?
    let waveLegs: [AnalysisLeg]?
    let powerCallouts: AnalysisCallouts?
    let renderRules: AnalysisRules?
    let liveCandle: AnalysisLiveCandle?
}

nonisolated struct AnalysisViewport: Decodable {
    let fromTime: Double
    let toTime: Double
    let visibleBarCount: Int?
    let rightPadBars: Int?
}
nonisolated struct AnalysisLiveCandle: Decodable { let time: Double }
nonisolated struct AnalysisAnchor: Decodable {
    let time: Double
    let price: Double
    let badgeText: String?
}
nonisolated struct AnalysisWave: Decodable {
    let origin: AnalysisAnchor
    let extreme: AnalysisAnchor
    let impulseGuideStyle: AnalysisGuideStyle?
}
nonisolated struct AnalysisGuideStyle: Decodable {
    let dashed: Bool?
    let colorHex: String?
}
nonisolated struct AnalysisZone: Decodable {
    let stableZoneId: String?
    let label: String?
    let boxStartTime: Double
    let boxEndTime: Double
    let extendRightBars: Int?
    let fib618: Double
    let fib705: Double?
    let fib786: Double
    let borderStyle: String?
    let levels: [AnalysisLevel]?
    let colors: AnalysisColors?
}
nonisolated struct AnalysisLevel: Decodable {
    let tag: String
    let price: Double
    let isHitLevel: Bool?
    let lineStyle: String?
}
nonisolated struct AnalysisColors: Decodable {
    let line: String?
    let fillHex: String?
    let text: String?
}
nonisolated struct AnalysisBreak: Decodable {
    let id: String
    let shortLabel: String?
    let badgeText: String?
    let level: Double
    let startTime: Double
    let endTime: Double
    let isTrigger: Bool?
    let lineStyle: String?
    let colorHex: String?
    let drawLayer: String?
}
nonisolated struct AnalysisPivot: Decodable {
    let time: Double
    let price: Double
    let label: String?
    let colorHex: String?
}
nonisolated struct AnalysisLeg: Decodable {
    let startTime: Double
    let endTime: Double
    let startPrice: Double
    let endPrice: Double
    let colorHex: String?
}
nonisolated struct AnalysisCallouts: Decodable {
    let impulse: AnalysisCallout?
    let pullback: AnalysisCallout?
}
nonisolated struct AnalysisCallout: Decodable {
    let label: String
    let startTime: Double
    let endTime: Double
    let startPrice: Double
    let endPrice: Double
    let textHex: String?
    let bgHex: String?
}
nonisolated struct AnalysisRules: Decodable {
    let showMidLevel705: Bool?
}

enum SignalAnalysisService {
    static func load(baseURL: String, signal: OteSignal) async throws -> SignalAnalysisResponse {
        guard var components = URLComponents(string: baseURL),
              let encodedID = signal.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) else {
            throw AnalysisError.unavailable
        }
        components.percentEncodedPath = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.percentEncodedPath = "/" + components.percentEncodedPath + (components.percentEncodedPath.isEmpty ? "" : "/") + "api/v1/signals/" + encodedID + "/analysis"
        components.queryItems = [URLQueryItem(name: "mode", value: "auto")]
        guard let url = components.url else { throw AnalysisError.unavailable }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let result = try? JSONDecoder().decode(SignalAnalysisResponse.self, from: data),
              result.ok, result.schemaVersion == "1.0", result.timestampUnit == "unix_seconds",
              result.signal.signalId == signal.id, result.signal.symbol == signal.symbol,
              result.signal.timeframe == signal.timeframe,
              result.signal.status == "available", result.signal.zoneMatchStatus == "exact",
              let id = result.signal.stableZoneId, !id.isEmpty,
              let geometry = result.signal.geometry, geometry.oteZone?.stableZoneId == id else {
            throw AnalysisError.unavailable
        }
        return result
    }

    enum AnalysisError: LocalizedError {
        case unavailable
        var errorDescription: String? { "تحلیل دقیق سیگنال از سرور در دسترس نیست." }
    }
}

private nonisolated func analysisColor(_ hex: String?, fallback: Color) -> Color {
    guard let hex, hex.hasPrefix("#"), hex.count == 7,
          let value = UInt64(hex.dropFirst(), radix: 16) else { return fallback }
    return Color(red: Double((value >> 16) & 255) / 255,
                 green: Double((value >> 8) & 255) / 255,
                 blue: Double(value & 255) / 255)
}

nonisolated func drawSignalAnalysis(_ context: inout GraphicsContext, geometry: AnalysisGeometry,
                                    layout: ChartLayout, plot: CGRect, step: CGFloat, intervalSeconds: Double,
                                    priceY: (Double) -> CGFloat, aboveCandles: Bool) {
    let candles = layout.slice
    guard !candles.isEmpty else { return }
    var clipped = context
    clipped.clip(to: Path(plot))

    // Use an actual candle only, with at most half an interval tolerance for a gap.
    func x(_ time: Double) -> CGFloat? {
        guard time.isFinite, time >= candles[0].time - intervalSeconds / 2,
              time <= candles[candles.count - 1].time + intervalSeconds / 2 else { return nil }
        var low = 0, high = candles.count
        while low < high {
            let mid = (low + high) / 2
            if candles[mid].time < time { low = mid + 1 } else { high = mid }
        }
        let candidates = [low - 1, low].filter { candles.indices.contains($0) }
        guard let index = candidates.min(by: { abs(candles[$0].time - time) < abs(candles[$1].time - time) }),
              abs(candles[index].time - time) <= intervalSeconds / 2 else { return nil }
        return (CGFloat(index + layout.pad) + 0.5) * step
    }

    if !aboveCandles, let zone = geometry.oteZone {
        let left: CGFloat? = x(zone.boxStartTime) ?? (zone.boxStartTime < candles[0].time ? plot.minX : nil)
        if let left, zone.boxStartTime <= candles[candles.count - 1].time {
            let latest = geometry.liveCandle?.time ?? zone.boxEndTime
            let right = min(plot.maxX, (x(latest) ?? plot.maxX) + CGFloat(max(0, zone.extendRightBars ?? 0)) * step)
            let upper = priceY(max(zone.fib618, zone.fib786))
            let lower = priceY(min(zone.fib618, zone.fib786))
            let tint = analysisColor(zone.colors?.fillHex, fallback: .teal)
            if right > left {
                let box = CGRect(x: left, y: upper, width: right - left, height: lower - upper)
                clipped.fill(Path(box), with: .color(tint.opacity(0.12)))
                clipped.stroke(Path(box), with: .color(tint), style: StrokeStyle(lineWidth: 1, dash: zone.borderStyle == "dashed" ? [4, 3] : []))
                var fallbackLevels = [AnalysisLevel(tag: "0.618", price: zone.fib618, isHitLevel: false, lineStyle: "solid")]
                if let middle = zone.fib705, geometry.renderRules?.showMidLevel705 != false {
                    fallbackLevels.append(AnalysisLevel(tag: "0.705", price: middle, isHitLevel: false, lineStyle: "dashed"))
                }
                fallbackLevels.append(AnalysisLevel(tag: "0.786", price: zone.fib786, isHitLevel: false, lineStyle: "solid"))
                let levels = zone.levels ?? fallbackLevels
                for level in levels where level.price.isFinite {
                    if level.tag == "0.705" && geometry.renderRules?.showMidLevel705 == false { continue }
                    let y = priceY(level.price)
                    var line = Path()
                    line.move(to: CGPoint(x: left, y: y))
                    line.addLine(to: CGPoint(x: right, y: y))
                    clipped.stroke(line, with: .color(analysisColor(zone.colors?.line, fallback: tint)),
                                   style: StrokeStyle(lineWidth: level.isHitLevel == true ? 2 : 1,
                                                      dash: level.lineStyle == "dashed" ? [4, 3] : []))
                    clipped.draw(Text(level.tag).font(.system(size: 9, weight: .semibold)).foregroundColor(tint),
                                 at: CGPoint(x: right - 4, y: y - 6), anchor: .trailing)
                }
            }
        }
    }

    var breaks = geometry.breaks ?? []
    if let trigger = geometry.triggerBreak, !breaks.contains(where: { $0.id == trigger.id }) { breaks.append(trigger) }
    for item in breaks where (item.isTrigger == true || item.drawLayer == "above_candles") == aboveCandles {
        guard item.level.isFinite, let start = x(item.startTime), let end = x(item.endTime) else { continue }
        let color = analysisColor(item.colorHex, fallback: .green)
        let y = priceY(item.level)
        var line = Path()
        line.move(to: CGPoint(x: start, y: y))
        line.addLine(to: CGPoint(x: end, y: y))
        clipped.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: item.isTrigger == true ? 2 : 1, dash: item.lineStyle == "dashed" ? [4, 3] : []))
        if let label = item.badgeText ?? item.shortLabel {
            clipped.draw(Text(label).font(.system(size: 9, weight: .bold)).foregroundColor(color),
                         at: CGPoint(x: (start + end) / 2, y: y - 8))
        }
    }

    guard aboveCandles else { return }
    if let wave = geometry.wave, let start = x(wave.origin.time), let end = x(wave.extreme.time) {
        let color = analysisColor(wave.impulseGuideStyle?.colorHex, fallback: .teal)
        var line = Path()
        line.move(to: CGPoint(x: start, y: priceY(wave.origin.price)))
        line.addLine(to: CGPoint(x: end, y: priceY(wave.extreme.price)))
        clipped.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1, dash: wave.impulseGuideStyle?.dashed == false ? [] : [4, 3]))
        for anchor in [wave.origin, wave.extreme] {
            guard let cx = x(anchor.time) else { continue }
            let cy = priceY(anchor.price)
            clipped.stroke(Path(ellipseIn: CGRect(x: cx - 4, y: cy - 4, width: 8, height: 8)), with: .color(color), lineWidth: 1.5)
            if let label = anchor.badgeText {
                clipped.draw(Text(label).font(.system(size: 9, weight: .bold)).foregroundColor(color), at: CGPoint(x: cx, y: cy - 12))
            }
        }
    }
    for leg in geometry.waveLegs ?? [] {
        guard let start = x(leg.startTime), let end = x(leg.endTime),
              leg.startPrice.isFinite, leg.endPrice.isFinite else { continue }
        var line = Path()
        line.move(to: CGPoint(x: start, y: priceY(leg.startPrice)))
        line.addLine(to: CGPoint(x: end, y: priceY(leg.endPrice)))
        clipped.stroke(line, with: .color(analysisColor(leg.colorHex, fallback: .secondary).opacity(0.7)), lineWidth: 1)
    }
    for pivot in geometry.pivots ?? [] {
        guard let px = x(pivot.time), let label = pivot.label else { continue }
        clipped.draw(Text(label).font(.system(size: 9, weight: .semibold)).foregroundColor(analysisColor(pivot.colorHex, fallback: .secondary)),
                     at: CGPoint(x: px, y: priceY(pivot.price) - 10))
    }
    for callout in [geometry.powerCallouts?.impulse, geometry.powerCallouts?.pullback].compactMap({ $0 }) {
        guard let start = x(callout.startTime), let end = x(callout.endTime) else { continue }
        clipped.draw(Text(callout.label).font(.system(size: 9, weight: .bold)).foregroundColor(analysisColor(callout.textHex, fallback: .primary)),
                     at: CGPoint(x: (start + end) / 2, y: (priceY(callout.startPrice) + priceY(callout.endPrice)) / 2))
    }
}
