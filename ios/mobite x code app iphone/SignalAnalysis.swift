import SwiftUI
import CryptoKit
import os

// All chart coordinates in this API are Unix seconds; metadata timestamps are milliseconds.
nonisolated struct SignalAnalysisResponse: Codable {
    let ok: Bool
    let schemaVersion: String
    let timestampUnit: String
    let source: String?
    let isFrozenSnapshot: Bool?
    let confirmedAtMs: Double?
    let signal: AnalysisSignal
    let witness: AnalysisWitness?

    func trimmedForForwardSnapshot(confirmedAtMs: Double = Date().timeIntervalSince1970 * 1000) -> SignalAnalysisResponse {
        let compactWitness = witness.map {
            AnalysisWitness(
                status: $0.status,
                identificationStatus: $0.identificationStatus,
                symbol: $0.symbol,
                ticker: $0.ticker,
                timeframe: $0.timeframe,
                priceFormatted: $0.priceFormatted,
                actualDirection: $0.actualDirection,
                stableZoneId: $0.stableZoneId,
                reasonFa: $0.reasonFa,
                pendingOte: nil,
                conflictingOte: nil,
                alternativeZones: nil,
                candidateZones: nil,
                geometry: nil
            )
        }
        return SignalAnalysisResponse(
            ok: ok,
            schemaVersion: schemaVersion,
            timestampUnit: timestampUnit,
            source: source,
            isFrozenSnapshot: true,
            confirmedAtMs: confirmedAtMs,
            signal: signal,
            witness: compactWitness
        )
    }
}

nonisolated struct AnalysisConfluence: Codable {
    let marketSummaryFa: String?
    let noteFa: String?
}

nonisolated struct AnalysisSignal: Codable {
    let confluenceSummary: AnalysisConfluence?
    let signalId: String
    let stableZoneId: String?
    let symbol: String
    let ticker: String?
    let timeframe: String
    let tfLabel: String?
    let direction: String?
    let label: String?
    let status: String
    let zoneMatchStatus: String?
    let geometry: AnalysisGeometry?
}

nonisolated struct AnalysisWitness: Codable {
    let status: String
    let identificationStatus: String?
    let symbol: String?
    let ticker: String?
    let timeframe: String?
    let priceFormatted: String?
    let actualDirection: String?
    let stableZoneId: String?
    let reasonFa: String?
    let pendingOte: PendingOteAnalysis?
    let conflictingOte: WitnessZoneSummary?
    let alternativeZones: [WitnessZoneSummary]?
    let candidateZones: [WitnessZoneSummary]?
    let geometry: AnalysisGeometry?
}

nonisolated struct PendingOteAnalysis: Codable {
    let kind: String?
    let label: String?
    let direction: String?
    let fib618: Double?
    let fib786: Double?
    let distancePct: Double?

    var chartOverlay: ChartOverlay? {
        guard let first = fib618, let second = fib786,
              first.isFinite, second.isFinite, first > 0, second > 0, first != second,
              let direction, ["bullish", "bearish"].contains(direction) else { return nil }
        return ChartOverlay(zoneLow: min(first, second), zoneHigh: max(first, second),
                            fib618: first, fib786: second, isBuy: direction == "bullish")
    }
}

nonisolated struct WitnessZoneSummary: Codable {
    let stableZoneId: String?
    let kind: String?
    let scope: String?
    let label: String?
    let direction: String?
    let startTime: Double?
    let endTime: Double?
    let startPrice: Double?
    let endPrice: Double?
    let fib618: Double?
    let fib705: Double?
    let fib786: Double?
    let retracementPct: Double?

    var chartOverlay: ChartOverlay? {
        guard let first = fib618, let second = fib786,
              first.isFinite, second.isFinite, first > 0, second > 0, first != second,
              let direction, ["bullish", "bearish"].contains(direction) else { return nil }
        return ChartOverlay(zoneLow: min(first, second), zoneHigh: max(first, second),
                            fib618: first, fib786: second, isBuy: direction == "bullish")
    }

    func toFallbackGeometry() -> AnalysisGeometry? {
        guard let f618 = fib618, let f786 = fib786,
              f618.isFinite, f786.isFinite, f618 > 0, f786 > 0, f618 != f786,
              let st = startTime, let et = endTime, st.isFinite, et.isFinite, et >= st,
              let sp = startPrice, let ep = endPrice, sp.isFinite, ep.isFinite else {
            return nil
        }
        let wave = AnalysisWave(
            origin: AnalysisAnchor(time: st, price: sp, badgeText: "ORIGIN"),
            extreme: AnalysisAnchor(time: et, price: ep, badgeText: nil),
            impulseGuideStyle: AnalysisGuideStyle(dashed: true, colorHex: "#9333EA")
        )
        let zone = AnalysisZone(
            stableZoneId: stableZoneId,
            label: label ?? "OTE",
            direction: direction,
            boxStartTime: et,
            boxEndTime: et,
            extendRightBars: 24,
            fib618: f618,
            fib705: fib705 ?? (f618 + f786) / 2,
            fib786: f786,
            borderStyle: "dashed",
            levels: nil,
            colors: nil
        )
        return AnalysisGeometry(
            viewport: nil,
            wave: wave,
            oteZone: zone,
            triggerBreak: nil,
            breaks: nil,
            pivots: nil,
            waveLegs: nil,
            powerCallouts: nil,
            renderRules: nil,
            liveCandle: nil,
            powerComparison: nil,
            trendlineBreak: nil
        )
    }
}

nonisolated struct AnalysisTrendlineBreak: Codable, Hashable {
    var isPreview: Bool? = nil
    let direction: String
    let startTime: Double
    let startPrice: Double
    let touchTime: Double
    let touchPrice: Double
    let breakTime: Double
    let breakPrice: Double
    let endTime: Double
    let endPrice: Double
    let touches: Int?
    let bodyConfirmed: Bool?
    let label: String?
    let badgeTextFa: String?
    let colorHex: String?
}

nonisolated struct AnalysisGeometry: Codable {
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
    let powerComparison: AnalysisPower?
    var structuralFib: StructuralFib? = nil
    var trendlineBreak: AnalysisTrendlineBreak? = nil

    nonisolated func resolvedTrendlineBreak(in candles: [Candle], intervalSeconds: Double = 300, includePreview: Bool = false) -> AnalysisTrendlineBreak? {
        let tol = max(intervalSeconds, 1) * 0.5
        // Keep the server result when it already starts at wave.extreme, or when wave.extreme itself is outside local history.
        if let trendlineBreak {
            guard let wave, abs(trendlineBreak.startTime - wave.extreme.time) > tol,
                  let first = candles.first, first.time <= wave.extreme.time + tol else { return trendlineBreak }
        }
        guard candles.count >= 12 else { return trendlineBreak }
        if let wave = self.wave,
           let extIdx = candles.firstIndex(where: { abs($0.time - wave.extreme.time) <= tol }) {
            let oriIdx = candles.firstIndex(where: { abs($0.time - wave.origin.time) <= tol }) ?? 0
            guard oriIdx < extIdx else { return trendlineBreak }
            let dir = self.oteZone?.direction ?? (wave.origin.price < wave.extreme.price ? "bullish" : "bearish")
            return LocalStructureOverlay.detectPullbackTrendlineBreak(
                candles: candles,
                direction: dir,
                originIndex: oriIdx,
                extremeIndex: extIdx,
                originPrice: wave.origin.price,
                extremePrice: wave.extreme.price,
                includePreview: includePreview && oteZone != nil
            )
        }
        return trendlineBreak
    }
}

// A chart reference only. Keep the executable signal and its risk levels unchanged.
nonisolated struct StructuralFib: Codable {
    let origin: AnalysisAnchor
    let extreme: AnalysisAnchor
    let label: String
    var fib618: Double { extreme.price + (origin.price - extreme.price) * 0.618 }
    var fib786: Double { extreme.price + (origin.price - extreme.price) * 0.786 }

    static func resolve(_ geometry: AnalysisGeometry, candles: [Candle]) -> StructuralFib? {
        guard let wave = geometry.wave, let zone = geometry.oteZone,
              let direction = zone.direction, ["bullish", "bearish"].contains(direction),
              let first = candles.first, let last = candles.last else { return nil }
        let up = direction == "bullish"
        var events = geometry.breaks ?? []
        if let trigger = geometry.triggerBreak, !events.contains(where: { $0.id == trigger.id }) {
            events.append(trigger)
        }
        let relevant = events.filter {
            $0.bodyConfirmed == true && $0.isInternal != true &&
            ($0.shortLabel == "CH M" || $0.shortLabel == "BOS") &&
            $0.endTime <= wave.extreme.time && $0.startTime < $0.endTime
        }.sorted { $0.endTime > $1.endTime }
        for event in relevant {
            if event.direction != direction {
                if event.shortLabel == "CH M" { break }
                continue
            }
            guard event.startTime >= first.time, event.endTime <= last.time,
                  let pivot = candles.firstIndex(where: { $0.time == event.startTime }),
                  let broken = candles.firstIndex(where: { $0.time == event.endTime }),
                  pivot < broken,
                  up ? candles[broken].close > event.level : candles[broken].close < event.level
            else { continue }
            let launch = candles[(pivot + 1)...broken]
            guard let start = up ? launch.min(by: { $0.low < $1.low }) : launch.max(by: { $0.high < $1.high }) else { continue }
            let origin = up ? start.low : start.high
            var end = candles[broken]
            var price = up ? end.high : end.low
            guard origin > 0, up ? price > origin : price < origin else { continue }
            // Freeze the leg at the first 61.8% retracement. A later extension is another wave.
            for bar in candles.dropFirst(broken + 1) {
                let retracement = price + (origin - price) * 0.618
                if up ? bar.low <= retracement : bar.high >= retracement { break }
                if up ? bar.high >= price : bar.low <= price {
                    end = bar
                    price = up ? bar.high : bar.low
                }
            }
            guard start.time < end.time, start.time <= wave.origin.time,
                  end.time >= wave.extreme.time,
                  up ? origin <= wave.origin.price : origin >= wave.origin.price,
                  !candles.dropFirst(broken + 1).contains(where: { up ? $0.close < origin : $0.close > origin })
            else { continue }
            if abs(origin - wave.origin.price) < 1e-10 && abs(price - wave.extreme.price) < 1e-10 { continue }
            return StructuralFib(origin: AnalysisAnchor(time: start.time, price: origin, badgeText: nil),
                                 extreme: AnalysisAnchor(time: end.time, price: price, badgeText: nil),
                                 label: event.shortLabel == "CH M" ? "CH M" : "BOS")
        }
        return nil
    }
}

nonisolated struct AnalysisPower: Codable {
    let impulsePower: Double?
    let pullbackPower: Double?
    let powerRatio: Double?
    let grade: String?
}

nonisolated struct AnalysisViewport: Codable {
    let fromTime: Double
    let toTime: Double
    let visibleBarCount: Int?
    let rightPadBars: Int?
    let zoom: String?
    let paddedMinPrice: Double?
    let paddedMaxPrice: Double?
    let yPaddingRatio: Double?
}
nonisolated struct AnalysisLiveCandle: Codable {
    let time: Double
    let close: Double?
    let retracementPct: Double?
    let touchLevelCode: String?
}
nonisolated struct AnalysisAnchor: Codable {
    let time: Double
    let price: Double
    let badgeText: String?
    var hasLiquiditySweep: Bool? = nil
    var sweepPrice: Double? = nil
    var sweepTime: Double? = nil
    var liqBadgeText: String? = nil
}
nonisolated struct AnalysisWave: Codable {
    let origin: AnalysisAnchor
    let extreme: AnalysisAnchor
    let impulseGuideStyle: AnalysisGuideStyle?
}
nonisolated struct AnalysisGuideStyle: Codable {
    let dashed: Bool?
    let colorHex: String?
}
nonisolated struct AnalysisZone: Codable {
    let stableZoneId: String?
    let label: String?
    let direction: String?
    let boxStartTime: Double
    let boxEndTime: Double
    let extendRightBars: Int?
    let fib618: Double
    let fib705: Double?
    let fib786: Double
    let borderStyle: String?
    let levels: [AnalysisLevel]?
    let colors: AnalysisColors?
    var hasOriginLiquiditySweep: Bool? = nil
    var originSweepPrice: Double? = nil
    var originSweepTime: Double? = nil
    var originHunt: OriginHunt? = nil
    var returnHunt: Bool? = nil
    var returnTime: Double? = nil
    var returnTurnTime: Double? = nil
    var returnPrice: Double? = nil
}
nonisolated struct AnalysisLevel: Codable {
    let tag: String
    let price: Double
    let isHitLevel: Bool?
    let lineStyle: String?
}
nonisolated struct AnalysisColors: Codable {
    let line: String?
    let fillHex: String?
    let text: String?
}
nonisolated struct AnalysisBreak: Codable {
    let id: String
    let shortLabel: String?
    let badgeText: String?
    let level: Double
    let startTime: Double
    let endTime: Double
    let isTrigger: Bool?
    let lineStyle: String?
    let colorHex: String?
    var direction: String? = nil
    var bodyConfirmed: Bool? = nil
    var isInternal: Bool? = nil
    let drawLayer: String?
}
nonisolated struct AnalysisPivot: Codable {
    let time: Double
    let price: Double
    let label: String?
    let type: String?
    let colorHex: String?
}
nonisolated struct AnalysisLeg: Codable {
    let startTime: Double
    let endTime: Double
    let startPrice: Double
    let endPrice: Double
    let power: Double?
    let isSignalImpulse: Bool?
    let isSignalPullback: Bool?
    let colorHex: String?
}
nonisolated struct AnalysisCallouts: Codable {
    let impulse: AnalysisCallout?
    let pullback: AnalysisCallout?
}
nonisolated struct AnalysisCallout: Codable {
    let label: String
    var value: Double? = nil
    let startTime: Double
    let endTime: Double
    let startPrice: Double
    let endPrice: Double
    let textHex: String?
    let bgHex: String?
    let borderHex: String?
}
nonisolated struct AnalysisRules: Codable {
    let showMidLevel705: Bool?
    let hideWaveLegPowerWhenCalloutPresent: Bool?
    let liveCandleHighlightColorHex: String?
    let palette: AnalysisPalette?
}
nonisolated struct AnalysisPalette: Codable {
    let text: String?
    let line: String?
    let fillHex: String?
    let pillBg: String?
    let pillBorder: String?
}

// MARK: - Live pair confluence (/api/confluence)

