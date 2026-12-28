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
            powerComparison: nil
        )
    }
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
        let key = "\(trimmed)|\(symbol.uppercased())|\(timeframe.lowercased())"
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
            while entries.count > 48,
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
                   ), files.count > 40 {
                    let sorted = files.sorted { lhs, rhs in
                        let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                        let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                        return lDate < rDate
                    }
                    for obsolete in sorted.prefix(files.count - 40) {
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
                return "این سیگنال هم‌اکنون از لیست فعال OTE سرور خارج شده است؛ محدودهٔ OTE ثبت‌شده به‌صورت زنده روی چارت نمایش داده می‌شود."
            case .server(let status):
                return "درخواست تحلیل به سرور ناموفق بود (HTTP \(status))."
            case .invalidResponse:
                return "قالب پاسخ تحلیل سرور قابل خواندن نیست."
            }
        }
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
                                  avoiding occupied: inout [CGRect]) {
    let resolved = context.resolve(Text(verbatim: text).font(ServerChartFonts.mono(fontSize, bold: true))
        .foregroundColor(textColor))
    let measured = resolved.measure(in: CGSize(width: 400, height: 40))
    let size = CGSize(
        width: measured.width + (compact ? 3.8 : 10),
        height: measured.height + (compact ? 1.8 : 4)
    )
    var origin = CGPoint(x: point.x - size.width * anchor.x, y: point.y - size.height * anchor.y)
    if let bounds {
        if bounds.width > size.width { origin.x = min(max(origin.x, bounds.minX), bounds.maxX - size.width) }
        if bounds.height > size.height { origin.y = min(max(origin.y, bounds.minY), bounds.maxY - size.height) }
    }
    let rect = CGRect(origin: origin, size: size)
    let spacing: CGFloat = compact ? 1.6 : -2
    if occupied.contains(where: { $0.intersects(rect.insetBy(dx: spacing, dy: spacing)) }) { return }
    occupied.append(rect)
    let path = Path(roundedRect: rect, cornerRadius: compact ? 2.0 : 4)
    context.fill(path, with: .color(fill.opacity(compact ? 0.86 : 1.0)))
    if let border { context.stroke(path, with: .color(border), lineWidth: compact ? 0.5 : 1) }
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
                        size: serverStyle ? 30 : 11,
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
                            size: serverStyle ? 28 : 10,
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
                    size: serverStyle ? 30 : 11,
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
    let pillSize: CGFloat = serverStyle ? 30 : 11
    let otePillSize: CGFloat = serverStyle ? 31 : 11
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

    var breaks = geometry.breaks ?? []
    if let trigger = geometry.triggerBreak, !breaks.contains(where: { $0.id == trigger.id }) { breaks.append(trigger) }

    func visibleBreakSpan(_ item: AnalysisBreak) -> (CGFloat, CGFloat)? {
        guard item.startTime <= item.endTime,
              item.endTime >= candles[0].time, item.startTime <= candles[candles.count - 1].time else { return nil }
        let start = item.startTime < candles[0].time ? plot.minX : x(item.startTime)
        let end = item.endTime > candles[candles.count - 1].time ? plot.maxX : x(item.endTime)
        guard let start, let end, end >= start else { return nil }
        return (start, end)
    }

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

    if !aboveCandles {
        if let zone = geometry.oteZone, let box = zoneBox(zone) {
            let rect = CGRect(x: box.left, y: box.upper, width: box.right - box.left, height: box.lower - box.upper)
            clipped.fill(Path(rect), with: .color(tint.opacity(0.10)))
            clipped.stroke(Path(rect), with: .color(tint), style: StrokeStyle(lineWidth: serverStyle ? 1.5 : 0.9, dash: zone.borderStyle == "dashed" ? [4, 3] : []))
        }
        for item in breaks where item.isTrigger != true && item.drawLayer != "above_candles" { drawBreakLine(item) }
        return
    }

    for item in breaks where item.isTrigger == true || item.drawLayer == "above_candles" { drawBreakLine(item) }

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
        let tagHeight: CGFloat = serverStyle ? 16 : 10
        let tagWidth: CGFloat = serverStyle ? 108 : 50
        var drawnTagYs: [CGFloat] = []
        for price in [zone.fib618, zone.fib786] where price.isFinite {
            let y = priceY(price)
            guard y >= tagHeight / 2 + 1, y <= plot.height - tagHeight / 2 - 1 else { continue }
            if abs(y - lastY) < (serverStyle ? 18 : 13) { continue }
            if !serverStyle, drawnTagYs.contains(where: { abs($0 - y) < tagHeight + 1 }) { continue }
            drawnTagYs.append(y)
            let isHit = levels.contains { $0.isHitLevel == true && abs($0.price - price) < abs(price) * 1e-9 + 1e-15 }
            let tagRect = CGRect(x: plot.maxX + 1, y: y - tagHeight / 2, width: tagWidth, height: tagHeight)
            let tag = Path(roundedRect: tagRect, cornerRadius: serverStyle ? 3 : 2.5)
            if !isHit && !serverStyle {
                context.fill(tag, with: .color(ChartPalette.background))
            }
            context.fill(tag, with: .color(isHit ? tint : tint.opacity(serverStyle ? 0.1 : 0.14)))
            context.stroke(tag, with: .color(tint.opacity(0.6)), lineWidth: serverStyle ? 1 : 0.7)
            context.draw(Text(layout.priceText(price)).font(ServerChartFonts.mono(serverStyle ? 9 : 6.0, bold: true))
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

    // Impulse / pullback power numbers: always shown as clean, frameless bold text (no box/border)
    // with a subtle light halo so both impulse and pullback values stay readable from any angle.
    func drawFramelessPowerNumber(
        _ text: String,
        at point: CGPoint,
        color: Color,
        fontSize: CGFloat
    ) {
        let font = ServerChartFonts.mono(fontSize, bold: true)
        let haloResolved = clipped.resolve(Text(verbatim: text).font(font).foregroundColor(ChartPalette.background))
        let fgResolved = clipped.resolve(Text(verbatim: text).font(font).foregroundColor(color))
        let measured = fgResolved.measure(in: CGSize(width: 120, height: 32))
        let clampedX = min(max(point.x, plot.minX + measured.width / 2 + 4), plot.maxX - measured.width / 2 - 4)
        let clampedY = min(max(point.y, plot.minY + measured.height / 2 + 3), plot.maxY - measured.height / 2 - 3)
        let target = CGPoint(x: clampedX, y: clampedY)
        let rect = CGRect(x: clampedX - measured.width / 2 - 2, y: clampedY - measured.height / 2 - 1, width: measured.width + 4, height: measured.height + 2)
        // Skip only if directly on top of a higher-priority pill (never hide unnecessarily when shifted slightly).
        var drawPoint = target
        var drawRect = rect
        if occupiedLabels.contains(where: { $0.intersects(drawRect) }) {
            for dy in [-1, 1, -2, 2].map({ CGFloat($0) * (measured.height + 4) }) {
                let candidateY = min(max(clampedY + dy, plot.minY + measured.height / 2 + 3), plot.maxY - measured.height / 2 - 3)
                let candidateRect = CGRect(x: clampedX - measured.width / 2 - 2, y: candidateY - measured.height / 2 - 1, width: measured.width + 4, height: measured.height + 2)
                if !occupiedLabels.contains(where: { $0.intersects(candidateRect) }) {
                    drawPoint = CGPoint(x: clampedX, y: candidateY)
                    drawRect = candidateRect
                    break
                }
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

    let powerFontSize: CGFloat = serverStyle ? 42.0 : 15.0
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
            let midY = (startY + endY) / 2
            let text: String = {
                if let val = callout.value, val.isFinite {
                    return String(format: "%.1f", val)
                }
                let digits = callout.label.replacingOccurrences(of: "IMP ", with: "").replacingOccurrences(of: "PB ", with: "")
                return digits.trimmingCharacters(in: .whitespacesAndNewlines)
            }()
            drawFramelessPowerNumber(text, at: CGPoint(x: midX, y: midY), color: color, fontSize: powerFontSize)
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
            drawFramelessPowerNumber(String(format: "%.1f", power), at: CGPoint(x: midX, y: midY), color: color, fontSize: powerFontSize)
        }
    }

    // Break labels: trigger break badge first, then supporting structural breaks (without redundant "BREAK" suffix).
    let orderedBreaks = breaks.filter { $0.isTrigger == true } + breaks.filter { $0.isTrigger != true }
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
                     size: pillSize, compact: compact, within: plot, avoiding: &occupiedLabels)
            let ringRadius: CGFloat = serverStyle ? 4 : 2.5
            for cx in [x(item.startTime), x(item.endTime)].compactMap({ $0 }) {
                let ring = Path(ellipseIn: CGRect(x: cx - ringRadius, y: y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
                clipped.fill(ring, with: .color(.white))
                clipped.stroke(ring, with: .color(color), lineWidth: serverStyle ? 2 : 1.2)
            }
        } else if serverStyle {
            drawPill(&clipped, label, at: CGPoint(x: mid, y: y - 11), textColor: color, fill: pillFill,
                     border: color.opacity(0.5), size: pillSize, compact: compact, within: plot, avoiding: &occupiedLabels)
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

    func draw(in context: inout GraphicsContext, layout: ChartLayout) {
        let background = Path(CGRect(x: 0, y: 0, width: 1280, height: 720))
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