/// Server-side live structure snapshot for a symbol's witnesses (including
/// its BTC/USDT pair). Used by the paired chart so every timeframe can show
/// the server's current OTE zone / trend even when no active signal exists.
nonisolated struct PairConfluenceSnapshot: Codable {
    let symbol: String?
    let timeframe: String?
    let primaryDirection: String?
    let primaryInOte: Bool?
    let witnesses: [PairConfluenceWitness]
    let alignedCount: Int?
    let totalCount: Int?
    let updatedAt: Double?
}

nonisolated struct PairConfluenceWitness: Codable {
    let symbol: String
    let ticker: String?
    let faName: String?
    let role: String?
    let relation: String?
    let trend: String?
    let price: Double?
    let ote: PairConfluenceZone?
    let pendingOte: PairConfluenceZone?
    let aligned: Bool?
    let strongOte: Bool?
    let verdictFa: String?
    let geometry: AnalysisGeometry?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try container.decode(String.self, forKey: .symbol)
        ticker = try container.decodeIfPresent(String.self, forKey: .ticker)
        faName = try container.decodeIfPresent(String.self, forKey: .faName)
        role = try container.decodeIfPresent(String.self, forKey: .role)
        relation = try container.decodeIfPresent(String.self, forKey: .relation)
        trend = try container.decodeIfPresent(String.self, forKey: .trend)
        price = try container.decodeIfPresent(Double.self, forKey: .price)
        ote = try container.decodeIfPresent(PairConfluenceZone.self, forKey: .ote)
        pendingOte = try container.decodeIfPresent(PairConfluenceZone.self, forKey: .pendingOte)
        aligned = try container.decodeIfPresent(Bool.self, forKey: .aligned)
        strongOte = try container.decodeIfPresent(Bool.self, forKey: .strongOte)
        verdictFa = try container.decodeIfPresent(String.self, forKey: .verdictFa)
        // Decode geometry lossily so a malformed nested field does not drop the entire confluence snapshot.
        do {
            geometry = try container.decodeIfPresent(AnalysisGeometry.self, forKey: .geometry)
        } catch {
            #if DEBUG
            print("[PairConfluence] geometry decode failed for \(symbol): \(error)")
            #endif
            geometry = nil
        }
    }
}

nonisolated struct PairConfluenceZone: Codable {
    let kind: String?
    let scope: String?
    let label: String?
    let direction: String?
    let startPrice: Double?
    let endPrice: Double?
    let fib618: Double?
    let fib786: Double?
    let retracementPct: Double?

    var chartOverlay: ChartOverlay? {
        guard let f618 = fib618, let f786 = fib786,
              f618.isFinite, f786.isFinite, f618 > 0, f786 > 0, f618 != f786 else { return nil }
        let resolvedDirection = direction
            ?? (startPrice.flatMap { sp in endPrice.map { $0 > sp ? "bullish" : "bearish" } })
        guard let resolvedDirection, ["bullish", "bearish"].contains(resolvedDirection) else { return nil }
        return ChartOverlay(
            zoneLow: min(f618, f786),
            zoneHigh: max(f618, f786),
            fib618: f618,
            fib786: f786,
            isBuy: resolvedDirection == "bullish"
        )
    }
}

enum PairConfluenceService {
    private actor Cache {
        private var entries: [String: (snapshot: PairConfluenceSnapshot, savedAt: Date)] = [:]

        func get(_ key: String) -> PairConfluenceSnapshot? {
            guard let entry = entries[key], Date().timeIntervalSince(entry.savedAt) < 15 else { return nil }
            return entry.snapshot
        }

        func set(_ key: String, _ snapshot: PairConfluenceSnapshot) {
            entries[key] = (snapshot, Date())
            if entries.count > 32 {
                entries = entries.filter { Date().timeIntervalSince($0.value.savedAt) < 60 }
            }
        }
    }

    private static let cache = Cache()
    private static let session: URLSession = AppNetwork.session

    static func fetch(baseURL: String, symbol: String, timeframe: String) async -> PairConfluenceSnapshot? {
        let trimmed = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty, !symbol.isEmpty else { return nil }
        let key = "\(trimmed)|\(symbol.uppercased())|\(timeframe)"
        if let hit = await cache.get(key) { return hit }
        guard var comps = URLComponents(string: trimmed + "/api/confluence") else { return nil }
        comps.queryItems = [
            URLQueryItem(name: "symbol", value: symbol),
            URLQueryItem(name: "interval", value: timeframe)
        ]
        guard let url = comps.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            let snapshot = try JSONDecoder().decode(PairConfluenceSnapshot.self, from: data)
            await cache.set(key, snapshot)
            return snapshot
        } catch {
            #if DEBUG
            if !(error is CancellationError) {
                print("[PairConfluence] fetch/decode failed for \(symbol) \(timeframe): \(error)")
            }
            #endif
            return nil
        }
    }
}

enum SignalAnalysisService {
    private static let pathDisallowedChars = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
    private static let slashSet = CharacterSet(charactersIn: "/")
    private static let posixOneDecimalStyle = FloatingPointFormatStyle<Double>.number
        .locale(Locale(identifier: "en_US_POSIX"))
        .precision(.fractionLength(1))

    private actor LiveCache {
        struct Entry {
            let response: SignalAnalysisResponse
            let savedAt: Date
        }
        struct InFlightEntry {
            let token: UUID
            let task: Task<SignalAnalysisResponse, Error>
        }
        private var entries: [String: Entry] = [:]
        private var inFlight: [String: InFlightEntry] = [:]
        private var lastPrefetch: [String: Date] = [:]
        private var lastDiskWrite: [String: Date] = [:]
        private var writesSincePrune = 0
        private let cacheDecoder = JSONDecoder()

        private static var snapshotDirectory: URL {
            URL.cachesDirectory
                .appending(path: "StructuraCache", directoryHint: .isDirectory)
                .appending(path: "SignalAnalysisSnapshot", directoryHint: .isDirectory)
        }

        /// SHA-256 hex guarantees fixed 69-byte filenames (never hits APFS 255-byte limit).
        private static func snapshotFileURL(for key: String) -> URL {
            let digest = SHA256.hash(data: Data(key.utf8))
            let hex = digest.map { String(format: "%02x", $0) }.joined()
            return snapshotDirectory.appending(path: "\(hex).json")
        }

        private func trimEntries() {
            while entries.count > 96,
                  let oldest = entries.min(by: { $0.value.savedAt < $1.value.savedAt })?.key {
                entries.removeValue(forKey: oldest)
            }
        }

        func get(_ key: String) -> SignalAnalysisResponse? {
            guard let entry = entries[key], Date().timeIntervalSince(entry.savedAt) < 30 else {
                return nil
            }
            return entry.response
        }

        func getLastKnown(_ key: String) -> SignalAnalysisResponse? {
            if let entry = entries[key] {
                return entry.response
            }
            let url = Self.snapshotFileURL(for: key)
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? cacheDecoder.decode(SignalAnalysisResponse.self, from: data) else {
                return nil
            }
            entries[key] = Entry(response: decoded, savedAt: Date.distantPast)
            trimEntries()
            return decoded
        }

        func set(_ key: String, response: SignalAnalysisResponse) {
            entries[key] = Entry(response: response, savedAt: Date())
            trimEntries()
            persistSnapshot(key: key, response: response)
        }

        private func persistSnapshot(key: String, response: SignalAnalysisResponse) {
            let now = Date()
            if let last = lastDiskWrite[key], now.timeIntervalSince(last) < 30 {
                return
            }
            lastDiskWrite[key] = now
            if lastDiskWrite.count > 64 {
                lastDiskWrite = lastDiskWrite.filter { now.timeIntervalSince($0.value) < 180 }
            }
            let dir = Self.snapshotDirectory
            let fileURL = Self.snapshotFileURL(for: key)
            writesSincePrune += 1
            let shouldPrune = writesSincePrune >= 10
            if shouldPrune { writesSincePrune = 0 }
            Task.detached(priority: .utility) {
                guard let data = try? JSONEncoder().encode(response) else { return }
                let fm = FileManager.default
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try? data.write(to: fileURL, options: .atomic)
                if shouldPrune,
                   let files = try? fm.contentsOfDirectory(
                       at: dir,
                       includingPropertiesForKeys: [.contentModificationDateKey],
                       options: .skipsHiddenFiles
                   ), files.count > 96 {
                    let sorted = files.sorted { lhs, rhs in
                        let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                        let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                        return lDate < rDate
                    }
                    for obsolete in sorted.prefix(files.count - 96) {
                        try? fm.removeItem(at: obsolete)
                    }
                }
            }
        }

        func shouldPrefetch(_ key: String) -> Bool {
            if get(key) != nil || inFlight[key] != nil { return false }
            let now = Date()
            if let last = lastPrefetch[key], now.timeIntervalSince(last) < 25 {
                return false
            }
            lastPrefetch[key] = now
            if lastPrefetch.count > 64 {
                lastPrefetch = lastPrefetch.filter { now.timeIntervalSince($0.value) < 60 }
            }
            return true
        }

        func task(for key: String, bypassCache: Bool, create: @escaping @Sendable () async throws -> SignalAnalysisResponse) -> Task<SignalAnalysisResponse, Error> {
            if !bypassCache, let existing = inFlight[key] {
                return existing.task
            }
            // Cancel any superseded task so an older response can never win.
            if let previous = inFlight[key] {
                previous.task.cancel()
            }
            let token = UUID()
            let created = Task {
                defer { clearInFlight(key, token: token) }
                let response = try await create()
                if isCurrent(key, token: token) {
                    set(key, response: response)
                }
                return response
            }
            inFlight[key] = InFlightEntry(token: token, task: created)
            return created
        }

        private func isCurrent(_ key: String, token: UUID) -> Bool {
            inFlight[key]?.token == token
        }

        private func clearInFlight(_ key: String, token: UUID) {
            if inFlight[key]?.token == token {
                inFlight.removeValue(forKey: key)
            }
        }
    }

    private static let cache = LiveCache()
    private static let session: URLSession = AppNetwork.session

    static func cachedLive(baseURL: String, signalID: String, wide: Bool = false) async -> SignalAnalysisResponse? {
        await cache.get("\(baseURL)|\(signalID)|\(wide)")
    }

    static func lastKnownLive(baseURL: String, signalID: String, wide: Bool = false) async -> SignalAnalysisResponse? {
        if let hit = await cache.getLastKnown("\(baseURL)|\(signalID)|\(wide)") {
            return hit
        }
        if wide {
            return await cache.getLastKnown("\(baseURL)|\(signalID)|false")
        }
        return nil
    }

    static func prefetchLive(baseURL: String, signalID: String, symbol: String, timeframe: String) async {
        let cacheKey = "\(baseURL)|\(signalID)|false"
        guard await cache.shouldPrefetch(cacheKey) else { return }
        _ = try? await loadLive(baseURL: baseURL, signalID: signalID, symbol: symbol, timeframe: timeframe, wide: false)
    }

    static func loadLive(baseURL: String, signalID: String, symbol: String, timeframe: String, wide: Bool, bypassCache: Bool = false) async throws -> SignalAnalysisResponse {
        let cacheKey = "\(baseURL)|\(signalID)|\(wide)"
        if !bypassCache, let hit = await cache.get(cacheKey) {
            return hit
        }
        let sharedTask = await cache.task(for: cacheKey, bypassCache: bypassCache) {
            try await fetchLiveRemote(baseURL: baseURL, signalID: signalID, symbol: symbol, timeframe: timeframe, wide: wide)
        }
        return try await withTaskCancellationHandler {
            try await sharedTask.value
        } onCancel: {
            // Keep shared prefetch/load alive if another view awaits it, or let it complete naturally.
        }
    }

    private static func fetchLiveRemote(baseURL: String, signalID: String, symbol: String, timeframe: String, wide: Bool) async throws -> SignalAnalysisResponse {
        guard var components = URLComponents(string: baseURL),
              let encodedID = signalID.addingPercentEncoding(withAllowedCharacters: pathDisallowedChars) else {
            throw AnalysisError.unavailable
        }
        let prefix = components.percentEncodedPath.trimmingCharacters(in: slashSet)
        components.percentEncodedPath = (prefix.isEmpty ? "" : "/" + prefix) + "/api/v1/signals/" + encodedID + "/analysis"
        components.queryItems = [URLQueryItem(name: "mode", value: "live")]
        if wide { components.queryItems?.append(URLQueryItem(name: "zoom", value: "out")) }
        guard let url = components.url else { throw AnalysisError.unavailable }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData

        var lastError: Error = AnalysisError.unavailable
        for attempt in 0..<2 {
            if attempt > 0 {
                try? await Task.sleep(for: .milliseconds(500))
                try Task.checkCancellation()
            }
            do {
                let (data, response) = try await session.data(for: request)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse else { throw AnalysisError.unavailable }
                if (502...504).contains(http.statusCode), attempt == 0 {
                    lastError = AnalysisError.server(http.statusCode)
                    continue
                }
                if http.statusCode == 404 {
                    throw AnalysisError.expiredOnServer
                }
                guard (200...299).contains(http.statusCode) else { throw AnalysisError.server(http.statusCode) }
                let result: SignalAnalysisResponse
                do {
                    result = try await Task.detached(priority: .userInitiated) {
                        try JSONDecoder().decode(SignalAnalysisResponse.self, from: data)
                    }.value
                } catch {
                    throw AnalysisError.invalidResponse
                }
                guard result.ok, result.schemaVersion == "1.0", result.timestampUnit == "unix_seconds",
                      result.isFrozenSnapshot != true, result.signal.signalId == signalID,
                      result.signal.symbol == symbol, result.signal.timeframe == timeframe,
                      result.signal.status == "available", result.signal.zoneMatchStatus == "exact",
                      let id = result.signal.stableZoneId, !id.isEmpty,
                      let geometry = result.signal.geometry, geometry.oteZone?.stableZoneId == id,
                      !wide || geometry.viewport?.zoom == "out" else {
                    throw AnalysisError.unavailable
                }
                return result
            } catch let error as CancellationError {
                throw error
            } catch let urlError as URLError where urlError.code == .cancelled {
                throw urlError
            } catch let urlError as URLError where attempt == 0 && (
                urlError.code == .networkConnectionLost ||
                urlError.code == .cannotConnectToHost
            ) {
                lastError = urlError
                continue
            } catch {
                throw error
            }
        }
        throw lastError
    }

    private actor FrozenMemoryCache {
        private var entries: [String: SignalAnalysisResponse] = [:]
        private var order: [String] = []
        private var cleanedLegacyDisk = false
        private var writesSincePrune = 0
        private let cacheDecoder = JSONDecoder()

        private static var snapshotDirectory: URL {
            URL.cachesDirectory
                .appending(path: "StructuraCache", directoryHint: .isDirectory)
                .appending(path: "FrozenAnalysisSnapshot", directoryHint: .isDirectory)
        }

        private static func snapshotFileURL(for signalID: String) -> URL {
            let digest = SHA256.hash(data: Data(signalID.utf8))
            let hex = digest.map { String(format: "%02x", $0) }.joined()
            return snapshotDirectory.appending(path: "\(hex).json")
        }

        func get(_ signalID: String) -> SignalAnalysisResponse? {
            cleanupLegacyIfNeeded()
            if let hit = entries[signalID] { return hit }
            let url = Self.snapshotFileURL(for: signalID)
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? cacheDecoder.decode(SignalAnalysisResponse.self, from: data) else {
                return nil
            }
            entries[signalID] = decoded
            order.removeAll { $0 == signalID }
            order.append(signalID)
            trimMemory()
            return decoded
        }

        func set(_ response: SignalAnalysisResponse, for signalID: String) {
            cleanupLegacyIfNeeded()
            entries[signalID] = response
            order.removeAll { $0 == signalID }
            order.append(signalID)
            trimMemory()
            let dir = Self.snapshotDirectory
            let fileURL = Self.snapshotFileURL(for: signalID)
            writesSincePrune += 1
            let shouldPrune = writesSincePrune >= 8
            if shouldPrune { writesSincePrune = 0 }
            Task.detached(priority: .utility) {
                guard let data = try? JSONEncoder().encode(response) else { return }
                let fm = FileManager.default
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try? data.write(to: fileURL, options: .atomic)
                if shouldPrune,
                   let files = try? fm.contentsOfDirectory(
                       at: dir,
                       includingPropertiesForKeys: [.contentModificationDateKey],
                       options: .skipsHiddenFiles
                   ), files.count > 48 {
                    let sorted = files.sorted { lhs, rhs in
                        let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                        let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                        return lDate < rDate
                    }
                    for obsolete in sorted.prefix(files.count - 48) {
                        try? fm.removeItem(at: obsolete)
                    }
                }
            }
        }

        private func trimMemory() {
            while order.count > 24 {
                let oldest = order.removeFirst()
                entries.removeValue(forKey: oldest)
            }
        }

        private func cleanupLegacyIfNeeded() {
            guard !cleanedLegacyDisk else { return }
            cleanedLegacyDisk = true
            let caches = URL.cachesDirectory
            try? FileManager.default.removeItem(at: caches.appending(path: "FrozenAnalysis", directoryHint: .isDirectory))
            try? FileManager.default.removeItem(at: caches.appending(path: "TradeOutcomeCandles", directoryHint: .isDirectory))
        }
    }

    private static let frozenCache = FrozenMemoryCache()

    static func cachedFrozen(signalID: String) async -> SignalAnalysisResponse? {
        await frozenCache.get(signalID)
    }

    static func storeFrozenInMemory(_ response: SignalAnalysisResponse, signalID: String) async {
        await frozenCache.set(response, for: signalID)
    }

    /// Analysis frozen for an open forward trade; kept in RAM only (zero persistent disk bloat).
    static func loadFrozen(baseURL: String, signalID: String) async throws -> SignalAnalysisResponse {
        if let hit = await frozenCache.get(signalID) {
            return hit
        }
        guard var components = URLComponents(string: baseURL),
              let encodedID = signalID.addingPercentEncoding(withAllowedCharacters: pathDisallowedChars) else {
            throw AnalysisError.unavailable
        }
        let prefix = components.percentEncodedPath.trimmingCharacters(in: slashSet)
        components.percentEncodedPath = (prefix.isEmpty ? "" : "/" + prefix) + "/api/v1/signals/" + encodedID + "/analysis"
        components.queryItems = [URLQueryItem(name: "mode", value: "snapshot")]
        guard let url = components.url else { throw AnalysisError.unavailable }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let result = await Task.detached(priority: .userInitiated, operation: {
                  validatedFrozen(data, signalID: signalID)
              }).value else {
            throw AnalysisError.unavailable
        }
        await frozenCache.set(result, for: signalID)
        return result
    }

    nonisolated private static func validatedFrozen(_ data: Data, signalID: String) -> SignalAnalysisResponse? {
        guard let result = try? JSONDecoder().decode(SignalAnalysisResponse.self, from: data),
              result.ok, result.schemaVersion == "1.0", result.timestampUnit == "unix_seconds",
              result.signal.signalId == signalID,
              result.signal.status == "available", result.signal.geometry != nil else { return nil }
        return result
    }

    enum AnalysisError: LocalizedError, Equatable {
        case unavailable
        case expiredOnServer
        case server(Int)
        case invalidResponse

        var errorDescription: String? {
            switch self {
            case .unavailable:
                return "سرور مختصات دقیق همین سیگنال را تأیید نکرد."
            case .expiredOnServer:
                return "این سیگنال هم‌اکنون از لیست فعال OTE سرور خارج شده است؛ ساختار زنده بازار و محدودهٔ OTE ثبت‌شده روی چارت نمایش داده می‌شود."
            case .server(let status):
                return "درخواست تحلیل به سرور ناموفق بود (HTTP \(status))."
            case .invalidResponse:
                return "قالب پاسخ تحلیل سرور قابل خواندن نیست."
            }
        }
    }

    private struct ChartStructureResponse: Codable {
        let ok: Bool
        let schemaVersion: String?
        let timestampUnit: String?
        let symbol: String?
        let timeframe: String?
        let geometry: AnalysisGeometry?
    }

    private actor StructureCache {
        private struct Entry {
            let geometry: AnalysisGeometry
            let savedAt: Date
        }
        private var entries: [String: Entry] = [:]
        private var unsupportedBases: [String: Date] = [:]
        private var inFlight: [String: Task<AnalysisGeometry?, Never>] = [:]

        func isUnsupported(_ baseURL: String) -> Bool {
            guard let at = unsupportedBases[baseURL] else { return false }
            if Date().timeIntervalSince(at) < 300 { return true }
            unsupportedBases.removeValue(forKey: baseURL)
            return false
        }

        func markUnsupported(_ baseURL: String) {
            if unsupportedBases.count >= 128 {
                unsupportedBases = unsupportedBases.filter { Date().timeIntervalSince($0.value) < 300 }
            }
            unsupportedBases[baseURL] = Date()
        }

        func get(_ key: String) -> AnalysisGeometry? {
            guard let entry = entries[key], Date().timeIntervalSince(entry.savedAt) < 18 else {
                return nil
            }
            return entry.geometry
        }

        func getLastKnown(_ key: String) -> AnalysisGeometry? {
            entries[key]?.geometry
        }

        func set(_ key: String, geometry: AnalysisGeometry) {
            entries[key] = Entry(geometry: geometry, savedAt: Date())
            if entries.count > 64, let oldest = entries.min(by: { $0.value.savedAt < $1.value.savedAt })?.key {
                entries.removeValue(forKey: oldest)
            }
        }

        func task(for key: String, bypassCache: Bool, create: @escaping @Sendable () async -> AnalysisGeometry?) -> Task<AnalysisGeometry?, Never> {
            if !bypassCache, let existing = inFlight[key] {
                return existing
            }
            let created = Task {
                defer { inFlight.removeValue(forKey: key) }
                let geom = await create()
                if let geom { set(key, geometry: geom) }
                return geom
            }
            inFlight[key] = created
            return created
        }
    }

    private static let structureCache = StructureCache()

    static func cachedSymbolStructure(baseURL: String, symbol: String, timeframe: String, allowActiveOte: Bool) async -> AnalysisGeometry? {
        let key = "\(baseURL)|\(symbol)|\(timeframe)|\(allowActiveOte ? 1 : 0)"
        return await structureCache.getLastKnown(key)
    }

    /// Fetches live market structure geometry (BOS/CHoCH breaks, pivots, Wave Power)
    /// for any symbol+timeframe from `/api/v1/chart/structure`.
    /// Returns `nil` silently if the server does not yet support the endpoint or fails transiently.
    static func loadSymbolStructure(
        baseURL: String,
        symbol: String,
        timeframe: String,
        allowActiveOte: Bool,
        bypassCache: Bool = false
    ) async -> AnalysisGeometry? {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty else { return nil }
        let key = "\(trimmedBase)|\(symbol)|\(timeframe)|\(allowActiveOte ? 1 : 0)"
        if await structureCache.isUnsupported(key) { return nil }
        if !bypassCache, let hit = await structureCache.get(key) {
            return hit
        }
        let shared = await structureCache.task(for: key, bypassCache: bypassCache) {
            guard var components = URLComponents(string: trimmedBase) else { return nil }
            let prefix = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            components.percentEncodedPath = (prefix.isEmpty ? "" : "/" + prefix) + "/api/v1/chart/structure"
            components.queryItems = [
                URLQueryItem(name: "symbol", value: symbol),
                URLQueryItem(name: "interval", value: timeframe),
                URLQueryItem(name: "includeZone", value: allowActiveOte ? "1" : "0")
            ]
            guard let url = components.url else { return nil }
            var request = URLRequest(url: url)
            request.timeoutInterval = 14
            request.cachePolicy = .reloadIgnoringLocalCacheData
            guard let (data, response) = try? await session.data(for: request),
                  let http = response as? HTTPURLResponse else {
                return nil
            }
            if http.statusCode == 404 || http.statusCode == 405 {
                await structureCache.markUnsupported(key)
                return nil
            }
            guard (200...299).contains(http.statusCode),
                  let decoded = try? JSONDecoder().decode(ChartStructureResponse.self, from: data),
                  decoded.ok,
                  let geom = decoded.geometry else {
                return nil
            }
            return geom
        }
        return await shared.value
    }
}

/// On-device market structure + Wave Power fallback analyzer used ONLY when the server
/// cannot provide analysis (e.g. an expired signal before `/api/v1/chart/structure` is deployed).
/// Computes alternating swing pivots, confirmed BOS/CHoCH breaks, and exact v41 Wave Power.
enum LocalStructureOverlay {
    nonisolated static func analyze(candles: [Candle]) -> AnalysisGeometry? {
        let n = candles.count
        guard n >= 40 else { return nil }

        // Require meaningful live price movement so flat/weekend/holiday tick runs never emit fake structure or 0.1 callouts.
        let activityStart = max(1, n - 200)
        var nonFlatCount = 0
        for i in activityStart..<n {
            if candles[i].high > candles[i].low || candles[i].close != candles[i - 1].close {
                nonFlatCount += 1
            }
        }
        guard nonFlatCount >= 25 else { return nil }

        // 1. ATR(14) median % for Brownian Wave Power normalization
        var tr = [Double](repeating: 0, count: n)
        tr[0] = max(0, candles[0].high - candles[0].low)
        for i in 1..<n {
            let hl = candles[i].high - candles[i].low
            let hc = abs(candles[i].high - candles[i - 1].close)
            let lc = abs(candles[i].low - candles[i - 1].close)
            tr[i] = max(hl, max(hc, lc))
        }
        var atr = [Double](repeating: 0, count: n)
        let period = 14
        var sum = 0.0
        for i in 0..<n {
            sum += tr[i]
            if i >= period { sum -= tr[i - period] }
            atr[i] = i >= period - 1 ? sum / Double(period) : sum / Double(i + 1)
        }
        var ratios: [Double] = []
        for i in max(0, n - 400)..<n where candles[i].close > 0 && atr[i] > 0 {
            ratios.append(atr[i] / candles[i].close)
        }
        ratios.sort()
        let normBase = max(ratios.isEmpty ? 0.02 : ratios[ratios.count / 2], 0.0005)

        // 2. Alternating major swing highs / lows (window = 4 bars each side)
        struct RawPivot { let index: Int; let time: Double; let price: Double; let isHigh: Bool }
        let win = 4
        var candidates: [RawPivot] = []
        if n > win * 2 + 1 {
            for i in win..<(n - win) {
                var isH = true
                var isL = true
                let h = candles[i].high
                let l = candles[i].low
                for k in (i - win)...(i + win) where k != i {
                    if candles[k].high >= h { isH = false }
                    if candles[k].low <= l { isL = false }
                    if !isH && !isL { break }
                }
                if isH { candidates.append(RawPivot(index: i, time: candles[i].time, price: h, isHigh: true)) }
                if isL { candidates.append(RawPivot(index: i, time: candles[i].time, price: l, isHigh: false)) }
            }
        }
        var swings: [RawPivot] = []
        for p in candidates {
            if let prev = swings.last {
                if prev.isHigh == p.isHigh {
                    if (p.isHigh && p.price >= prev.price) || (!p.isHigh && p.price <= prev.price) {
                        swings[swings.count - 1] = p
                    }
                } else {
                    let minMove = max(atr[p.index] * 0.9, prev.price * normBase * 0.9)
                    if abs(p.price - prev.price) >= minMove {
                        swings.append(p)
                    }
                }
            } else {
                swings.append(p)
            }
        }
        guard swings.count >= 3 else { return nil }

        // 3. Detect body-close structural breaks (BOS / CHoCH)
        var breaks: [AnalysisBreak] = []
        var trend: String? = nil
        var lastHigh: RawPivot? = nil
        var lastLow: RawPivot? = nil
        var sIdx = 0
        var brokenHighIndices: Set<Int> = []
        var brokenLowIndices: Set<Int> = []
        var bosCount = 0

        for i in 0..<n {
            while sIdx < swings.count && swings[sIdx].index <= i - win {
                let sw = swings[sIdx]
                if sw.isHigh { lastHigh = sw } else { lastLow = sw }
                sIdx += 1
            }
            let c = candles[i]
            if let lh = lastHigh, !brokenHighIndices.contains(lh.index), i > lh.index, c.close > lh.price {
                brokenHighIndices.insert(lh.index)
                let isChoch = trend == "bearish"
                trend = "bullish"
                if isChoch { bosCount = 0 } else { bosCount += 1 }
                let label = isChoch ? "CH M" : "BOS \(bosCount)"
                breaks.append(AnalysisBreak(
                    id: "local-brk-h-\(lh.index)-\(i)",
                    shortLabel: label,
                    badgeText: label,
                    level: lh.price,
                    startTime: lh.time,
                    endTime: c.time,
                    isTrigger: false,
                    lineStyle: isChoch ? "dashed" : "solid",
                    colorHex: isChoch ? "#0D9488" : "#2563EB",
                    drawLayer: "behind_candles"
                ))
            }
            if let ll = lastLow, !brokenLowIndices.contains(ll.index), i > ll.index, c.close < ll.price {
                brokenLowIndices.insert(ll.index)
                let isChoch = trend == "bullish"
                trend = "bearish"
                if isChoch { bosCount = 0 } else { bosCount += 1 }
                let label = isChoch ? "CH M" : "BOS \(bosCount)"
                breaks.append(AnalysisBreak(
                    id: "local-brk-l-\(ll.index)-\(i)",
                    shortLabel: label,
                    badgeText: label,
                    level: ll.price,
                    startTime: ll.time,
                    endTime: c.time,
                    isTrigger: false,
                    lineStyle: isChoch ? "dashed" : "solid",
                    colorHex: isChoch ? "#7C3AED" : "#EA580C",
                    drawLayer: "behind_candles"
                ))
            }
        }

        // Promote the latest structural break so its pill draws cleanly
        if let last = breaks.popLast() {
            breaks.append(AnalysisBreak(
                id: last.id,
                shortLabel: last.shortLabel,
                badgeText: last.badgeText,
                level: last.level,
                startTime: last.startTime,
                endTime: last.endTime,
                isTrigger: true,
                lineStyle: last.lineStyle,
                colorHex: last.colorHex,
                drawLayer: "above_candles"
            ))
        }

        // 4. Pivot markers
        let pivots: [AnalysisPivot] = swings.suffix(12).map { p in
            AnalysisPivot(
                time: p.time,
                price: p.price,
                label: nil,
                type: p.isHigh ? "high" : "low",
                colorHex: p.isHigh ? "#F23645" : "#089981"
            )
        }

        // 5. Wave Power (v41 formula) on latest 2 legs (completed impulse + live pullback)
        func wavePower(from s: Int, to e: Int, pStart: Double, pEnd: Double) -> Double {
            let bars = max(1, e - s)
            let safeStart = max(abs(pStart), 1e-12)
            let safeEnd = max(abs(pEnd), 1e-12)
            let logDist = abs(log(safeEnd / safeStart))
            guard logDist > 1e-12 else { return 0.1 }
            var totalPath = 0.0
            if e > s {
                for k in (s + 1)...e {
                    totalPath += abs(candles[k].close - candles[k - 1].close)
                }
            }
            let eff = totalPath > 1e-12 ? min(1.0, max(0.08, abs(pEnd - pStart) / totalPath)) : 1.0
            let raw = (logDist / (normBase * pow(Double(bars), 0.85))) * pow(eff, 0.75) * 4.0
            return max(0.1, (raw * 10).rounded() / 10)
        }

        var waveLegs: [AnalysisLeg] = []
        let lastSwing = swings[swings.count - 1]
        let prevSwing = swings[swings.count - 2]
        let impIsBull = lastSwing.price >= prevSwing.price
        var impCallout: AnalysisCallout? = nil
        if lastSwing.index - prevSwing.index >= 3,
           abs(lastSwing.price - prevSwing.price) > atr[lastSwing.index] * 0.5 {
            let impPower = wavePower(from: prevSwing.index, to: lastSwing.index, pStart: prevSwing.price, pEnd: lastSwing.price)
            impCallout = AnalysisCallout(
                label: String(format: "IMP %.1f", impPower),
                value: impPower,
                startTime: prevSwing.time,
                endTime: lastSwing.time,
                startPrice: prevSwing.price,
                endPrice: lastSwing.price,
                textHex: impIsBull ? "#065F46" : "#991B1B",
                bgHex: "#ECFDF5",
                borderHex: "#059669"
            )
            waveLegs.append(AnalysisLeg(
                startTime: prevSwing.time,
                endTime: lastSwing.time,
                startPrice: prevSwing.price,
                endPrice: lastSwing.price,
                power: impPower,
                isSignalImpulse: true,
                isSignalPullback: false,
                colorHex: impIsBull ? "#047857" : "#DC2626"
            ))
        }

        var pbCallout: AnalysisCallout? = nil
        let latest = candles[n - 1]
        if n - 1 - lastSwing.index >= 3,
           abs(latest.close - lastSwing.price) > atr[n - 1] * 0.35 {
            let pbPower = wavePower(from: lastSwing.index, to: n - 1, pStart: lastSwing.price, pEnd: latest.close)
            pbCallout = AnalysisCallout(
                label: String(format: "PB %.1f", pbPower),
                value: pbPower,
                startTime: lastSwing.time,
                endTime: latest.time,
                startPrice: lastSwing.price,
                endPrice: latest.close,
                textHex: "#9A3412",
                bgHex: "#FFF7ED",
                borderHex: "#EA580C"
            )
            waveLegs.append(AnalysisLeg(
                startTime: lastSwing.time,
                endTime: latest.time,
                startPrice: lastSwing.price,
                endPrice: latest.close,
                power: pbPower,
                isSignalImpulse: false,
                isSignalPullback: true,
                colorHex: latest.close >= lastSwing.price ? "#047857" : "#DC2626"
            ))
        }

        let callouts: AnalysisCallouts? = (impCallout != nil || pbCallout != nil)
            ? AnalysisCallouts(impulse: impCallout, pullback: pbCallout)
            : nil

        let localTrendline: AnalysisTrendlineBreak? = {
            guard n - 1 - lastSwing.index >= 4 else { return nil }
            let dir = impIsBull ? "bullish" : "bearish"
            return detectPullbackTrendlineBreak(
                candles: candles,
                direction: dir,
                originIndex: prevSwing.index,
                extremeIndex: lastSwing.index,
                originPrice: prevSwing.price,
                extremePrice: lastSwing.price
            )
        }()

        let startBar = candles[max(0, n - 140)]
        return AnalysisGeometry(
            viewport: AnalysisViewport(
                fromTime: startBar.time,
                toTime: latest.time,
                visibleBarCount: min(n, 140),
                rightPadBars: 14,
                zoom: "auto",
                paddedMinPrice: nil,
                paddedMaxPrice: nil,
                yPaddingRatio: 0.11
            ),
            wave: nil,
            oteZone: nil,
            triggerBreak: breaks.last,
            breaks: Array(breaks.suffix(6)),
            pivots: pivots,
            waveLegs: waveLegs,
            powerCallouts: callouts,
            renderRules: nil,
            liveCandle: AnalysisLiveCandle(
                time: latest.time,
                close: latest.close,
                retracementPct: nil,
                touchLevelCode: nil
            ),
            powerComparison: nil,
            trendlineBreak: localTrendline
        )
    }

    nonisolated static func detectPullbackTrendlineBreak(
        candles: [Candle],
        direction: String,
        originIndex: Int,
        extremeIndex: Int,
        originPrice: Double,
        extremePrice: Double,
        includePreview: Bool = false
    ) -> AnalysisTrendlineBreak? {
        let n = candles.count
        let latestIdx = n - 1
        guard n >= 10, originIndex >= 0, originIndex < extremeIndex, extremeIndex < n, latestIdx - extremeIndex >= 4 else { return nil }
        let isBull = direction == "bullish"
        let waveSpanPrice = abs(extremePrice - originPrice)
        guard waveSpanPrice > 0 else { return nil }

        let sampleStart = max(0, latestIdx - 120)
        var ranges: [Double] = []
        ranges.reserveCapacity(latestIdx - sampleStart + 1)
        for i in sampleStart...latestIdx {
            let r = candles[i].high - candles[i].low
            if r.isFinite && r > 0 { ranges.append(r) }
        }
        ranges.sort()
        let medianRange = ranges.isEmpty ? waveSpanPrice * 0.04 : ranges[ranges.count / 2]
        let localAtr = max(medianRange, waveSpanPrice * 0.015)

        // The corrective leg starts at the impulse extreme, never at a later convenient wick.
        let a = extremeIndex
        let closeTol = localAtr * 0.16
        let wickTol = localAtr * 0.42
        let touchBand = localAtr * 0.34
        var bestScore: Double = -Double.infinity
        var bestResult: AnalysisTrendlineBreak? = nil
        var preview: AnalysisTrendlineBreak?

        let pA = isBull ? candles[a].high : candles[a].low
        guard pA.isFinite, pA > 0, a + 2 <= latestIdx - 1 else { return nil }

        var anchor2Candidates: [Int] = []
        for j in (a + 2)...(latestIdx - 1) {
            let bar = candles[j]
            if isBull {
                let isPeak = bar.high >= candles[j - 1].high && bar.high >= candles[j + 1].high
                if bar.high < pA && isPeak { anchor2Candidates.append(j) }
            } else {
                let isTrough = bar.low <= candles[j - 1].low && bar.low <= candles[j + 1].low
                if bar.low > pA && isTrough { anchor2Candidates.append(j) }
            }
        }

        for j in anchor2Candidates {
            let pJ = isBull ? candles[j].high : candles[j].low
            guard pJ.isFinite, pJ > 0 else { continue }
            let slope = (pJ - pA) / Double(j - a)
            if isBull ? (slope >= 0) : (slope <= 0) { continue }
            guard abs(pJ - pA) >= max(waveSpanPrice * 0.10, localAtr * 0.45) else { continue }

            var validBeforeJ = true
            if j > a + 1 {
                for k in (a + 1)..<j {
                    let lineK = pA + slope * Double(k - a)
                    let c = candles[k]
                    if isBull {
                        if c.close > lineK + closeTol || c.high > lineK + wickTol { validBeforeJ = false; break }
                    } else {
                        if c.close < lineK - closeTol || c.low < lineK - wickTol { validBeforeJ = false; break }
                    }
                }
            }
            guard validBeforeJ else { continue }

            var breakIdx = -1
            var invalidated = false
            for t in (j + 1)...latestIdx {
                let lineT = pA + slope * Double(t - a)
                guard lineT.isFinite, lineT > 0 else { invalidated = true; break }
                let c = candles[t]
                let margin = max(c.close * 0.0003, localAtr * 0.06)
                let broke = isBull
                    ? (c.close > lineT + margin && (c.close > c.open || c.close > lineT + localAtr * 0.18))
                    : (c.close < lineT - margin && (c.close < c.open || c.close < lineT - localAtr * 0.18))
                if broke { breakIdx = t; break }
                if isBull {
                    if c.close > lineT + closeTol || c.high > lineT + wickTol { invalidated = true; break }
                } else {
                    if c.close < lineT - closeTol || c.low < lineT - wickTol { invalidated = true; break }
                }
            }
            guard !invalidated else { continue }
            // Only the chart requests a provisional line. A confirmed break always wins.
            if breakIdx < 0 {
                guard includePreview, bestResult == nil else { continue }
                let previousEdge = isBull ? candles[j - 1].high : candles[j - 1].low
                guard abs(previousEdge - (pJ - slope)) > touchBand,
                      !candles[a...latestIdx].contains(where: { isBull ? $0.close < originPrice : $0.close > originPrice }) else { continue }
                let endpoint = pA + slope * Double(latestIdx - a)
                preview = AnalysisTrendlineBreak(
                    isPreview: true, direction: direction, startTime: candles[a].time, startPrice: pA,
                    touchTime: candles[j].time, touchPrice: pJ,
                    breakTime: candles[latestIdx].time, breakPrice: endpoint,
                    endTime: candles[latestIdx].time, endPrice: endpoint, touches: 2,
                    bodyConfirmed: false, label: "TL", badgeTextFa: nil, colorHex: "#0284C7"
                )
                continue
            }

            let lineAtBreak = pA + slope * Double(breakIdx - a)
            guard lineAtBreak.isFinite, lineAtBreak > 0,
                  abs(lineAtBreak - pA) >= max(waveSpanPrice * 0.14, localAtr * 0.6) else { continue }

            var negatedOrigin = false
            for k in max(originIndex + 1, a)...breakIdx {
                if isBull ? (candles[k].close < originPrice) : (candles[k].close > originPrice) {
                    negatedOrigin = true; break
                }
            }
            guard !negatedOrigin else { continue }

            var touchIndices: [Int] = [a]
            var lastTouch = a
            if breakIdx > a + 1 {
                for k in (a + 1)..<breakIdx {
                    let lineK = pA + slope * Double(k - a)
                    let edge = isBull ? candles[k].high : candles[k].low
                    // Count separate contacts, not every other bar riding the line.
                    let previousEdge = isBull ? candles[k - 1].high : candles[k - 1].low
                    let separated = abs(previousEdge - (lineK - slope)) > touchBand
                    if abs(edge - lineK) <= touchBand && separated && k - lastTouch >= 2 {
                        touchIndices.append(k)
                        lastTouch = k
                    }
                }
            }

            guard touchIndices.count >= 2 else { continue }

            let secondTouchIdx = j
            let secondTouchPrice = pA + slope * Double(secondTouchIdx - a)
            let endIdx = min(latestIdx, breakIdx + 3)
            let endPrice = max(1e-12, pA + slope * Double(endIdx - a))

            let touches = touchIndices.count
            let recencyBonus = Double(max(0, 12 - (latestIdx - breakIdx))) * 0.8
            let spanBonus = min(6.0, Double(breakIdx - a) * 0.35)
            let score = Double(touches * 14) + recencyBonus + spanBonus
            if score > bestScore {
                bestScore = score
                bestResult = AnalysisTrendlineBreak(
                    direction: direction,
                    startTime: candles[a].time,
                    startPrice: pA,
                    touchTime: candles[secondTouchIdx].time,
                    touchPrice: secondTouchPrice,
                    breakTime: candles[breakIdx].time,
                    breakPrice: lineAtBreak,
                    endTime: candles[endIdx].time,
                    endPrice: endPrice,
                    touches: touches,
                    bodyConfirmed: true,
                    label: isBull ? "TL ↗" : "TL ↘",
                    badgeTextFa: "شکست خط روند اصلاحی (\(touches) برخورد)",
                    colorHex: "#0284C7"
                )
            }
        }
        return bestResult ?? preview
    }
}

private nonisolated let analysisColorCache = OSAllocatedUnfairLock(initialState: [String: (Double, Double, Double)]())

nonisolated func analysisColor(_ hex: String?, fallback: Color) -> Color {
    guard let hex, hex.hasPrefix("#"), hex.count == 7 else { return fallback }
    if let cached = analysisColorCache.withLock({ $0[hex] }) {
        return Color(red: cached.0, green: cached.1, blue: cached.2)
    }
    guard let value = UInt64(hex.dropFirst(), radix: 16) else { return fallback }
    let rgb = (
        Double((value >> 16) & 255) / 255,
        Double((value >> 8) & 255) / 255,
        Double(value & 255) / 255
    )
    analysisColorCache.withLock { cache in
        if cache.count < 128 {
            cache[hex] = rgb
        }
    }
    return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
}

/// Rounded label in the server chart style (white pill with a coloured border, or a solid badge).
private nonisolated func drawPill(_ context: inout GraphicsContext, _ text: String, at point: CGPoint,
                                  anchor: UnitPoint = .center, textColor: Color, fill: Color, border: Color?,
                                  size fontSize: CGFloat = 9, compact: Bool = false, within bounds: CGRect? = nil,
                                  avoiding occupied: inout [CGRect], forceDraw: Bool = false) {
    let resolved = context.resolve(Text(verbatim: text).font(ServerChartFonts.mono(fontSize, bold: true))
        .foregroundColor(textColor))
    let measured = resolved.measure(in: CGSize(width: 400, height: 60))
    let size = CGSize(
        width: measured.width + (compact ? 4.4 : 10),
        height: measured.height + (compact ? 2.2 : 4)
    )
    func clampedRect(dx: CGFloat, dy: CGFloat) -> CGRect {
        var origin = CGPoint(x: point.x + dx - size.width * anchor.x, y: point.y + dy - size.height * anchor.y)
        if let bounds {
            if bounds.width > size.width { origin.x = min(max(origin.x, bounds.minX), bounds.maxX - size.width) }
            if bounds.height > size.height { origin.y = min(max(origin.y, bounds.minY), bounds.maxY - size.height) }
        }
        return CGRect(origin: origin, size: size)
    }

    let spacing: CGFloat = compact ? 2.0 : 3.0
    let stepY = size.height + (compact ? 3 : 6)
    let stepX = size.width * 0.72
    let candidates: [(CGFloat, CGFloat)] = [
        (0, 0),
        (0, -stepY), (0, stepY),
        (-stepX, 0), (stepX, 0),
        (0, -stepY * 2), (0, stepY * 2),
        (-stepX, -stepY), (stepX, -stepY),
        (-stepX, stepY), (stepX, stepY),
        (-stepX * 1.45, 0), (stepX * 1.45, 0),
        (0, -stepY * 3), (0, stepY * 3),
        (-stepX * 1.45, -stepY), (stepX * 1.45, -stepY),
        (0, -stepY * 4), (0, stepY * 4)
    ]
    var chosenRect: CGRect? = nil
    var minOverlapRect: CGRect? = nil
    var minOverlapArea: CGFloat = .infinity
    for (dx, dy) in candidates {
        let candidate = clampedRect(dx: dx, dy: dy)
        let expanded = candidate.insetBy(dx: -spacing, dy: -spacing)
        if !occupied.contains(where: { $0.intersects(expanded) }) {
            chosenRect = candidate
            break
        }
        if forceDraw {
            var overlapArea: CGFloat = 0
            for rect in occupied {
                let inter = rect.intersection(expanded)
                if !inter.isNull {
                    overlapArea += inter.width * inter.height
                }
            }
            if overlapArea < minOverlapArea {
                minOverlapArea = overlapArea
                minOverlapRect = candidate
            }
        }
    }
    if chosenRect == nil {
        if forceDraw {
            chosenRect = minOverlapRect ?? clampedRect(dx: 0, dy: 0)
        } else {
            return
        }
    }
    guard let rect = chosenRect else { return }
    occupied.append(rect)
    let path = Path(roundedRect: rect, cornerRadius: compact ? 2.5 : 4)
    context.fill(path, with: .color(fill.opacity(compact ? 0.90 : 1.0)))
    if let border { context.stroke(path, with: .color(border), lineWidth: compact ? 0.6 : 1) }
    context.draw(resolved, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
}

private nonisolated func analysisDash(_ style: String?) -> [CGFloat] {
    switch style {
    case "dashed": return [4, 3]
    case "dotted": return [1.5, 3]
    default: return []
    }
}

/// Draws an explicit liquidity/structure origin hunt line, swept pivot marker, sweep ring, and badge.
/// Supports BOTH:
/// 1. Origin Hunt (the wave origin swept a prior Liq / BOS / CHoCH pivot), and
/// 2. Return Hunt (the pullback wicked past `wave.origin.price` before returning to OTE, e.g. `AUD/USD 30m`).
nonisolated func drawOriginHuntOverlay(
    _ context: inout GraphicsContext,
    hunt: OriginHunt?,
    geometry: AnalysisGeometry?,
    layout: ChartLayout,
    plot: CGRect,
    step: CGFloat,
    intervalSeconds: Double,
    priceY: (Double) -> CGFloat,
    occupiedLabels: inout [CGRect],
    returnHuntFlag: Bool = false
) {
    let candles = layout.slice
    guard !candles.isEmpty else { return }

    let firstTime = candles[0].time
    let lastTime = candles[candles.count - 1].time
    let serverStyle = layout.serverStyle
    let compact = !serverStyle
    let amber = Color(red: 0.851, green: 0.467, blue: 0.024)       // #D97706
    let amberDark = Color(red: 0.573, green: 0.251, blue: 0.055)   // #92400E
    let amberBg = Color(red: 0.996, green: 0.953, blue: 0.780)     // #FEF3C7

    func xForTime(_ time: Double) -> CGFloat? {
        guard time.isFinite else { return nil }
        let tolerance = max(intervalSeconds * 0.75, 1)
        if time < firstTime - tolerance || time > lastTime + tolerance {
            return nil
        }
        var low = 0, high = candles.count
        while low < high {
            let mid = (low + high) / 2
            if candles[mid].time < time { low = mid + 1 } else { high = mid }
        }
        let index: Int
        if low == 0 {
            index = 0
        } else if low >= candles.count {
            index = candles.count - 1
        } else {
            index = abs(candles[low - 1].time - time) <= abs(candles[low].time - time) ? (low - 1) : low
        }
        return (CGFloat(Double(index) + layout.pad) + 0.5) * step
    }

    var clipped = context
    clipped.clip(to: Path(plot))

    // --- 1) Origin Hunt (origin swept a prior Liq / BOS / CHoCH level) ---
    let effectiveHunt = hunt ?? geometry?.oteZone?.originHunt
    let fallbackLevel = geometry?.wave?.origin.sweepPrice ?? geometry?.oteZone?.originSweepPrice
    let fallbackTime = geometry?.wave?.origin.sweepTime ?? geometry?.oteZone?.originSweepTime ?? geometry?.wave?.origin.time
    let hasGeoSweep = geometry?.wave?.origin.hasLiquiditySweep == true || geometry?.oteZone?.hasOriginLiquiditySweep == true

    var originLevel: Double? = nil
    var originPivotTime: Double? = nil
    var originSweepTime: Double? = nil
    var originKindText = "Liq"
    var originCount: Int? = nil

    if let effectiveHunt, effectiveHunt.level.isFinite, effectiveHunt.level > 0 {
        originLevel = effectiveHunt.level
        originPivotTime = effectiveHunt.pivotTime.isFinite && effectiveHunt.pivotTime > 0 ? effectiveHunt.pivotTime : nil
        originSweepTime = effectiveHunt.time.isFinite && effectiveHunt.time > 0 ? effectiveHunt.time : fallbackTime
        originKindText = effectiveHunt.kind.isEmpty ? "Liq" : effectiveHunt.kind
        originCount = effectiveHunt.count > 0 ? effectiveHunt.count : nil
    } else if hasGeoSweep, let fallbackLevel, fallbackLevel.isFinite, fallbackLevel > 0 {
        originLevel = fallbackLevel
        originPivotTime = nil
        originSweepTime = fallbackTime
        originKindText = geometry?.wave?.origin.liqBadgeText ?? "Liq"
        originCount = nil
    }

    if let level = originLevel {
        let y = priceY(level)
        if y >= plot.minY - 8 && y <= plot.maxY + 8 {
            let clampedY = min(max(y, plot.minY + 1), plot.maxY - 1)
            let isPivotBeforeWindow = (originPivotTime ?? .infinity) < firstTime
            let startX: CGFloat? = {
                if let pt = originPivotTime {
                    return pt < firstTime ? plot.minX : xForTime(pt)
                } else if let st = originSweepTime, let sx = xForTime(st) {
                    return max(plot.minX, sx - step * 18)
                }
                return nil
            }()
            let endX: CGFloat? = {
                if let st = originSweepTime {
                    return st > lastTime ? plot.maxX : xForTime(st)
                }
                return plot.maxX
            }()
            if let sX = startX, let eX = endX, eX >= plot.minX && sX <= plot.maxX {
                let drawStart = max(plot.minX, min(sX, eX))
                let drawEnd = min(plot.maxX, max(sX, eX))
                if drawEnd > drawStart || xForTime(originSweepTime ?? 0) != nil {
                    let lineEnd = max(drawEnd, min(plot.maxX, drawStart + (serverStyle ? 28 : 16)))
                    var line = Path()
                    line.move(to: CGPoint(x: drawStart, y: clampedY))
                    line.addLine(to: CGPoint(x: lineEnd, y: clampedY))
                    clipped.fill(
                        Path(CGRect(x: drawStart, y: clampedY - (serverStyle ? 2.5 : 1.5), width: lineEnd - drawStart, height: serverStyle ? 5 : 3)),
                        with: .color(amber.opacity(0.14))
                    )
                    clipped.stroke(
                        line,
                        with: .color(amber),
                        style: StrokeStyle(lineWidth: serverStyle ? 1.8 : 1.2, dash: serverStyle ? [5, 3] : [4, 2.5])
                    )

                    let ringRadius: CGFloat = serverStyle ? 4.5 : 3.0
                    if let pt = originPivotTime, let px = xForTime(pt), px >= plot.minX, px <= plot.maxX {
                        let ring = Path(ellipseIn: CGRect(x: px - ringRadius, y: clampedY - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
                        clipped.fill(ring, with: .color(.white))
                        clipped.stroke(ring, with: .color(amber), lineWidth: serverStyle ? 2.0 : 1.2)
                    }
                    if let st = originSweepTime, let sx = xForTime(st), sx >= plot.minX, sx <= plot.maxX {
                        let outerR: CGFloat = serverStyle ? 7.5 : 5.0
                        let outer = Path(ellipseIn: CGRect(x: sx - outerR, y: clampedY - outerR, width: outerR * 2, height: outerR * 2))
                        clipped.fill(outer, with: .color(amber.opacity(0.18)))
                        let ring = Path(ellipseIn: CGRect(x: sx - ringRadius, y: clampedY - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
                        clipped.fill(ring, with: .color(amberBg))
                        clipped.stroke(ring, with: .color(amberDark), lineWidth: serverStyle ? 2.0 : 1.3)
                    }

                    let badgeLabel: String = {
                        let trimmed = originKindText.trimmingCharacters(in: .whitespacesAndNewlines)
                        var text = (trimmed.isEmpty || trimmed.caseInsensitiveCompare("Liq") == .orderedSame)
                            ? "LIQ"
                            : "LIQ · \(trimmed)"
                        if let originCount, originCount > 1 { text += " ×\(originCount)" }
                        return text
                    }()
                    let badgeX = (drawStart + lineEnd) / 2
                    let badgeAbove = clampedY > plot.minY + (serverStyle ? 26 : 16)
                    let badgeY = clampedY + (badgeAbove ? (serverStyle ? -13 : -8) : (serverStyle ? 13 : 8))
                    drawPill(
                        &clipped,
                        badgeLabel,
                        at: CGPoint(x: badgeX, y: badgeY),
                        anchor: .center,
                        textColor: amberDark,
                        fill: amberBg,
                        border: amber,
                        size: serverStyle ? 20 : 10,
                        compact: compact,
                        within: plot,
                        avoiding: &occupiedLabels
                    )

                    if isPivotBeforeWindow, let pt = originPivotTime, lineEnd - drawStart > (serverStyle ? 56 : 36) {
                        let stamp = serverChartDateFormatter("MMM dd").string(from: Date(timeIntervalSince1970: pt))
                        drawPill(
                            &clipped,
                            "← \(stamp)",
                            at: CGPoint(x: plot.minX + 4, y: badgeY),
                            anchor: UnitPoint(x: 0, y: 0.5),
                            textColor: amberDark,
                            fill: amberBg,
                            border: amber.opacity(0.75),
                            size: serverStyle ? 18 : 9.5,
                            compact: compact,
                            within: plot,
                            avoiding: &occupiedLabels
                        )
                    }
                }
            }
        }
    }

    // --- 2) Return Hunt (pullback wicked past `wave.origin.price` then returned to OTE) ---
    let isReturnHunt = returnHuntFlag || geometry?.oteZone?.returnHunt == true
    if isReturnHunt, let wave = geometry?.wave {
        let originPrice = wave.origin.price
        let originTime = wave.origin.time
        let extremeTime = wave.extreme.time
        let isLong = (geometry?.oteZone?.direction ?? (originPrice < wave.extreme.price ? "bullish" : "bearish")) == "bullish"

        // Prefer exact server returnTurnTime / returnPrice; otherwise scan loaded candles for the swept wick
        // so it works immediately even against an older deployed server!
        var resolvedTurnTime: Double? = geometry?.oteZone?.returnTurnTime
        var resolvedTurnPrice: Double? = geometry?.oteZone?.returnPrice
        if resolvedTurnTime == nil || resolvedTurnPrice == nil {
            var bestTime: Double? = nil
            var bestPrice: Double? = nil
            for bar in candles where bar.time > extremeTime {
                if isLong {
                    if bar.low < originPrice && bar.close >= originPrice {
                        if bestPrice == nil || bar.low < bestPrice! {
                            bestPrice = bar.low
                            bestTime = bar.time
                        }
                    }
                } else {
                    if bar.high > originPrice && bar.close <= originPrice {
                        if bestPrice == nil || bar.high > bestPrice! {
                            bestPrice = bar.high
                            bestTime = bar.time
                        }
                    }
                }
            }
            // Fallback: pick most extreme wick after `extremeTime` if it touched or nearly swept origin
            if bestTime == nil {
                for bar in candles where bar.time > extremeTime {
                    if isLong {
                        if bar.low < originPrice {
                            if bestPrice == nil || bar.low < bestPrice! {
                                bestPrice = bar.low
                                bestTime = bar.time
                            }
                        }
                    } else {
                        if bar.high > originPrice {
                            if bestPrice == nil || bar.high > bestPrice! {
                                bestPrice = bar.high
                                bestTime = bar.time
                            }
                        }
                    }
                }
            }
            resolvedTurnTime = resolvedTurnTime ?? bestTime
            resolvedTurnPrice = resolvedTurnPrice ?? bestPrice
        }

        let oy = priceY(originPrice)
        if oy >= plot.minY - 8 && oy <= plot.maxY + 8 {
            let clampedOY = min(max(oy, plot.minY + 1), plot.maxY - 1)
            let startX = originTime < firstTime ? plot.minX : (xForTime(originTime) ?? plot.minX)
            let turnX: CGFloat = {
                if let tt = resolvedTurnTime {
                    return tt > lastTime ? plot.maxX : (xForTime(tt) ?? plot.maxX)
                }
                return plot.maxX
            }()
            let drawStart = max(plot.minX, min(startX, turnX))
            let drawEnd = min(plot.maxX, max(startX, turnX))
            if drawEnd > drawStart {
                // Highlighted dashed horizontal level at the swept origin price
                var hLine = Path()
                hLine.move(to: CGPoint(x: drawStart, y: clampedOY))
                hLine.addLine(to: CGPoint(x: drawEnd, y: clampedOY))
                clipped.fill(
                    Path(CGRect(x: drawStart, y: clampedOY - (serverStyle ? 2.5 : 1.5), width: drawEnd - drawStart, height: serverStyle ? 5 : 3)),
                    with: .color(amber.opacity(0.14))
                )
                clipped.stroke(
                    hLine,
                    with: .color(amber),
                    style: StrokeStyle(lineWidth: serverStyle ? 2.0 : 1.3, dash: serverStyle ? [5, 3] : [4, 2.5])
                )

                var labelY = clampedOY + (isLong ? (serverStyle ? 15 : 9) : (serverStyle ? -15 : -9))
                // Vertical wick connector + sweep ring at the exact candle that hunted origin
                if let tp = resolvedTurnPrice, let tt = resolvedTurnTime, let tx = xForTime(tt),
                   tx >= plot.minX && tx <= plot.maxX {
                    let ty = min(max(priceY(tp), plot.minY + 1), plot.maxY - 1)
                    var vLine = Path()
                    vLine.move(to: CGPoint(x: tx, y: clampedOY))
                    vLine.addLine(to: CGPoint(x: tx, y: ty))
                    clipped.stroke(vLine, with: .color(amber), lineWidth: serverStyle ? 2.0 : 1.3)

                    let outerR: CGFloat = serverStyle ? 7.5 : 5.0
                    let ringR: CGFloat = serverStyle ? 4.5 : 3.0
                    let outer = Path(ellipseIn: CGRect(x: tx - outerR, y: ty - outerR, width: outerR * 2, height: outerR * 2))
                    clipped.fill(outer, with: .color(amber.opacity(0.20)))
                    let ring = Path(ellipseIn: CGRect(x: tx - ringR, y: ty - ringR, width: ringR * 2, height: ringR * 2))
                    clipped.fill(ring, with: .color(amberBg))
                    clipped.stroke(ring, with: .color(amberDark), lineWidth: serverStyle ? 2.0 : 1.3)

                    labelY = (isLong ? max(clampedOY, ty) : min(clampedOY, ty)) + (isLong ? (serverStyle ? 14 : 9) : (serverStyle ? -14 : -9))
                }

                drawPill(
                    &clipped,
                    "LIQ",
                    at: CGPoint(x: (drawStart + drawEnd) / 2, y: labelY),
                    anchor: .center,
                    textColor: amberDark,
                    fill: amberBg,
                    border: amber,
                    size: serverStyle ? 20 : 10,
                    compact: compact,
                    within: plot,
                    avoiding: &occupiedLabels
                )
            }
        }
    }
}

/// Draws the server analysis in the same visual language as the server's chart image.
/// `aboveCandles == false` draws the layers that sit behind the candles; `true` draws the rest.
nonisolated func drawSignalAnalysis(_ context: inout GraphicsContext, geometry: AnalysisGeometry,
                                    layout: ChartLayout, plot: CGRect, step: CGFloat, intervalSeconds: Double,
                                    priceY: (Double) -> CGFloat, aboveCandles: Bool,
                                    originHunt: OriginHunt? = nil,
                                    returnHunt: Bool = false) {
    let candles = layout.slice
    guard !candles.isEmpty else { return }
    var clipped = context
    clipped.clip(to: Path(plot))
    let serverStyle = layout.serverStyle
    let compact = !serverStyle
    let pillSize: CGFloat = serverStyle ? 21 : 10.5
    let otePillSize: CGFloat = serverStyle ? 22 : 11
    var occupiedLabels: [CGRect] = []

    let palette = geometry.renderRules?.palette
    let purple = analysisColor(palette?.line, fallback: Color(red: 0.576, green: 0.2, blue: 0.918))
    let purpleText = analysisColor(palette?.text, fallback: Color(red: 0.494, green: 0.133, blue: 0.808))
    let pillFill = serverStyle ? Color.white : analysisColor(palette?.pillBg, fallback: .white)
    let tint = analysisColor(geometry.oteZone?.colors?.fillHex ?? palette?.fillHex, fallback: purple)

    // Use an actual candle only, with at most half an interval tolerance for a gap.
    func x(_ time: Double) -> CGFloat? {
        guard time.isFinite, time >= candles[0].time - intervalSeconds / 2,
              time <= candles[candles.count - 1].time + intervalSeconds / 2 else { return nil }
        var low = 0, high = candles.count
        while low < high {
            let mid = (low + high) / 2
            if candles[mid].time < time { low = mid + 1 } else { high = mid }
        }
        let index: Int
        if low == 0 {
            index = 0
        } else if low >= candles.count {
            index = candles.count - 1
        } else {
            index = abs(candles[low - 1].time - time) <= abs(candles[low].time - time) ? (low - 1) : low
        }
        guard abs(candles[index].time - time) <= intervalSeconds / 2 else { return nil }
        return (CGFloat(Double(index) + layout.pad) + 0.5) * step
    }

    struct ZoneBox { let left: CGFloat; let right: CGFloat; let upper: CGFloat; let lower: CGFloat }
    func zoneBox(_ zone: AnalysisZone) -> ZoneBox? {
        guard zone.fib618.isFinite, zone.fib786.isFinite,
              zone.boxStartTime <= candles[candles.count - 1].time + intervalSeconds else { return nil }
        let snapshotEnd = max(zone.boxEndTime, geometry.liveCandle?.time ?? 0)
        let liveTail = candles[candles.count - 1].time
        let latest = (liveTail > snapshotEnd && liveTail - snapshotEnd <= intervalSeconds * 40) ? liveTail : snapshotEnd
        guard latest >= candles[0].time - intervalSeconds else { return nil }
        let left: CGFloat? = x(zone.boxStartTime) ?? (zone.boxStartTime <= candles[0].time ? plot.minX : nil)
        let anchorX: CGFloat? = x(latest) ?? (latest >= candles[candles.count - 1].time ? plot.maxX : nil)
        guard let left else { return nil }
        let resolvedAnchorX = anchorX ?? plot.maxX
        let reserve: CGFloat = serverStyle ? 20 : 4
        let rawRight = min(plot.maxX - reserve,
                           resolvedAnchorX + CGFloat(max(0, zone.extendRightBars ?? 0)) * step)
        let right = max(rawRight, min(plot.maxX - reserve, left + (serverStyle ? 24 : 14)))
        guard right > left else { return nil }
        return ZoneBox(left: left, right: right,
                       upper: priceY(max(zone.fib618, zone.fib786)), lower: priceY(min(zone.fib618, zone.fib786)))
    }

    var allBreaks = geometry.breaks ?? []
    if let trigger = geometry.triggerBreak, !allBreaks.contains(where: { $0.id == trigger.id }) { allBreaks.append(trigger) }

    func visibleBreakSpan(_ item: AnalysisBreak) -> (CGFloat, CGFloat)? {
        guard item.startTime <= item.endTime,
              item.endTime >= candles[0].time, item.startTime <= candles[candles.count - 1].time else { return nil }
        let start = item.startTime < candles[0].time ? plot.minX : x(item.startTime)
        let end = item.endTime > candles[candles.count - 1].time ? plot.maxX : x(item.endTime)
        guard let start, let end, end >= start else { return nil }
        return (start, end)
    }

    // De-clutter structural breaks: keep trigger breaks always, and filter secondary breaks
    // so nearby/overlapping horizontal dashed lines and pills never stack on top of one another.
    let triggerBreaks = allBreaks.filter { $0.isTrigger == true }
    let secondaryPool = allBreaks.filter { $0.isTrigger != true && $0.level.isFinite && visibleBreakSpan($0) != nil }
    let prioritizedSecondary = secondaryPool.sorted { lhs, rhs in
        if lhs.endTime != rhs.endTime { return lhs.endTime > rhs.endTime }
        if lhs.startTime != rhs.startTime { return lhs.startTime > rhs.startTime }
        let lMajor = lhs.shortLabel == "CH M" ? 2 : (lhs.shortLabel?.hasPrefix("BOS") == true ? 1 : 0)
        let rMajor = rhs.shortLabel == "CH M" ? 2 : (rhs.shortLabel?.hasPrefix("BOS") == true ? 1 : 0)
        return lMajor > rMajor
    }
    let minBreakGapY: CGFloat = serverStyle ? max(18, plot.height * 0.032) : max(12, plot.height * 0.04)
    let horizontalGapTol: CGFloat = serverStyle ? 24 : 12
    let maxSecondaryBreaks = serverStyle
        ? (geometry.oteZone != nil ? 4 : 6)
        : (geometry.oteZone != nil ? 2 : 3)
    var acceptedBreakBoxes: [(y: CGFloat, start: CGFloat, end: CGFloat)] = triggerBreaks.compactMap { item in
        guard item.level.isFinite, let (s, e) = visibleBreakSpan(item) else { return nil }
        return (priceY(item.level), s, e)
    }
    var keptSecondaryBreaks: [AnalysisBreak] = []
    let oteBox = geometry.oteZone.flatMap { zoneBox($0) }
    for item in prioritizedSecondary {
        guard keptSecondaryBreaks.count < maxSecondaryBreaks else { break }
        guard let (s, e) = visibleBreakSpan(item) else { continue }
        let y = priceY(item.level)
        let conflictsWithBreak = acceptedBreakBoxes.contains { existing in
            abs(existing.y - y) < minBreakGapY &&
            !(e < existing.start - horizontalGapTol || s > existing.end + horizontalGapTol)
        }
        if conflictsWithBreak { continue }
        if let zone = geometry.oteZone, let box = oteBox, item.shortLabel != "CH M" {
            let nearOteEdge = [zone.fib618, zone.fib786].contains { fib in
                fib.isFinite && abs(priceY(fib) - y) < (serverStyle ? 10 : 6)
            }
            let overlapsOteX = !(e < box.left - horizontalGapTol || s > box.right + horizontalGapTol)
            if nearOteEdge && overlapsOteX { continue }
        }
        acceptedBreakBoxes.append((y, s, e))
        keptSecondaryBreaks.append(item)
    }
    let displayBreaks = triggerBreaks + keptSecondaryBreaks

    func drawBreakLine(_ item: AnalysisBreak) {
        guard item.level.isFinite, let (start, end) = visibleBreakSpan(item) else { return }
        let color = analysisColor(item.colorHex, fallback: .green)
        let y = priceY(item.level)
        var line = Path()
        line.move(to: CGPoint(x: start, y: y))
        line.addLine(to: CGPoint(x: end, y: y))
        if item.isTrigger == true {
            let glowHalf: CGFloat = serverStyle ? 3 : 1.5
            clipped.fill(Path(CGRect(x: start, y: y - glowHalf, width: end - start, height: glowHalf * 2)), with: .color(color.opacity(0.14)))
            clipped.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: serverStyle ? 2.5 : 1.4, dash: serverStyle ? [5, 3] : [4, 2.5]))
        } else {
            clipped.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: serverStyle ? 1 : 0.75, dash: analysisDash(item.lineStyle ?? "dotted")))
        }
    }

    if !aboveCandles, let reference = geometry.structuralFib,
       let endX = x(reference.extreme.time) {
        let color = Color.indigo
        if let startX = x(reference.origin.time) {
            var guide = Path()
            guide.move(to: CGPoint(x: startX, y: priceY(reference.origin.price)))
            guide.addLine(to: CGPoint(x: endX, y: priceY(reference.extreme.price)))
            clipped.stroke(guide, with: .color(color.opacity(0.8)), style: StrokeStyle(lineWidth: serverStyle ? 2 : 1, dash: [6, 4]))
        }
        let top = priceY(max(reference.fib618, reference.fib786))
        let bottom = priceY(min(reference.fib618, reference.fib786))
        let rect = CGRect(x: endX, y: top, width: max(0, plot.maxX - endX), height: bottom - top)
        if rect.width > 0, rect.height > 0 {
            clipped.fill(Path(rect), with: .color(color.opacity(0.07)))
            clipped.stroke(Path(rect), with: .color(color.opacity(0.8)), style: StrokeStyle(lineWidth: serverStyle ? 1.6 : 1, dash: [4, 3]))
            drawPill(&clipped, "Fib " + reference.label, at: CGPoint(x: rect.midX, y: rect.midY),
                     textColor: color, fill: pillFill, border: nil, size: pillSize, compact: compact,
                     within: plot, avoiding: &occupiedLabels)
        }
    }

    if !aboveCandles {
        if let zone = geometry.oteZone, let box = oteBox {
            let rect = CGRect(x: box.left, y: box.upper, width: box.right - box.left, height: box.lower - box.upper)
            clipped.fill(Path(rect), with: .color(tint.opacity(0.10)))
            clipped.stroke(Path(rect), with: .color(tint), style: StrokeStyle(lineWidth: serverStyle ? 1.5 : 0.9, dash: zone.borderStyle == "dashed" ? [4, 3] : []))
        }
        for item in displayBreaks where item.isTrigger != true && item.drawLayer != "above_candles" { drawBreakLine(item) }
        return
    }

    for item in displayBreaks where item.isTrigger == true || item.drawLayer == "above_candles" { drawBreakLine(item) }

    // Pivot dots sit just outside the swing extreme.
    for pivot in geometry.pivots ?? [] {
        guard pivot.price.isFinite, let px = x(pivot.time) else { continue }
        let isHigh = pivot.type == "high" || (pivot.type == nil && (pivot.label?.contains("H") ?? false))
        let cy = priceY(pivot.price) + (isHigh ? (serverStyle ? -7 : -4.5) : (serverStyle ? 7 : 4.5))
        let dotR: CGFloat = serverStyle ? 2.5 : 1.6
        let color = analysisColor(pivot.colorHex, fallback: isHigh ? .red : .green).opacity(compact ? 0.65 : 1.0)
        clipped.fill(Path(ellipseIn: CGRect(x: px - dotR, y: cy - dotR, width: dotR * 2, height: dotR * 2)), with: .color(color))
    }

    // OTE levels (box + horizontal lines only — no 0.618/0.705/0.786 text clutter), zone label, and axis price tags.
    if let zone = geometry.oteZone, let box = zoneBox(zone) {
        var fallbackLevels = [AnalysisLevel(tag: "0.618", price: zone.fib618, isHitLevel: false, lineStyle: "solid")]
        if let middle = zone.fib705 {
            fallbackLevels.append(AnalysisLevel(tag: "0.705", price: middle, isHitLevel: false, lineStyle: "dashed"))
        }
        fallbackLevels.append(AnalysisLevel(tag: "0.786", price: zone.fib786, isHitLevel: false, lineStyle: "solid"))
        let levels = zone.levels ?? fallbackLevels
        for level in levels where level.price.isFinite {
            if level.tag == "0.705" && geometry.renderRules?.showMidLevel705 == false { continue }
            let y = priceY(level.price)
            let isHit = level.isHitLevel == true
            var line = Path()
            line.move(to: CGPoint(x: box.left, y: y))
            line.addLine(to: CGPoint(x: box.right, y: y))
            clipped.stroke(line, with: .color(isHit ? tint : tint.opacity(0.75)),
                           style: StrokeStyle(lineWidth: isHit ? (serverStyle ? 2 : 1.2) : (serverStyle ? 1 : 0.75),
                                              dash: analysisDash(level.lineStyle == "dashed" ? "dashed" : nil)))
        }

        let arrow = zone.direction == "bearish" ? "\u{2198}" : "\u{2197}"
        let liveX = geometry.liveCandle.flatMap { x($0.time) }
        let rightReserve: CGFloat = serverStyle ? 12 : 8
        let labelBounds = CGRect(x: box.left + 2, y: plot.minY, width: max(0, box.right - box.left - rightReserve), height: plot.height)
        drawPill(&clipped, arrow + " " + (zone.label ?? "OTE"),
                 at: CGPoint(x: (liveX ?? box.left) + (serverStyle ? 12 : 8), y: (box.upper + box.lower) / 2),
                 anchor: UnitPoint(x: 0, y: 0.5), textColor: purpleText, fill: pillFill, border: tint,
                 size: otePillSize, compact: compact, within: labelBounds, avoiding: &occupiedLabels)

        // Axis price tags for the 0.618 and 0.786 levels, drawn over the price axis.
        let lastY = priceY(layout.lastPrice)
        let tagWidth: CGFloat = serverStyle ? max(1, 1264 - plot.width - 4) : (layout.compactAxis ? 46 : 50)
        let tagHeight: CGFloat = serverStyle ? max(16, tagWidth * 0.20) : 10
        var drawnTagYs: [CGFloat] = []
        for price in [zone.fib618, zone.fib786] where price.isFinite {
            let y = priceY(price)
            guard y >= tagHeight / 2 + 1, y <= plot.height - tagHeight / 2 - 1 else { continue }
            if abs(y - lastY) < (serverStyle ? tagHeight * 1.25 : 13) { continue }
            if drawnTagYs.contains(where: { abs($0 - y) < tagHeight + 1 }) { continue }
            drawnTagYs.append(y)
            let isHit = levels.contains { $0.isHitLevel == true && abs($0.price - price) < abs(price) * 1e-9 + 1e-15 }
            let tagRect = CGRect(x: plot.maxX + 1, y: y - tagHeight / 2, width: tagWidth, height: tagHeight)
            let tag = Path(roundedRect: tagRect, cornerRadius: serverStyle ? 3 : 2.5)
            if !isHit && !serverStyle {
                context.fill(tag, with: .color(ChartPalette.background))
            }
            context.fill(tag, with: .color(isHit ? tint : tint.opacity(serverStyle ? 0.1 : 0.14)))
            context.stroke(tag, with: .color(tint.opacity(0.6)), lineWidth: serverStyle ? 1 : 0.7)
            let tagLabel = layout.axisText(price)
            let size = min(tagHeight * 0.65, (tagWidth - 8) / (0.63 * CGFloat(max(1, tagLabel.count))))
            context.draw(Text(tagLabel).font(ServerChartFonts.mono(serverStyle ? size : 6.0, bold: true))
                            .foregroundColor(isHit ? .white : purpleText),
                         at: CGPoint(x: serverStyle ? plot.maxX + 7 : tagRect.midX, y: y),
                         anchor: serverStyle ? .leading : .center)
        }
    }

    // Origin liquidity / structure hunt marker + return hunt marker
    drawOriginHuntOverlay(
        &context,
        hunt: originHunt,
        geometry: geometry,
        layout: layout,
        plot: plot,
        step: step,
        intervalSeconds: intervalSeconds,
        priceY: priceY,
        occupiedLabels: &occupiedLabels,
        returnHuntFlag: returnHunt
    )

    // Impulse guide with ring anchors (no ORIGIN text clutter).
    if let wave = geometry.wave, let start = x(wave.origin.time), let end = x(wave.extreme.time) {
        let color = analysisColor(wave.impulseGuideStyle?.colorHex, fallback: purple)
        var line = Path()
        line.move(to: CGPoint(x: start, y: priceY(wave.origin.price)))
        line.addLine(to: CGPoint(x: end, y: priceY(wave.extreme.price)))
        clipped.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: serverStyle ? 2.2 : 1.1, dash: wave.impulseGuideStyle?.dashed == false ? [] : [5, 4]))
        let anchorRadius: CGFloat = serverStyle ? 5 : 3
        for anchor in [wave.origin, wave.extreme] {
            guard let cx = x(anchor.time) else { continue }
            let cy = priceY(anchor.price)
            let ring = Path(ellipseIn: CGRect(x: cx - anchorRadius, y: cy - anchorRadius, width: anchorRadius * 2, height: anchorRadius * 2))
            clipped.fill(ring, with: .color(.white))
            clipped.stroke(ring, with: .color(color), lineWidth: serverStyle ? 2 : 1.2)
        }
    }

    // Auto-detected Pullback Trendline Break ("شکست خط روند اصلاحی")
    let resolvedTrendline = geometry.trendlineBreak

    if let tl = resolvedTrendline, tl.endTime >= candles[0].time, tl.startTime <= candles[candles.count - 1].time {
        let tlColor = analysisColor(tl.colorHex, fallback: Color(red: 0.008, green: 0.518, blue: 0.780))
        func xClampedOrInterpolated(_ t: Double, refTime: Double, refIdxEdge: CGFloat) -> CGFloat? {
            if let exact = x(t) { return exact }
            let barsDelta = (t - refTime) / max(intervalSeconds, 1)
            return refIdxEdge + CGFloat(barsDelta) * step
        }
        let firstEdgeX = (CGFloat(layout.pad) + 0.5) * step
        let lastEdgeX = (CGFloat(Double(candles.count - 1) + layout.pad) + 0.5) * step
        if let rawSX = xClampedOrInterpolated(tl.startTime, refTime: candles[0].time, refIdxEdge: firstEdgeX),
           let rawBX = xClampedOrInterpolated(tl.breakTime, refTime: candles[candles.count - 1].time, refIdxEdge: lastEdgeX),
           let rawEX = xClampedOrInterpolated(tl.endTime, refTime: candles[candles.count - 1].time, refIdxEdge: lastEdgeX) {
            let sy = priceY(tl.startPrice)
            let by = priceY(tl.breakPrice)
            let ey = priceY(tl.endPrice)

            var mainLine = Path()
            mainLine.move(to: CGPoint(x: rawSX, y: sy))
            mainLine.addLine(to: CGPoint(x: rawBX, y: by))
            clipped.stroke(mainLine, with: .color(tlColor), style: StrokeStyle(lineWidth: serverStyle ? 2.4 : 1.5, lineCap: .round, dash: tl.isPreview == true ? [5, 4] : []))

            if rawEX > rawBX {
                var extLine = Path()
                extLine.move(to: CGPoint(x: rawBX, y: by))
                extLine.addLine(to: CGPoint(x: rawEX, y: ey))
                clipped.stroke(extLine, with: .color(tlColor.opacity(0.75)), style: StrokeStyle(lineWidth: serverStyle ? 1.8 : 1.1, dash: [4, 3]))
            }

            let anchorR: CGFloat = serverStyle ? 4.0 : 2.5
            for (ptX, ptP) in [(x(tl.startTime), tl.startPrice), (x(tl.touchTime), tl.touchPrice)] {
                guard let cx = ptX, cx >= plot.minX, cx <= plot.maxX else { continue }
                let cy = priceY(ptP)
                let ring = Path(ellipseIn: CGRect(x: cx - anchorR, y: cy - anchorR, width: anchorR * 2, height: anchorR * 2))
                clipped.fill(ring, with: .color(.white))
                clipped.stroke(ring, with: .color(tlColor), lineWidth: serverStyle ? 2.0 : 1.2)
            }

            if tl.isPreview != true, rawBX >= plot.minX && rawBX <= plot.maxX {
                let outerR: CGFloat = serverStyle ? 7.5 : 4.8
                let innerR: CGFloat = serverStyle ? 4.2 : 2.8
                clipped.fill(Path(ellipseIn: CGRect(x: rawBX - outerR, y: by - outerR, width: outerR * 2, height: outerR * 2)),
                             with: .color(tlColor.opacity(0.20)))
                let inner = Path(ellipseIn: CGRect(x: rawBX - innerR, y: by - innerR, width: innerR * 2, height: innerR * 2))
                clipped.fill(inner, with: .color(tlColor))
                clipped.stroke(inner, with: .color(.white), lineWidth: serverStyle ? 1.6 : 1.0)
            }

            let tlLabel = tl.label ?? (tl.direction == "bearish" ? "TL ↘" : "TL ↗")
            let tlPillOffsetY: CGFloat = tl.direction == "bullish" ? (serverStyle ? -16 : -10) : (serverStyle ? 16 : 10)
            drawPill(
                &clipped, tlLabel,
                at: CGPoint(x: rawBX, y: by + tlPillOffsetY),
                anchor: .center,
                textColor: Color(red: 0.012, green: 0.412, blue: 0.631),
                fill: Color(red: 0.878, green: 0.949, blue: 0.996),
                border: tlColor,
                size: serverStyle ? 19 : 9.5,
                compact: compact,
                within: plot,
                avoiding: &occupiedLabels,
                forceDraw: true
            )
        }
    }

    // Break labels: trigger break badge first, then filtered secondary structural breaks (CH M, BOS) without colliding.
    let orderedBreaks = displayBreaks.filter { $0.isTrigger == true } + displayBreaks.filter { $0.isTrigger != true }
    for item in orderedBreaks {
        guard item.level.isFinite, let (start, end) = visibleBreakSpan(item),
              let rawLabel = item.badgeText ?? item.shortLabel else { continue }
        let label = rawLabel
            .replacingOccurrences(of: " BREAK", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { continue }
        let color = analysisColor(item.colorHex, fallback: .green)
        let y = priceY(item.level)
        let mid = (start + end) / 2
        if item.isTrigger == true {
            drawPill(&clipped, label, at: CGPoint(x: mid, y: y + (serverStyle ? -15 : 8)), textColor: .white, fill: color, border: nil,
                     size: pillSize, compact: compact, within: plot, avoiding: &occupiedLabels, forceDraw: true)
            let ringRadius: CGFloat = serverStyle ? 4 : 2.5
            for cx in [x(item.startTime), x(item.endTime)].compactMap({ $0 }) {
                let ring = Path(ellipseIn: CGRect(x: cx - ringRadius, y: y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
                clipped.fill(ring, with: .color(.white))
                clipped.stroke(ring, with: .color(color), lineWidth: serverStyle ? 2 : 1.2)
            }
        } else {
            drawPill(&clipped, label, at: CGPoint(x: mid, y: y - (serverStyle ? 11 : 8)), textColor: color, fill: pillFill,
                     border: color.opacity(0.65), size: pillSize, compact: compact, within: plot, avoiding: &occupiedLabels,
                     forceDraw: false)
        }
    }

    // Impulse / pullback power numbers: drawn AFTER structural pills so they reserve/dodge all pills cleanly.
    let liveCandleEdgeX: CGFloat = {
        let lastIdxEdge = (CGFloat(Double(candles.count - 1) + layout.pad) + 0.5) * step
        return min(plot.maxX, lastIdxEdge)
    }()

    func drawFramelessPowerNumber(
        _ text: String,
        at point: CGPoint,
        color: Color,
        fontSize: CGFloat,
        keepLeftOfLiveCandle: Bool = false
    ) {
        let font = ServerChartFonts.mono(fontSize, bold: true)
        let haloResolved = clipped.resolve(Text(verbatim: text).font(font).foregroundColor(ChartPalette.background))
        let fgResolved = clipped.resolve(Text(verbatim: text).font(font).foregroundColor(color))
        let measured = fgResolved.measure(in: CGSize(width: 240, height: 64))
        let minX = plot.minX + measured.width / 2 + 4
        let rightLimit = keepLeftOfLiveCandle
            ? max(minX + 8, liveCandleEdgeX - measured.width / 2 - 4)
            : (plot.maxX - measured.width / 2 - 4)
        let minY = plot.minY + measured.height / 2 + 3
        let maxY = plot.maxY - measured.height / 2 - 3
        let clampedX = min(max(point.x, minX), rightLimit)
        let clampedY = min(max(point.y, minY), maxY)
        let stepY = measured.height + 5
        let stepX = measured.width * 0.95
        let offsets: [(CGFloat, CGFloat)] = [
            (0, 0),
            (0, -stepY), (0, stepY),
            (-stepX, 0), (stepX, 0),
            (-stepX, -stepY), (stepX, -stepY),
            (-stepX, stepY), (stepX, stepY),
            (0, -stepY * 2), (0, stepY * 2),
            (-stepX * 1.8, 0), (-stepX * 1.8, -stepY)
        ]

        func collisionScore(for rect: CGRect, centerY: CGFloat) -> CGFloat {
            var score: CGFloat = 0
            for existing in occupiedLabels where existing.intersects(rect) {
                let inter = existing.intersection(rect)
                score += inter.width * inter.height + 100
            }
            for box in acceptedBreakBoxes {
                if abs(centerY - box.y) < measured.height * 0.52 &&
                   !(rect.maxX < box.start || rect.minX > box.end) {
                    score += 20
                }
            }
            return score
        }

        var drawPoint = CGPoint(x: clampedX, y: clampedY)
        var drawRect = CGRect(x: clampedX - measured.width / 2 - 2, y: clampedY - measured.height / 2 - 1, width: measured.width + 4, height: measured.height + 2)
        var bestScore = CGFloat.greatestFiniteMagnitude
        for (dx, dy) in offsets {
            let cx = min(max(clampedX + dx, minX), rightLimit)
            let cy = min(max(clampedY + dy, minY), maxY)
            let candidateRect = CGRect(x: cx - measured.width / 2 - 2, y: cy - measured.height / 2 - 1, width: measured.width + 4, height: measured.height + 2)
            let score = collisionScore(for: candidateRect, centerY: cy)
            if score == 0 {
                drawPoint = CGPoint(x: cx, y: cy)
                drawRect = candidateRect
                break
            }
            if score < bestScore {
                bestScore = score
                drawPoint = CGPoint(x: cx, y: cy)
                drawRect = candidateRect
            }
        }

        occupiedLabels.append(drawRect)
        let haloOffset: CGFloat = serverStyle ? 1.5 : 1.1
        for dx in [-haloOffset, 0, haloOffset] {
            for dy in [-haloOffset, 0, haloOffset] where dx != 0 || dy != 0 {
                clipped.draw(haloResolved, at: CGPoint(x: drawPoint.x + dx, y: drawPoint.y + dy), anchor: .center)
            }
        }
        clipped.draw(fgResolved, at: drawPoint, anchor: .center)
    }

    let powerFontSize: CGFloat = serverStyle ? 30.0 : 14.0
    let calloutEntries: [(callout: AnalysisCallout?, fallbackLeg: AnalysisLeg?, defaultColor: Color)] = [
        (geometry.powerCallouts?.impulse,
         geometry.waveLegs?.first(where: { $0.isSignalImpulse == true }),
         Color(red: 0.02, green: 0.59, blue: 0.41)),
        (geometry.powerCallouts?.pullback,
         geometry.waveLegs?.first(where: { $0.isSignalPullback == true }),
         Color(red: 0.86, green: 0.34, blue: 0.05))
    ]
    if let power = layout.approachPower, let impulse = geometry.powerCallouts?.impulse,
       let turn = geometry.oteZone?.returnTurnTime, let price = geometry.oteZone?.returnPrice,
       let startX = x(impulse.endTime), let endX = x(turn) {
        let startY = priceY(impulse.endPrice)
        let endY = priceY(price)
        var guide = Path()
        guide.move(to: CGPoint(x: startX, y: startY))
        guide.addLine(to: CGPoint(x: endX, y: endY))
        clipped.stroke(
            guide,
            with: .color(Color.indigo.opacity(0.85)),
            style: StrokeStyle(lineWidth: serverStyle ? 2.2 : 1.1, dash: [5, 4])
        )
        if endX >= plot.minX && endX <= plot.maxX {
            let r: CGFloat = serverStyle ? 4.5 : 2.8
            let ring = Path(ellipseIn: CGRect(x: endX - r, y: endY - r, width: r * 2, height: r * 2))
            clipped.fill(ring, with: .color(.white))
            clipped.stroke(ring, with: .color(.indigo), lineWidth: serverStyle ? 2.0 : 1.2)
        }
        let point = CGPoint(x: (startX + endX) / 2, y: (startY + endY) / 2)
        drawFramelessPowerNumber(String(format: "%.1f", power), at: point, color: .indigo, fontSize: powerFontSize)
    }
    for (idx, entry) in calloutEntries.enumerated() {
        let isPullback = idx == 1
        if let callout = entry.callout {
            let startX = x(callout.startTime) ?? plot.minX
            let endX = x(callout.endTime) ?? plot.maxX
            let startY = priceY(callout.startPrice)
            let endY = priceY(callout.endPrice)
            let color = analysisColor(callout.textHex ?? callout.borderHex, fallback: entry.defaultColor)
            if isPullback && callout.startPrice.isFinite && callout.endPrice.isFinite {
                var guide = Path()
                guide.move(to: CGPoint(x: startX, y: startY))
                guide.addLine(to: CGPoint(x: endX, y: endY))
                clipped.stroke(
                    guide,
                    with: .color(color.opacity(0.85)),
                    style: StrokeStyle(lineWidth: serverStyle ? 2.2 : 1.1, dash: [5, 4])
                )
                let r: CGFloat = serverStyle ? 4.5 : 2.8
                for (ptX, ptY) in [(x(callout.startTime), startY), (x(callout.endTime), endY)] {
                    guard let cx = ptX, cx >= plot.minX, cx <= plot.maxX else { continue }
                    let ring = Path(ellipseIn: CGRect(x: cx - r, y: ptY - r, width: r * 2, height: r * 2))
                    clipped.fill(ring, with: .color(.white))
                    clipped.stroke(ring, with: .color(color), lineWidth: serverStyle ? 2.0 : 1.2)
                }
            }
            let midX = (startX + endX) / 2
            let yNudge: CGFloat = isPullback && abs(endX - startX) < (serverStyle ? 28 : 12) ? (serverStyle ? -18 : -10) : 0
            let midY = (startY + endY) / 2 + yNudge
            let text: String = {
                if let val = callout.value, val.isFinite {
                    return String(format: "%.1f", val)
                }
                let digits = callout.label.replacingOccurrences(of: "IMP ", with: "").replacingOccurrences(of: "PB ", with: "")
                return digits.trimmingCharacters(in: .whitespacesAndNewlines)
            }()
            drawFramelessPowerNumber(text, at: CGPoint(x: midX, y: midY), color: color, fontSize: powerFontSize, keepLeftOfLiveCandle: isPullback)
        } else if let leg = entry.fallbackLeg, let power = leg.power, power.isFinite {
            let startX = x(leg.startTime) ?? plot.minX
            let endX = x(leg.endTime) ?? plot.maxX
            let startY = priceY(leg.startPrice)
            let endY = priceY(leg.endPrice)
            let color = analysisColor(leg.colorHex, fallback: entry.defaultColor)
            if isPullback && leg.startPrice.isFinite && leg.endPrice.isFinite {
                var guide = Path()
                guide.move(to: CGPoint(x: startX, y: startY))
                guide.addLine(to: CGPoint(x: endX, y: endY))
                clipped.stroke(
                    guide,
                    with: .color(color.opacity(0.85)),
                    style: StrokeStyle(lineWidth: serverStyle ? 2.2 : 1.1, dash: [5, 4])
                )
                let r: CGFloat = serverStyle ? 4.5 : 2.8
                for (ptX, ptY) in [(x(leg.startTime), startY), (x(leg.endTime), endY)] {
                    guard let cx = ptX, cx >= plot.minX, cx <= plot.maxX else { continue }
                    let ring = Path(ellipseIn: CGRect(x: cx - r, y: ptY - r, width: r * 2, height: r * 2))
                    clipped.fill(ring, with: .color(.white))
                    clipped.stroke(ring, with: .color(color), lineWidth: serverStyle ? 2.0 : 1.2)
                }
            }
            let midX = (startX + endX) / 2
            let midY = (startY + endY) / 2
            drawFramelessPowerNumber(String(format: "%.1f", power), at: CGPoint(x: midX, y: midY), color: color, fontSize: powerFontSize, keepLeftOfLiveCandle: isPullback)
        }
    }

    // Orange ring on the live (signal) candle.
    if let live = geometry.liveCandle, let close = live.close, close.isFinite, let lx = x(live.time) {
        let liveR: CGFloat = serverStyle ? 7 : 4.5
        let ring = Path(ellipseIn: CGRect(x: lx - liveR, y: priceY(close) - liveR, width: liveR * 2, height: liveR * 2))
        clipped.stroke(ring, with: .color(analysisColor(geometry.renderRules?.liveCandleHighlightColorHex,
                                                        fallback: Color(red: 0.96, green: 0.62, blue: 0.04))), lineWidth: serverStyle ? 2 : 1.3)
    }
}

nonisolated func serverChartDateFormatter(_ format: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = format
    return formatter
}

nonisolated struct ServerTradeChartHeader {
    let ticker: String
    let timeframe: String
    let priceReference: String?
    let label: String
    let direction: String
    let analysis: AnalysisGeometry?

    private static let timestampFormatter = serverChartDateFormatter("yyyy-MM-dd HH:mm 'UTC'")

    func draw(in context: inout GraphicsContext, layout: ChartLayout, canvasHeight: CGFloat = 720) {
        let background = Path(CGRect(x: 0, y: 0, width: 1280, height: max(720, canvasHeight)))
        context.fill(background, with: .color(.white))
        context.fill(Path(CGRect(x: 0, y: 0, width: 1280, height: 58)), with: .color(ServerChartStyle.header))
        let rule = Path { path in
            path.move(to: CGPoint(x: 0, y: 58))
            path.addLine(to: CGPoint(x: 1280, y: 58))
        }
        context.stroke(rule, with: .color(ServerChartStyle.border), lineWidth: 1)

        let ink = ServerChartStyle.axis
        let headingFont = ticker.unicodeScalars.allSatisfy { $0.isASCII }
            ? ServerChartFonts.heading(20)
            : Font.system(size: 20, weight: .bold)
        let symbol = context.resolve(Text(verbatim: ticker).font(headingFont).foregroundColor(ink))
        context.draw(symbol, at: CGPoint(x: 18, y: 28), anchor: .leading)
        var nextX = 28 + symbol.measure(in: CGSize(width: 400, height: 32)).width

        func badge(_ text: String, ink: Color, fill: Color, border: Color? = nil, minWidth: CGFloat = 0) {
            let label = context.resolve(Text(verbatim: text)
                .font(ServerChartFonts.mono(11.5, bold: true)).foregroundColor(ink))
            let width = max(minWidth, label.measure(in: CGSize(width: 400, height: 24)).width + 18)
            let box = CGRect(x: nextX, y: 15, width: width, height: 26)
            let shape = Path(roundedRect: box, cornerRadius: 5)
            context.fill(shape, with: .color(fill))
            if let border { context.stroke(shape, with: .color(border), lineWidth: 1) }
            context.draw(label, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
            nextX = box.maxX + 8
        }

        let bearish = direction == "bearish"
        let side = bearish ? ServerChartStyle.down : ServerChartStyle.up
        let palette = analysis?.renderRules?.palette
        let zoneColor = analysisColor(palette?.line, fallback: .blue)
        badge(timeframe, ink: .white, fill: ink, minWidth: 52)
        if !label.isEmpty, ["bullish", "bearish"].contains(direction) {
            badge("\(bearish ? "↘" : "↗")  \(label)", ink: zoneColor,
                  fill: analysisColor(palette?.pillBg, fallback: .blue.opacity(0.06)),
                  border: analysisColor(palette?.pillBorder, fallback: .blue.opacity(0.45)))
            badge(bearish ? "SELL" : "BUY", ink: side, fill: side.opacity(0.08), border: side.opacity(0.4), minWidth: 58)
        }
        if let touched = analysis?.liveCandle?.touchLevelCode {
            let color = Color(red: 0.58, green: 0.25, blue: 0.05)
            badge(touched, ink: color, fill: .yellow.opacity(0.13), border: .orange.opacity(0.5), minWidth: 104)
        }
        if let power = analysis?.powerComparison, let impulse = power.impulsePower, let pullback = power.pullbackPower {
            let ratio = power.powerRatio.map { String(format: " (%.1fx)", $0) } ?? ""
            let grade = power.grade.map { " · \($0)" } ?? ""
            badge("IMP \(String(format: "%.1f", impulse)) vs PB \(String(format: "%.1f", pullback))\(ratio)\(grade)",
                  ink: side, fill: side.opacity(0.06), border: side.opacity(0.4))
        }

        guard let latest = layout.slice.last else { return }
        let stamp = Self.timestampFormatter.string(from: Date(timeIntervalSince1970: latest.time))
        let price = layout.priceText(latest.close)
        let retracement: String
        if let live = analysis?.liveCandle, live.time == latest.time, live.close == latest.close,
           let percentage = live.retracementPct {
            retracement = String(format: " (%.1f%%)", percentage)
        } else if let wave = analysis?.wave, wave.extreme.price != wave.origin.price {
            let ratio = (wave.extreme.price - latest.close) / (wave.extreme.price - wave.origin.price) * 100
            retracement = String(format: " (%.1f%%)", ratio)
        } else {
            retracement = ""
        }
        context.draw(Text(verbatim: price + retracement)
            .font(ServerChartFonts.mono(15, bold: true)).foregroundColor(ink),
                     at: CGPoint(x: 1259, y: 21), anchor: .trailing)
        context.draw(Text(verbatim: "Structura | \(stamp) | \(layout.slice.count) bars")
            .font(ServerChartFonts.mono(10.5)).foregroundColor(ink.opacity(0.85)),
                     at: CGPoint(x: 1259, y: 42), anchor: .trailing)
    }
}

extension AnalysisGeometry {
    // Mirror computeWavePowerRaw for the extreme-to-hunt leg. The scanner's
    // pullback callout starts at the hunt and measures a different movement.
    nonisolated func approachPower(in candles: [Candle]) -> Double? {
        guard let zone = oteZone, zone.returnHunt == true,
              let turn = zone.returnTurnTime, let price = zone.returnPrice, price > 0,
              let impulse = powerCallouts?.impulse, impulse.endPrice > 0,
              let start = candles.firstIndex(where: { $0.time == impulse.endTime }),
              let end = candles.firstIndex(where: { $0.time == turn }), end > start else { return nil }
        var atr = candles[0].high - candles[0].low
        var ratios = [Double]()
        var path = 0.0
        for (i, bar) in candles.enumerated() {
            if i > 0 {
                let previous = candles[i - 1].close
                let range = max(bar.high - bar.low, abs(bar.high - previous), abs(bar.low - previous))
                atr += (range - atr) / Double(min(i + 1, 20))
                if i > start && i <= end { path += abs(bar.close - previous) }
            }
            if i >= candles.count - 600 && bar.close > 0 && atr > 0 { ratios.append(atr / bar.close) }
        }
        guard !ratios.isEmpty else { return nil }
        ratios.sort()
        let base = max(ratios[ratios.count / 2], 0.0005)
        let efficiency = path > 1e-12 ? min(1, max(0.08, abs(price - impulse.endPrice) / path)) : 1
        let distance = abs(log(price / impulse.endPrice))
        let raw = distance * pow(efficiency, 0.75) * 4 / (base * pow(Double(end - start), 0.85))
        return raw.isFinite ? max(0.1, raw) : nil
    }
}
