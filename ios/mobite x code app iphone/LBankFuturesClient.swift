import CryptoKit
import Foundation
import Security
import SwiftUI
import UIKit
import Combine

// MARK: - Secure Keychain Storage (LBank Futures API)

struct LBankAPICredentials: Equatable {
    let apiKey: String
    let secretKey: String
}

enum LBankCredentials {
    private static let service = "Structura.LBankFutures"
    private static let apiKeyAccount = "api_key"
    private static let secretKeyAccount = "secret_key"

    private static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true
        ]
    }

    static func sanitize(_ raw: String) -> String {
        let forbiddenScalars = CharacterSet.whitespacesAndNewlines
            .union(.controlCharacters)
            .union(.illegalCharacters)
        let filtered = raw.unicodeScalars.filter { scalar in
            if forbiddenScalars.contains(scalar) { return false }
            let v = scalar.value
            if (0x200B...0x200F).contains(v) || (0x202A...0x202E).contains(v) || (0x2060...0x206F).contains(v) || v == 0xFEFF {
                return false
            }
            return true
        }
        return String(String.UnicodeScalarView(filtered))
    }

    private static func readString(account: String) -> String? {
        var req = query(account: account)
        req[kSecReturnData as String] = true
        req[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(req as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let raw = String(data: data, encoding: .utf8) else { return nil }
        let str = sanitize(raw)
        return str.isEmpty ? nil : str
    }

    private static func saveString(_ value: String, account: String) throws {
        let trimmed = sanitize(value)
        let data = Data(trimmed.utf8)
        let baseQuery = query(account: account)
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var entry = baseQuery
            entry[kSecValueData as String] = data
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else {
                throw LBankError.keychainError
            }
        } else if updateStatus != errSecSuccess {
            throw LBankError.keychainError
        }
    }

    static func read() -> LBankAPICredentials? {
        guard let apiKey = readString(account: apiKeyAccount),
              let secretKey = readString(account: secretKeyAccount) else {
            return nil
        }
        return LBankAPICredentials(apiKey: apiKey, secretKey: secretKey)
    }

    static var isConfigured: Bool {
        read() != nil
    }

    static func maskedApiKeyPreview() -> String? {
        guard let key = readString(account: apiKeyAccount) else { return nil }
        guard key.count >= 8 else { return "••••" }
        return "\(key.prefix(4))••••\(key.suffix(4))"
    }

    static func save(apiKey: String, secretKey: String) throws {
        let cleanKey = sanitize(apiKey)
        let cleanSecret = sanitize(secretKey)
        guard cleanKey.count >= 12, cleanSecret.count >= 12 else {
            throw LBankError.invalidCredentials
        }
        try saveString(cleanKey, account: apiKeyAccount)
        try saveString(cleanSecret, account: secretKeyAccount)
    }

    static func clear() {
        SecItemDelete(query(account: apiKeyAccount) as CFDictionary)
        SecItemDelete(query(account: secretKeyAccount) as CFDictionary)
    }
}

// MARK: - Errors

enum LBankError: LocalizedError {
    case notConfigured
    case invalidCredentials
    case keychainError
    case invalidURL
    case unsupportedSymbol(String)
    case invalidRiskAmount
    case invalidPriceLevels
    case quantityTooSmall
    case notionalTooSmall(Double)
    case httpError(Int, String)
    case apiError(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            "کلیدهای API صرافی LBank هنوز در تنظیمات ثبت نشده‌اند."
        case .invalidCredentials:
            "API Key یا Secret Key نامعتبر است."
        case .keychainError:
            "خطا در ذخیره یا خواندن کلید از Keychain آیفون."
        case .invalidURL:
            "آدرس درخواست LBank نامعتبر است."
        case .unsupportedSymbol(let sym):
            "نماد \(sym) در بخش فیوچرز LBank (SwapU) پشتیبانی نمی‌شود."
        case .invalidRiskAmount:
            "مبلغ حداکثر ضرر باید عددی بزرگ‌تر از صفر باشد."
        case .invalidPriceLevels:
            "سطوح ورود یا حد ضرر برای محاسبه حجم معتبر نیستند."
        case .quantityTooSmall:
            "با این مبلغ ضرر، حجم معامله از حداقل مجاز قرارداد LBank کمتر می‌شود."
        case .notionalTooSmall(let minUsd):
            "ارزش کل این سفارش از حداقل مجاز قرارداد ($\(String(format: "%.2g", minUsd))) کمتر است؛ مبلغ ریسک را کمی افزایش دهید."
        case .httpError(let code, let detail):
            "خطای ارتباط با LBank (کد \(code))\(detail.isEmpty ? "" : ": \(detail)")"
        case .apiError(let msg):
            "پاسخ خطا از LBank: \(msg)"
        case .invalidResponse:
            "پاسخ نامعتبر از سرور LBank دریافت شد."
        }
    }
}

// MARK: - Execution Source & Persistence (Distinguishes LBank trades vs Telegram-only confirmations)

enum TradeExecutionSource: String, Codable, Equatable {
    case lbankFutures = "lbank_futures"
    case telegramOnly = "telegram_only"

    var badgeTitle: String {
        switch self {
        case .lbankFutures: "معامله LBank"
        case .telegramOnly: "تأیید دستی (ژورنال)"
        }
    }
}

struct LBankExecutionRecord: Codable, Identifiable, Equatable {
    var id: String { signalId }
    let signalId: String
    let symbol: String
    let side: String // "long" | "short"
    let orderId: String?
    let riskUsd: Double
    let actualRiskUsd: Double
    let expectedProfitUsd: Double
    let rrRatio: Double
    let leverage: Int
    let quantity: Double
    let notionalUsd: Double
    let marginUsd: Double
    let entryPrice: Double
    let stopLoss: Double
    let takeProfit: Double
    let executedAt: Date
    var status: String // "submitted" | "failed"
    var message: String?
}

@MainActor
final class LBankExecutionStore: ObservableObject {
    static let shared = LBankExecutionStore()

    @Published private(set) var recordsBySignalID: [String: LBankExecutionRecord] = [:]
    @Published private(set) var hasConfiguredKeys: Bool
    @Published private(set) var maskedKeyPreview: String?
    @Published private(set) var lastConnectionCheck: Date?
    @Published private(set) var isConnected: Bool?
    @Published private(set) var availableUSDT: Double?
    @Published private(set) var lastLatencyMs: Int?
    @Published private(set) var lastConnectionError: String?
    @Published private(set) var isTestingConnection = false
    @Published private(set) var detectedEgressIP: String?
    @Published private(set) var detectedEgressCountry: String?
    @Published private(set) var isCheckingEgressIP = false

    private static let storageKey = "lbank_execution_records_v1"

    private init() {
        hasConfiguredKeys = LBankCredentials.isConfigured
        maskedKeyPreview = LBankCredentials.maskedApiKeyPreview()
        load()
    }

    func refreshConfiguredStatus() {
        let configured = LBankCredentials.isConfigured
        let preview = LBankCredentials.maskedApiKeyPreview()
        if hasConfiguredKeys != configured {
            hasConfiguredKeys = configured
        }
        if maskedKeyPreview != preview {
            maskedKeyPreview = preview
        }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? AppMainCoders.decoder.decode([String: LBankExecutionRecord].self, from: data) else {
            return
        }
        recordsBySignalID = decoded
    }

    private func save() {
        guard let data = try? AppMainCoders.encoder.encode(recordsBySignalID) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }

    func recordExecution(_ record: LBankExecutionRecord) {
        recordsBySignalID[record.signalId] = record
        save()
    }

    func clearAllRecords() {
        recordsBySignalID.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.storageKey)
    }

    func submittedRecord(for signalId: String) -> LBankExecutionRecord? {
        guard let rec = recordsBySignalID[signalId], rec.status == "submitted" else { return nil }
        return rec
    }

    func executionSource(for signalId: String) -> TradeExecutionSource {
        submittedRecord(for: signalId) != nil ? .lbankFutures : .telegramOnly
    }

    var totalSubmittedCount: Int {
        recordsBySignalID.values.filter { $0.status == "submitted" }.count
    }

    func refreshEgressIP() async {
        guard !isCheckingEgressIP else { return }
        isCheckingEgressIP = true
        defer { isCheckingEgressIP = false }
        if let trace = await LBankFuturesAPI.fetchEgressIPSeenByLBank() {
            detectedEgressIP = trace.ip
            detectedEgressCountry = trace.country
        }
    }

    func testConnection() async -> Bool {
        guard !isTestingConnection else { return isConnected ?? false }
        refreshConfiguredStatus()
        isTestingConnection = true
        defer { isTestingConnection = false }

        async let traceTask = LBankFuturesAPI.fetchEgressIPSeenByLBank()
        do {
            let status = try await LBankFuturesAPI.testConnection()
            if let trace = await traceTask {
                detectedEgressIP = trace.ip
                detectedEgressCountry = trace.country
            }
            isConnected = true
            availableUSDT = status.availableUSDT
            lastLatencyMs = status.latencyMs
            lastConnectionError = nil
            lastConnectionCheck = Date()
            return true
        } catch {
            if let trace = await traceTask {
                detectedEgressIP = trace.ip
                detectedEgressCountry = trace.country
            }
            isConnected = false
            availableUSDT = nil
            lastLatencyMs = nil
            lastConnectionError = error.localizedDescription
            lastConnectionCheck = Date()
            return false
        }
    }

    func clearConnectionState() {
        isConnected = nil
        availableUSDT = nil
        lastLatencyMs = nil
        lastConnectionError = nil
        lastConnectionCheck = nil
    }
}

// MARK: - Risk & Position Sizing Engine

struct LBankInstrumentSpec: Equatable, Sendable {
    let symbol: String
    let volumeStep: Double
    let minVolume: Double
    let priceTick: Double
    let minNotionalUsd: Double
    let maxLeverage: Int
}

struct LBankRiskPlan: Equatable {
    let symbol: String
    let isLong: Bool
    let entryPrice: Double
    let stopLoss: Double
    let takeProfit: Double
    let rrRatio: Double
    let requestedRiskUsd: Double
    let actualRiskUsd: Double
    let expectedProfitUsd: Double
    let quantity: Double
    let notionalUsd: Double
    let leverage: Int
    let marginUsd: Double
    let estimatedLiquidationPrice: Double
    let isLiquidationCloserThanSL: Bool
    let riskDistancePct: Double
}

enum LBankRiskCalculator {
    /// Normalizes pairs like `BTC/USDT`, `btc_usdt`, `BTC-USDT` into LBank Futures V3 format (`BTCUSDT`).
    static func normalizedFuturesSymbol(_ raw: String) -> String? {
        let upper = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "/", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard upper.hasSuffix("USDT"), upper.count >= 6 else { return nil }
        return upper
    }

    private static func cleanDecimal(_ value: Double, step: Double) -> Double {
        guard value.isFinite, step > 0, step < 1000 else { return value }
        let rawDecimals = Int(ceil(-log10(step) - 1e-9))
        let decimals = max(0, min(10, rawDecimals))
        let factor = pow(10.0, Double(decimals))
        return (value * factor).rounded() / factor
    }

    private static func floorToStep(_ value: Double, step: Double) -> Double {
        guard step > 0, value.isFinite else { return value }
        let units = floor((value / step) + 1e-12)
        let rounded = cleanDecimal(units * step, step: step)
        return rounded > 0 ? rounded : 0
    }

    private static func snapToTick(_ value: Double, tick: Double) -> Double {
        guard tick > 0, value.isFinite else { return value }
        let units = (value / tick).rounded()
        let snapped = cleanDecimal(units * tick, step: tick)
        return snapped > 0 ? snapped : value
    }

    static func calculate(
        symbol: String,
        isLong: Bool,
        entryPrice: Double,
        stopLoss: Double,
        rrRatio: Double,
        riskUsd: Double,
        leverage: Int,
        spec: LBankInstrumentSpec? = nil
    ) throws -> LBankRiskPlan {
        guard let normalized = normalizedFuturesSymbol(symbol) else {
            throw LBankError.unsupportedSymbol(symbol)
        }
        guard riskUsd.isFinite, riskUsd > 0 else {
            throw LBankError.invalidRiskAmount
        }
        guard entryPrice.isFinite, stopLoss.isFinite, entryPrice > 0, stopLoss > 0 else {
            throw LBankError.invalidPriceLevels
        }
        let safeRatio = max(0.25, rrRatio.isFinite ? rrRatio : 1.0)
        if isLong && stopLoss >= entryPrice { throw LBankError.invalidPriceLevels }
        if !isLong && stopLoss <= entryPrice { throw LBankError.invalidPriceLevels }

        let snappedSL: Double
        if let tick = spec?.priceTick, tick > 0 {
            let candidate = snapToTick(stopLoss, tick: tick)
            if (isLong && candidate < entryPrice) || (!isLong && candidate > entryPrice) {
                snappedSL = candidate
            } else {
                snappedSL = stopLoss
            }
        } else {
            snappedSL = stopLoss
        }

        let riskDistance = abs(entryPrice - snappedSL)
        guard riskDistance > 0 else {
            throw LBankError.invalidPriceLevels
        }

        let safeLeverage = max(1, min(spec?.maxLeverage ?? 125, leverage))
        let rawTP = isLong
            ? entryPrice + (riskDistance * safeRatio)
            : entryPrice - (riskDistance * safeRatio)
        let takeProfit: Double
        if let tick = spec?.priceTick, tick > 0 {
            let candidate = snapToTick(rawTP, tick: tick)
            if (isLong && candidate > entryPrice) || (!isLong && candidate < entryPrice) {
                takeProfit = candidate
            } else {
                takeProfit = rawTP
            }
        } else {
            takeProfit = rawTP
        }

        let rawQty = riskUsd / riskDistance
        let defaultStep = rawQty >= 100 ? 1.0 : (rawQty >= 1 ? 0.01 : (rawQty >= 0.01 ? 0.001 : 0.0001))
        let step = (spec?.volumeStep ?? 0) > 0 ? spec!.volumeStep : defaultStep
        let minVol = (spec?.minVolume ?? 0) > 0 ? spec!.minVolume : step

        let qty = floorToStep(rawQty, step: step)
        guard qty >= minVol else {
            throw LBankError.quantityTooSmall
        }

        let actualRiskUsd = qty * riskDistance
        let expectedProfitUsd = qty * abs(takeProfit - entryPrice)
        let notionalUsd = qty * entryPrice
        if let minNotional = spec?.minNotionalUsd, minNotional > 0, notionalUsd + 1e-9 < minNotional {
            throw LBankError.notionalTooSmall(minNotional)
        }
        let marginUsd = notionalUsd / Double(safeLeverage)

        // Conservative maintenance margin estimate (~0.5%) for safety alert
        let maintenanceRate = 0.005
        let estLiq = isLong
            ? max(0, entryPrice * (1.0 - (1.0 / Double(safeLeverage)) + maintenanceRate))
            : entryPrice * (1.0 + (1.0 / Double(safeLeverage)) - maintenanceRate)
        let liqTooClose = isLong ? (estLiq >= snappedSL) : (estLiq <= snappedSL)

        return LBankRiskPlan(
            symbol: normalized,
            isLong: isLong,
            entryPrice: entryPrice,
            stopLoss: snappedSL,
            takeProfit: takeProfit,
            rrRatio: safeRatio,
            requestedRiskUsd: riskUsd,
            actualRiskUsd: actualRiskUsd,
            expectedProfitUsd: expectedProfitUsd,
            quantity: qty,
            notionalUsd: notionalUsd,
            leverage: safeLeverage,
            marginUsd: marginUsd,
            estimatedLiquidationPrice: estLiq,
            isLiquidationCloserThanSL: liqTooClose,
            riskDistancePct: (riskDistance / entryPrice) * 100.0
        )
    }
}

// MARK: - LBank Futures REST API Client (V3 — openapi.lbank.com)

struct LBankConnectionResult: Sendable {
    let availableUSDT: Double
    let latencyMs: Int
    let serverTimeOffsetMs: Int64
}

struct LBankOrderResult: Sendable {
    let orderId: String
    let rawMessage: String
}

enum LBankFuturesAPI {
    private static let baseURL = "https://openapi.lbank.com"
    private static let category = "linear"
    private static let clientType = "API"

    nonisolated private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.waitsForConnectivity = false
        config.httpAdditionalHeaders = [
            "Accept": "application/json",
            "User-Agent": "StructuraTrading/1.0 iOS"
        ]
        return URLSession(configuration: config)
    }()

    nonisolated static func resetConnections() {
        session.reset {}
    }

    private static var instrumentCache: [String: (fetchedAt: Date, spec: LBankInstrumentSpec)] = [:]
    private static let cacheLock = NSLock()

    // MARK: V3 Signing (METHOD\nPATH\nQUERY\nBODY_HASH\nTIMESTAMP_NS\nNONCE -> HMAC-SHA256 hex)

    private static func newNonce() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    private static func timestampNs(serverOffsetMs: Int64 = 0) -> String {
        let now = Date().timeIntervalSince1970
        let localMs = Int64(now * 1000)
        let calibratedMs = localMs + serverOffsetMs
        return "\(calibratedMs)000000"
    }

    private static func sha256HexLower(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func canonicalQueryString(_ items: [(String, String)]) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return items
            .map { key, value in
                let ek = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
                let ev = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return (ek, ev)
            }
            .sorted { lhs, rhs in
                if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
                return lhs.1 < rhs.1
            }
            .map { "\($0.0)=\($0.1)" }
            .joined(separator: "&")
    }

    static func signV3(
        method: String,
        path: String,
        canonicalQuery: String,
        bodyBytes: Data?,
        timestampNs: String,
        nonce: String,
        secretKey: String
    ) -> String {
        let upperMethod = method.uppercased()
        let bodyHash = (upperMethod == "GET") ? "" : sha256HexLower(bodyBytes ?? Data())
        let qs = (upperMethod == "GET") ? canonicalQuery : ""
        let payload = "\(upperMethod)\n\(path)\n\(qs)\n\(bodyHash)\n\(timestampNs)\n\(nonce)"
        let key = SymmetricKey(data: Data(secretKey.utf8))
        let hmac = HMAC<SHA256>.authenticationCode(for: Data(payload.utf8), using: key)
        return hmac.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Transport (Direct to openapi.lbank.com)

    private static func executeRequest(
        method: String,
        path: String,
        canonicalQuery: String = "",
        bodyData: Data? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> (data: Data, statusCode: Int) {
        let urlString = canonicalQuery.isEmpty
            ? "\(baseURL)\(path)"
            : "\(baseURL)\(path)?\(canonicalQuery)"
        guard let url = URL(string: urlString) else { throw LBankError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = bodyData
        for (header, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: header)
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LBankError.invalidResponse }
        return (data, http.statusCode)
    }

    private static func formatHTTPErrorBody(_ data: Data, statusCode: Int) -> String {
        let raw = (String(data: data.prefix(2048), encoding: .utf8) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()
        let isHTML = lower.contains("<html") || lower.contains("<!doctype") || lower.contains("<head>") || lower.contains("<title>")

        if statusCode == 403 && (isHTML || lower.contains("forbidden") || lower.contains("openresty") || lower.contains("cloudflare")) {
            return "\u{200F}درگاه \u{2066}LBank V3\u{2069} درخواست را با کد \u{2066}403\u{2069} مسدود کرد (محدودیت فایروال یا منطقه \u{2066}VPN\u{2069})."
        }
        if isHTML {
            if let start = raw.range(of: "<title>", options: .caseInsensitive),
               let end = raw.range(of: "</title>", options: .caseInsensitive, range: start.upperBound..<raw.endIndex) {
                let title = raw[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty { return title }
            }
            return "پاسخ \u{2066}HTML\u{2069} از سرور دریافت شد."
        }
        if raw.count > 200 {
            return String(raw.prefix(200)) + "…"
        }
        return raw
    }

    private struct V3APIStatusError: Error {
        let code: Int
        let rawMessage: String
        var formatted: String { LBankFuturesAPI.formatV3Error(code: code, message: rawMessage) }
    }

    private static func formatV3Error(code: Int, message: String) -> String {
        switch code {
        case 1710004:
            return "\u{200F}دسترسی رد شد (کد \u{2066}1710004\u{2069}). در \u{2066}LBank\u{2069} بررسی کنید که کلید \u{2066}API\u{2069} روی «موتور معاملاتی جدید (\u{2066}V3\u{2069})» باشد و مجوز خواندن/سفارش فیوچرز روشن باشد."
        case 1710015:
            return "\u{200F}مجوز \u{2066}V3\u{2069} برای این کلید فعال نیست یا حساب هنوز \u{2066}V2\u{2069} است (کد \u{2066}1710015\u{2069})."
        case 1710016:
            return "\u{200F}آی‌پی فعلی شما مجاز نیست (کد \u{2066}1710016\u{2069}). مطمئن شوید \u{2066}VPN\u{2069} با \u{2066}IP\u{2069} ثابت ثبت‌شده در \u{2066}LBank\u{2069} روشن است."
        case 1710018:
            return "\u{200F}دسترسی ثبت سفارش \u{2066}API V3\u{2069} هنوز روی حساب \u{2066}LBank\u{2069} فعال نشده است (کد \u{2066}1710018\u{2069}). باید از پشتیبانی یا \u{2066}BD\u{2069} صرافی درخواست فعال‌سازی دهید."
        case 1710019:
            return "\u{200F}نوع دسترسی کلید با بخش فیوچرز هم‌خوانی ندارد (کد \u{2066}1710019\u{2069})."
        case 1710003:
            return "\u{200F}کلید \u{2066}API\u{2069} نامعتبر است (کد \u{2066}1710003\u{2069}). در تنظیمات ← اتصال \u{2066}LBank\u{2069} بررسی کنید که کلید جدید ذخیره شده و «تست اتصال» سبز باشد."
        case 1710005, 1710006, 1710007:
            return "\u{200F}اختلاف ساعت گوشی با سرور \u{2066}LBank\u{2069} یا خطای زمان (کد \u{2066}\(code)\u{2069}): \(message)"
        case 1710008, 1710022:
            return "\u{200F}امضای درخواست (\u{2066}Signature\u{2069}) نامعتبر است (کد \u{2066}\(code)\u{2069}). \u{2066}Secret Key\u{2069} را دوباره بررسی کنید."
        case 2021008, 2021032, 2021038, 2021044, 2021049:
            return "\u{200F}موجودی آزاد \u{2066}USDT\u{2069} برای مارجین این سفارش کافی نیست (کد \u{2066}\(code)\u{2069})."
        case 2021003, 2021004:
            return "\u{200F}حجم سفارش خارج از محدوده مجاز قرارداد \u{2066}LBank\u{2069} است (کد \u{2066}\(code)\u{2069})."
        case 2021043:
            return "\u{200F}حالت پوزیشن (تک‌طرفه / هج) با تنظیمات حساب \u{2066}LBank\u{2069} مطابقت ندارد (کد \u{2066}2021043\u{2069})."
        case 2021068:
            return "\u{200F}این نماد از حالت دوطرفه (\u{2066}Hedge\u{2069}) پشتیبانی نمی‌کند (کد \u{2066}2021068\u{2069})."
        default:
            return message.isEmpty ? "کد خطا \(code)" : "\(message) (کد \(code))"
        }
    }

    private static func fetchServerTimeOffsetMs() async throws -> (timestampMs: Int64, offsetMs: Int64) {
        let localBefore = Int64(Date().timeIntervalSince1970 * 1000)
        let (data, statusCode) = try await executeRequest(
            method: "POST",
            path: "/api/v3/market/time",
            bodyData: Data("{}".utf8),
            extraHeaders: [
                "Content-Type": "application/json",
                "ex-timestamp": timestampNs()
            ]
        )
        guard (200...299).contains(statusCode) else {
            let detail = formatHTTPErrorBody(data, statusCode: statusCode)
            throw LBankError.httpError(statusCode, detail.isEmpty ? "عدم دسترسی به زمان سرور" : detail)
        }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let dataObj = json["data"] as? [String: Any] {
            if let str = dataObj["serverTime"] as? String, let serverTs = Int64(str) {
                return (serverTs, serverTs - localBefore)
            }
            if let num = dataObj["serverTime"] as? NSNumber {
                let serverTs = num.int64Value
                return (serverTs, serverTs - localBefore)
            }
        }
        return (localBefore, 0)
    }

    private static func performSignedRequestRaw(
        method: String,
        path: String,
        queryItems: [(String, String)] = [],
        bodyObject: [String: Any]? = nil,
        credentials: LBankAPICredentials,
        serverOffsetMs: Int64
    ) async throws -> [String: Any] {
        let upperMethod = method.uppercased()
        let canonicalQS = (upperMethod == "GET") ? canonicalQueryString(queryItems) : ""
        let bodyBytes: Data?
        if upperMethod == "GET" {
            bodyBytes = nil
        } else if let bodyObject {
            bodyBytes = try JSONSerialization.data(withJSONObject: bodyObject, options: [])
        } else {
            bodyBytes = Data("{}".utf8)
        }

        let tsNs = timestampNs(serverOffsetMs: serverOffsetMs)
        let nonce = newNonce()
        let signature = signV3(
            method: upperMethod,
            path: path,
            canonicalQuery: canonicalQS,
            bodyBytes: bodyBytes,
            timestampNs: tsNs,
            nonce: nonce,
            secretKey: credentials.secretKey
        )

        var headers: [String: String] = [
            "ex-api-key": credentials.apiKey,
            "ex-timestamp": tsNs,
            "ex-nonce": nonce,
            "ex-signature": signature,
            "ex-client-type": clientType
        ]
        if upperMethod != "GET" {
            headers["Content-Type"] = "application/json"
        }

        let (data, statusCode) = try await executeRequest(
            method: upperMethod,
            path: path,
            canonicalQuery: canonicalQS,
            bodyData: bodyBytes,
            extraHeaders: headers
        )
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            let body = formatHTTPErrorBody(data, statusCode: statusCode)
            throw LBankError.httpError(statusCode, body)
        }
        guard (200...299).contains(statusCode) else {
            let msg = (json["message"] as? String) ?? (json["msg"] as? String) ?? ""
            throw LBankError.httpError(statusCode, msg)
        }
        if let code = (json["code"] as? NSNumber)?.intValue, code != 200 {
            let rawMsg = (json["message"] as? String) ?? (json["msg"] as? String) ?? ""
            throw V3APIStatusError(code: code, rawMessage: rawMsg)
        }
        return json
    }

    private static func performSignedRequest(
        method: String,
        path: String,
        queryItems: [(String, String)] = [],
        bodyObject: [String: Any]? = nil,
        credentials: LBankAPICredentials,
        serverOffsetMs: Int64
    ) async throws -> [String: Any] {
        do {
            return try await performSignedRequestRaw(
                method: method,
                path: path,
                queryItems: queryItems,
                bodyObject: bodyObject,
                credentials: credentials,
                serverOffsetMs: serverOffsetMs
            )
        } catch let statusErr as V3APIStatusError {
            throw LBankError.apiError(statusErr.formatted)
        }
    }

    // MARK: Public Instrument Rules (POST /api/v3/market/symbols)

    static func fetchInstrumentSpec(symbol: String) async -> LBankInstrumentSpec? {
        guard let normalized = LBankRiskCalculator.normalizedFuturesSymbol(symbol) else { return nil }
        let cached: LBankInstrumentSpec? = cacheLock.withLock {
            if let entry = instrumentCache[normalized], Date().timeIntervalSince(entry.fetchedAt) < 600 {
                return entry.spec
            }
            return nil
        }
        if let cached { return cached }

        let body: [String: Any] = ["category": category, "symbol": normalized]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body),
              let (data, statusCode) = try? await executeRequest(
                method: "POST",
                path: "/api/v3/market/symbols",
                bodyData: bodyData,
                extraHeaders: [
                    "Content-Type": "application/json",
                    "ex-timestamp": timestampNs()
                ]
              ),
              (200...299).contains(statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = json["data"] as? [String: Any],
              let list = dataObj["list"] as? [[String: Any]] else {
            return nil
        }

        let now = Date()
        cacheLock.withLock {
            for item in list {
                guard let rawSym = item["symbol"] as? String else { continue }
                let key = rawSym.uppercased().replacingOccurrences(of: "_", with: "")
                let volumeStep = parseDouble(item["quantityPrecision"] ?? item["volumeStep"] ?? item["lotSize"]) ?? 0.001
                let minVolume = parseDouble(item["minOrderQty"] ?? item["minOrderVolume"]) ?? volumeStep
                let priceTick = parseDouble(item["pricePrecision"] ?? item["priceTick"] ?? item["tickSize"]) ?? 0.0001
                let minNotional = parseDouble(item["minOrderAmount"] ?? item["minAmount"]) ?? 1.0
                let maxLev = Int(parseDouble(item["maxLeverage"] ?? item["leverage"]) ?? 50)
                instrumentCache[key] = (
                    now,
                    LBankInstrumentSpec(
                        symbol: key,
                        volumeStep: max(0.000001, volumeStep),
                        minVolume: max(0.000001, minVolume),
                        priceTick: max(0.00000001, priceTick),
                        minNotionalUsd: max(0, minNotional),
                        maxLeverage: max(1, maxLev)
                    )
                )
            }
        }
        return cacheLock.withLock { instrumentCache[normalized]?.spec }
    }

    // MARK: Connection Test (Time + Signed V3 Futures Wallet Balance)

    private static func probeV3ReadEndpoint(
        label: String,
        path: String,
        queryItems: [(String, String)],
        credentials: LBankAPICredentials,
        serverOffsetMs: Int64
    ) async -> String {
        do {
            _ = try await performSignedRequestRaw(
                method: "GET",
                path: path,
                queryItems: queryItems,
                credentials: credentials,
                serverOffsetMs: serverOffsetMs
            )
            return "\(label)=OK"
        } catch let err as V3APIStatusError {
            return "\(label)=\(err.code)"
        } catch {
            return "\(label)=ERR"
        }
    }

    static func fetchEgressIPSeenByLBank() async -> (ip: String, country: String?)? {
        guard let url = URL(string: "\(baseURL)/cdn-cgi/trace") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        var foundIP: String?
        var foundLoc: String?
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("ip=") {
                let value = String(line.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { foundIP = value }
            } else if line.hasPrefix("loc=") {
                let value = String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { foundLoc = value }
            }
        }
        guard let ip = foundIP else { return nil }
        return (ip, foundLoc)
    }

    static func testConnection() async throws -> LBankConnectionResult {
        guard let creds = LBankCredentials.read() else { throw LBankError.notConfigured }
        let start = Date()
        let (_, offsetMs) = try await fetchServerTimeOffsetMs()
        let json: [String: Any]
        do {
            json = try await performSignedRequestRaw(
                method: "GET",
                path: "/api/v3/account/wallet-balance",
                queryItems: [
                    ("category", category),
                    ("coins", "USDT")
                ],
                credentials: creds,
                serverOffsetMs: offsetMs
            )
        } catch let statusErr as V3APIStatusError {
            if statusErr.code == 1710016 {
                if let trace = await fetchEgressIPSeenByLBank() {
                    let loc = trace.country.map { " (\($0))" } ?? ""
                    throw LBankError.apiError("\(statusErr.formatted)\n\u{200F}آی‌پی ارسالی گوشی به \u{2066}LBank\u{2069}: \u{2066}\(trace.ip)\(loc)\u{2069} — این آی‌پی را در پنل API صرافی اضافه کنید.")
                }
            }
            if statusErr.code == 1710004 || statusErr.code == 1710015 {
                let spotWallet = await probeV3ReadEndpoint(
                    label: "spot",
                    path: "/api/v3/account/wallet-balance",
                    queryItems: [("category", "spot"), ("coins", "USDT")],
                    credentials: creds,
                    serverOffsetMs: offsetMs
                )
                let positions = await probeV3ReadEndpoint(
                    label: "positions",
                    path: "/api/v3/position/list",
                    queryItems: [("category", category), ("symbol", "BTCUSDT")],
                    credentials: creds,
                    serverOffsetMs: offsetMs
                )
                let feeRate = await probeV3ReadEndpoint(
                    label: "feeRate",
                    path: "/api/v3/account/fee-rate",
                    queryItems: [("category", category), ("symbol", "BTCUSDT")],
                    credentials: creds,
                    serverOffsetMs: offsetMs
                )
                let diag = "\n\u{200F}تست اندپوینت‌ها: \u{2066}wallet=\(statusErr.code) | \(spotWallet) | \(positions) | \(feeRate)\u{2069}"
                throw LBankError.apiError(statusErr.formatted + diag)
            }
            throw LBankError.apiError(statusErr.formatted)
        }
        let latencyMs = Int(Date().timeIntervalSince(start) * 1000)
        var avail: Double = 0
        if let dataObj = json["data"] as? [String: Any],
           let wallets = dataObj["currencyWalletList"] as? [[String: Any]],
           let usdt = wallets.first(where: { ($0["currency"] as? String)?.uppercased() == "USDT" }) {
            avail = parseDouble(usdt["availableBalance"] ?? usdt["walletBalance"] ?? usdt["marginBalance"]) ?? 0
        }
        return LBankConnectionResult(
            availableUSDT: avail,
            latencyMs: latencyMs,
            serverTimeOffsetMs: offsetMs
        )
    }

    // MARK: Place Futures Market Order with SL / TP (POST /api/v3/order/create)

    private static func fetchPositionIdx(
        symbol: String,
        isLong: Bool,
        credentials: LBankAPICredentials,
        serverOffsetMs: Int64
    ) async -> Int? {
        guard let json = try? await performSignedRequestRaw(
            method: "GET",
            path: "/api/v3/position/list",
            queryItems: [
                ("category", category),
                ("symbol", symbol)
            ],
            credentials: credentials,
            serverOffsetMs: serverOffsetMs
        ),
        let dataObj = json["data"] as? [String: Any],
        let list = dataObj["list"] as? [[String: Any]] else {
            return nil
        }

        for item in list {
            if let mode = (item["positionMode"] as? NSNumber)?.intValue
                ?? Int((item["positionMode"] as? String) ?? "") {
                if mode == 3 {
                    return isLong ? 1 : 2
                } else if mode == 0 {
                    return 0
                }
            }
        }

        if list.count >= 2 || list.contains(where: {
            let idx = ($0["positionIdx"] as? NSNumber)?.intValue ?? Int(($0["positionIdx"] as? String) ?? "")
            return idx == 1 || idx == 2
        }) {
            return isLong ? 1 : 2
        }
        return 0
    }

    static func placeFuturesOrder(plan: LBankRiskPlan) async throws -> LBankOrderResult {
        guard let creds = LBankCredentials.read() else { throw LBankError.notConfigured }
        let (_, offsetMs) = try await fetchServerTimeOffsetMs()

        // Best-effort leverage alignment (may return error if already set to requested value).
        let levStr = String(plan.leverage)
        _ = try? await performSignedRequestRaw(
            method: "POST",
            path: "/api/v3/position/set-leverage",
            bodyObject: [
                "category": category,
                "symbol": plan.symbol,
                "buyLeverage": levStr,
                "sellLeverage": levStr
            ],
            credentials: creds,
            serverOffsetMs: offsetMs
        )

        let primaryIdx = await fetchPositionIdx(
            symbol: plan.symbol,
            isLong: plan.isLong,
            credentials: creds,
            serverOffsetMs: offsetMs
        ) ?? 0

        func makeOrderBody(positionIdx: Int) -> [String: Any] {
            [
                "category": category,
                "symbol": plan.symbol,
                "side": plan.isLong ? "BUY" : "SELL",
                "orderType": "Market",
                "qty": formatPlainNumber(plan.quantity),
                "positionIdx": positionIdx,
                "orderLinkId": UUID().uuidString.lowercased(),
                "takeProfit": formatPlainNumber(plan.takeProfit),
                "stopLoss": formatPlainNumber(plan.stopLoss),
                "tpTriggerBy": "MarkPrice",
                "slTriggerBy": "MarkPrice"
            ]
        }

        let json: [String: Any]
        do {
            json = try await performSignedRequestRaw(
                method: "POST",
                path: "/api/v3/order/create",
                bodyObject: makeOrderBody(positionIdx: primaryIdx),
                credentials: creds,
                serverOffsetMs: offsetMs
            )
        } catch let statusErr as V3APIStatusError {
            if statusErr.code == 2021043 {
                let alternateIdx = (primaryIdx == 0) ? (plan.isLong ? 1 : 2) : 0
                do {
                    json = try await performSignedRequestRaw(
                        method: "POST",
                        path: "/api/v3/order/create",
                        bodyObject: makeOrderBody(positionIdx: alternateIdx),
                        credentials: creds,
                        serverOffsetMs: offsetMs
                    )
                } catch let retryErr as V3APIStatusError {
                    throw LBankError.apiError(retryErr.formatted)
                }
            } else {
                throw LBankError.apiError(statusErr.formatted)
            }
        }

        var orderId = "–"
        if let dataObj = json["data"] as? [String: Any] {
            orderId = (dataObj["orderId"] as? String)
                ?? (dataObj["order_id"] as? String)
                ?? (dataObj["id"] as? NSNumber)?.stringValue
                ?? "–"
        } else if let str = json["data"] as? String, !str.isEmpty {
            orderId = str
        }
        let msg = (json["message"] as? String) ?? "سفارش ثبت شد"
        return LBankOrderResult(orderId: orderId, rawMessage: msg)
    }

    private static func parseDouble(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber { return n.doubleValue }
        if let d = raw as? Double { return d }
        if let s = raw as? String { return Double(s) }
        return nil
    }

    private static let plainNumberStyle = FloatingPointFormatStyle<Double>.number
        .locale(Locale(identifier: "en_US_POSIX"))
        .grouping(.never)
        .precision(.fractionLength(0...8))

    private static func formatPlainNumber(_ value: Double) -> String {
        plainNumberStyle.format(value)
    }
}

// MARK: - Settings View (LBank API Configuration & Connection Test)

struct LBankSettingsView: View {
    @ObservedObject private var store = LBankExecutionStore.shared
    @AppStorage("lbank_default_risk_usd") private var defaultRiskUsd = 5.0
    @AppStorage("lbank_default_leverage") private var defaultLeverage = 5
    @State private var apiKey = ""
    @State private var secretKey = ""
    @State private var feedbackMessage: String?
    @State private var isError = false

    var body: some View {
        Form {
            Section("کلیدهای API صرافی LBank (Futures)") {
                HStack {
                    Text("وضعیت کلیدها")
                    Spacer()
                    if let preview = store.maskedKeyPreview {
                        Text("\(preview) · Keychain")
                            .font(.caption.bold().monospaced())
                            .foregroundStyle(.green)
                            .environment(\.layoutDirection, .leftToRight)
                    } else {
                        Text("تنظیم نشده")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                    }
                }

                SecureField("API Key", text: $apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)

                SecureField("Secret Key", text: $secretKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)

                Button {
                    do {
                        try LBankCredentials.save(apiKey: apiKey, secretKey: secretKey)
                        apiKey = ""
                        secretKey = ""
                        store.clearConnectionState()
                        store.refreshConfiguredStatus()
                        isError = false
                        feedbackMessage = "کلیدها در Keychain ذخیره شدند؛ در حال تست اتصال…"
                        Task {
                            let ok = await store.testConnection()
                            isError = !ok
                            feedbackMessage = ok
                                ? "کلیدها ذخیره شدند و اتصال به LBank Futures V3 برقرار است."
                                : (store.lastConnectionError ?? "کلید ذخیره شد اما تست اتصال ناموفق بود.")
                        }
                    } catch {
                        isError = true
                        feedbackMessage = error.localizedDescription
                    }
                } label: {
                    Label("ذخیره کلیدها", systemImage: "key.fill")
                }
                .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty || secretKey.trimmingCharacters(in: .whitespaces).isEmpty)

                if store.hasConfiguredKeys {
                    Button("حذف کلیدهای ذخیره‌شده", role: .destructive) {
                        LBankCredentials.clear()
                        store.clearConnectionState()
                        store.refreshConfiguredStatus()
                        isError = false
                        feedbackMessage = "کلیدهای LBank از گوشی حذف شدند."
                    }
                }

                if let feedbackMessage {
                    Text(feedbackMessage)
                        .font(.caption)
                        .foregroundStyle(isError ? .red : .green)
                }
            }

            Section("تست اتصال زنده") {
                LabeledContent("نسخه API") {
                    Text("V3 · openapi.lbank.com")
                        .font(.caption.bold().monospaced())
                        .foregroundStyle(.indigo)
                        .environment(\.layoutDirection, .leftToRight)
                }

                LabeledContent("IP ارسالی گوشی به LBank") {
                    if store.isCheckingEgressIP && store.detectedEgressIP == nil {
                        ProgressView()
                            .controlSize(.small)
                    } else if let ip = store.detectedEgressIP {
                        HStack(spacing: 6) {
                            Text(store.detectedEgressCountry.map { "\(ip) · \($0)" } ?? ip)
                                .font(.caption.bold().monospaced())
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .environment(\.layoutDirection, .leftToRight)
                            Button {
                                UIPasteboard.general.string = ip
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                isError = false
                                feedbackMessage = "آی‌پی \(ip) کپی شد."
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption2.bold())
                                    .padding(5)
                                    .background(Color.accentColor.opacity(0.14), in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        Text("نامشخص")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Button {
                    Task { await store.refreshEgressIP() }
                } label: {
                    HStack {
                        if store.isCheckingEgressIP {
                            ProgressView()
                                .padding(.trailing, 4)
                        }
                        Label("تشخیص IP فعلی گوشی (با VPN)", systemImage: "network")
                    }
                }
                .disabled(store.isCheckingEgressIP)

                Button {
                    Task {
                        let ok = await store.testConnection()
                        isError = !ok
                        if ok {
                            feedbackMessage = "اتصال به LBank Futures V3 برقرار است."
                        }
                    }
                } label: {
                    HStack {
                        if store.isTestingConnection {
                            ProgressView()
                                .padding(.trailing, 4)
                        }
                        Label("تست اتصال به LBank", systemImage: "bolt.horizontal.circle.fill")
                    }
                }
                .disabled(store.isTestingConnection || !store.hasConfiguredKeys)

                if let connected = store.isConnected {
                    LabeledContent("وضعیت") {
                        Label(connected ? "متصل (V3 فعال)" : "ناموفق", systemImage: connected ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.caption.bold())
                            .foregroundStyle(connected ? .green : .red)
                    }
                }
                if let latency = store.lastLatencyMs {
                    LabeledContent("تأخیر پاسخ") {
                        Text("\(latency) ms")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
                if let avail = store.availableUSDT {
                    LabeledContent("موجودی آزاد USDT") {
                        Text(String(format: "$%.2f", avail))
                            .font(.subheadline.bold().monospacedDigit())
                            .foregroundStyle(.primary)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
                if let err = store.lastConnectionError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                if let lastCheck = store.lastConnectionCheck {
                    LabeledContent("آخرین بررسی") {
                        Text(lastCheck, style: .time)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Text("اگر وضعیت «متصل (V3 فعال)» و موجودی USDT نمایش داده شد، کلید و حساب شما روی V3 فعال است. در صورت خطای 1710004 (مجوز/کلید V3)، 1710018 (عدم فعال‌سازی API سفارش V3 روی حساب) یا 1710016 (IP مجاز/VPN)، کد اندپوینت‌ها بالای همین متن نشان داده می‌شود.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("پیش‌فرض‌های محاسبه ریسک") {
                LabeledContent("ضرر پیش‌فرض (دلار)") {
                    TextField("5", value: $defaultRiskUsd, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                        .environment(\.layoutDirection, .leftToRight)
                }
                Stepper("لوریج پیش‌فرض: \(defaultLeverage)x", value: $defaultLeverage, in: 1...50)
            }

            Section("نکات امنیتی مهم") {
                Label("دسترسی Futures و Query Futures Orders را روی کلید API روشن کنید؛ Withdraw و Transfer را خاموش نگه دارید.", systemImage: "shield.lefthalf.filled")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Label("در LBank کلیدهای بدون IP ثابت بعد از ۳۰ روز منقضی می‌شوند.", systemImage: "clock.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("اتصال LBank (فیوچرز)")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.layoutDirection, .rightToLeft)
        .task {
            await store.refreshEgressIP()
        }
    }
}

// MARK: - Signal Detail LBank Execution Card

struct LBankTradeCard: View {
    let signal: OteSignal
    let entryPrice: Double
    let stopLoss: Double
    let rrRatio: Double
    let onOrderSubmitted: (() -> Void)?

    @ObservedObject private var store = LBankExecutionStore.shared
    @AppStorage("lbank_default_risk_usd") private var defaultRiskUsd = 5.0
    @AppStorage("lbank_default_leverage") private var defaultLeverage = 5

    @State private var riskText = ""
    @State private var leverage = 5
    @State private var instrumentSpec: LBankInstrumentSpec?
    @State private var isSubmitting = false
    @State private var showConfirmDialog = false
    @State private var orderMessage: String?
    @State private var orderIsError = false
    @State private var didInitialize = false
    @FocusState private var isRiskFocused: Bool

    private var isLong: Bool { signal.isBuy }

    private var supportedSymbol: String? {
        LBankRiskCalculator.normalizedFuturesSymbol(signal.symbol)
    }

    private var parsedRiskUsd: Double {
        let normalized = Self.normalizeNumericInput(riskText)
        return Double(normalized) ?? 0
    }

    private static func normalizeNumericInput(_ raw: String) -> String {
        let map: [Character: Character] = [
            "۰": "0", "۱": "1", "۲": "2", "۳": "3", "۴": "4",
            "۵": "5", "۶": "6", "۷": "7", "۸": "8", "۹": "9",
            "٠": "0", "١": "1", "٢": "2", "٣": "3", "٤": "4",
            "٥": "5", "٦": "6", "٧": "7", "٨": "8", "٩": "9",
            "٫": ".", ",": "."
        ]
        var result = ""
        result.reserveCapacity(raw.count)
        for ch in raw {
            if ch == "٬" || ch == " " || ch == "\u{00A0}" || ch == "\u{200F}" || ch == "\u{200E}" {
                continue
            }
            result.append(map[ch] ?? ch)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var calculatedPlan: Result<LBankRiskPlan, LBankError> {
        guard supportedSymbol != nil else {
            return .failure(.unsupportedSymbol(signal.ticker))
        }
        do {
            let plan = try LBankRiskCalculator.calculate(
                symbol: signal.symbol,
                isLong: isLong,
                entryPrice: entryPrice,
                stopLoss: stopLoss,
                rrRatio: rrRatio,
                riskUsd: parsedRiskUsd,
                leverage: leverage,
                spec: instrumentSpec
            )
            return .success(plan)
        } catch let err as LBankError {
            return .failure(err)
        } catch {
            return .failure(.invalidPriceLevels)
        }
    }

    private var existingExecution: LBankExecutionRecord? {
        store.submittedRecord(for: signal.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("اجرا در LBank (فیوچرز)", systemImage: "bolt.shield.fill")
                    .font(.subheadline.bold())
                Spacer()
                connectionCheckButton
            }

            if store.isConnected == false, let connErr = store.lastConnectionError, !connErr.isEmpty {
                Label(connErr, systemImage: "wifi.exclamationmark")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            if let existing = existingExecution {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("سفارش در LBank ثبت شد")
                            .font(.caption.bold())
                            .foregroundStyle(.green)
                        Text(String(format: "ریسک $%.2f · سود هدف $%.2f · حجم %.4g · %dx", existing.actualRiskUsd, existing.expectedProfitUsd, existing.quantity, existing.leverage))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if let oid = existing.orderId, !oid.isEmpty {
                            Text("Order ID: \(oid)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    Spacer()
                }
                .padding(8)
                .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            if supportedSymbol == nil {
                Text("این نماد برای معامله فیوچرز USDT در LBank در دسترس نیست.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                // Risk USD input + presets
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("حداکثر ضرر (دلار)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            Text("$")
                                .font(.subheadline.bold())
                                .foregroundStyle(.secondary)
                            TextField("5", text: $riskText)
                                .keyboardType(.decimalPad)
                                .font(.subheadline.bold().monospacedDigit())
                                .focused($isRiskFocused)
                                .environment(\.layoutDirection, .leftToRight)
                            if !riskText.isEmpty {
                                Button {
                                    riskText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("پاک کردن مبلغ ریسک")
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("لوریج")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Picker("لوریج", selection: $leverage) {
                            ForEach([1, 2, 3, 5, 10, 15, 20, 25], id: \.self) { lev in
                                Text("\(lev)x").tag(lev)
                            }
                        }
                        .pickerStyle(.menu)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }
                }

                HStack(spacing: 6) {
                    ForEach([5, 10, 20, 50], id: \.self) { preset in
                        Button("$\(preset)") {
                            riskText = String(preset)
                        }
                        .font(.caption2.bold().monospacedDigit())
                        .buttonStyle(.bordered)
                        .tint(Int(parsedRiskUsd) == preset ? .accentColor : .secondary)
                    }
                    Spacer()
                    Text("R:R 1:\(rrRatio.formatted(.number.precision(.fractionLength(0...2))))")
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(.secondary)
                        .environment(\.layoutDirection, .leftToRight)
                }

                switch calculatedPlan {
                case .success(let plan):
                    VStack(spacing: 6) {
                        HStack(spacing: 8) {
                            metricTile("حداکثر ضرر", value: String(format: "-$%.2f", plan.actualRiskUsd), color: ChartPalette.down)
                            metricTile("سود هدف", value: String(format: "+$%.2f", plan.expectedProfitUsd), color: ChartPalette.up)
                            metricTile("مارجین لازم", value: String(format: "$%.2f", plan.marginUsd), color: .primary)
                        }
                        HStack(spacing: 8) {
                            metricTile("حجم (Qty)", value: formatCompact(plan.quantity), color: .primary)
                            metricTile("ارزش پوزیشن", value: String(format: "$%.1f", plan.notionalUsd), color: .secondary)
                            metricTile("حد سود (TP)", value: PriceFormatterHelper.format(plan.takeProfit, reference: signal.priceFormatted), color: ChartPalette.up)
                        }
                        HStack(spacing: 8) {
                            metricTile(
                                "لیکوئیدیشن (تخمینی)",
                                value: PriceFormatterHelper.format(plan.estimatedLiquidationPrice, reference: signal.priceFormatted),
                                color: plan.isLiquidationCloserThanSL ? .red : .orange
                            )
                            metricTile(
                                "فاصله تا SL",
                                value: String(format: "%.2f%%", plan.riskDistancePct),
                                color: .secondary
                            )
                        }
                        if plan.isLiquidationCloserThanSL {
                            Label("هشدار: با لوریج \(plan.leverage)x قیمت تخمینی لیکوئیدیشن نزدیک‌تر از حد ضرر است! لوریج را کم کنید.", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption2.bold())
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    Button {
                        isRiskFocused = false
                        showConfirmDialog = true
                    } label: {
                        HStack {
                            if isSubmitting { ProgressView().tint(.white) }
                            Label(
                                existingExecution == nil ? "ثبت سفارش فیوچرز LBank" : "ثبت مجدد سفارش در LBank",
                                systemImage: isLong ? "arrow.up.right.circle.fill" : "arrow.down.right.circle.fill"
                            )
                            .font(.subheadline.bold())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isLong ? ChartPalette.up : ChartPalette.down)
                    .disabled(isSubmitting || !store.hasConfiguredKeys || plan.isLiquidationCloserThanSL)
                    .confirmationDialog("تأیید نهایی سفارش LBank", isPresented: $showConfirmDialog, titleVisibility: .visible) {
                        Button("بله، سفارش \(isLong ? "لانگ" : "شورت") ثبت شود", role: .none) {
                            Task { await executeOrder(plan) }
                        }
                        Button("انصراف", role: .cancel) {}
                    } message: {
                        Text("\(plan.symbol) · \(isLong ? "LONG" : "SHORT") \(plan.leverage)x\nحجم: \(formatCompact(plan.quantity)) | مارجین: $\(String(format: "%.2f", plan.marginUsd))\nضرر SL: -$\(String(format: "%.2f", plan.actualRiskUsd)) | سود TP: +$\(String(format: "%.2f", plan.expectedProfitUsd))")
                    }

                    if !store.hasConfiguredKeys {
                        Text("برای ثبت سفارش واقعی، ابتدا API Key و Secret Key صرافی LBank را در «تنظیمات» وارد و تست کنید.")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }

                case .failure(let err):
                    Text(err.localizedDescription)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if let orderMessage {
                    Text(orderMessage)
                        .font(.caption)
                        .foregroundStyle(orderIsError ? .red : .green)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
        )
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if isRiskFocused {
                    Spacer()
                    Button("تأیید") {
                        isRiskFocused = false
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .task(id: signal.symbol) {
            store.refreshConfiguredStatus()
            if !didInitialize {
                didInitialize = true
                riskText = defaultRiskUsd.truncatingRemainder(dividingBy: 1) == 0
                    ? String(Int(defaultRiskUsd))
                    : String(format: "%.2f", defaultRiskUsd)
                leverage = defaultLeverage
            }
            if supportedSymbol != nil {
                instrumentSpec = await LBankFuturesAPI.fetchInstrumentSpec(symbol: signal.symbol)
            }
        }
    }

    private var connectionCheckButton: some View {
        Button {
            Task {
                _ = await store.testConnection()
            }
        } label: {
            HStack(spacing: 4) {
                if store.isTestingConnection {
                    ProgressView()
                        .scaleEffect(0.7)
                } else {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                }
                Text(statusLabel)
                    .font(.caption2.bold())
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(statusColor.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(store.isTestingConnection)
    }

    private var statusColor: Color {
        if !store.hasConfiguredKeys { return .orange }
        guard let ok = store.isConnected else { return .secondary }
        return ok ? .green : .red
    }

    private var statusLabel: String {
        if !store.hasConfiguredKeys { return "بدون کلید" }
        guard let ok = store.isConnected else { return "تست اتصال" }
        if ok, let avail = store.availableUSDT {
            return String(format: "متصل · $%.0f", avail)
        }
        return ok ? "متصل" : "قطع"
    }

    private func metricTile(_ title: String, value: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private func formatCompact(_ value: Double) -> String {
        if value >= 100 { return String(format: "%.1f", value) }
        if value >= 1 { return String(format: "%.3f", value) }
        return String(format: "%.5f", value)
    }

    private func executeOrder(_ plan: LBankRiskPlan) async {
        guard !isSubmitting else { return }
        isSubmitting = true
        orderMessage = nil
        defer { isSubmitting = false }

        do {
            let result = try await LBankFuturesAPI.placeFuturesOrder(plan: plan)
            let record = LBankExecutionRecord(
                signalId: signal.id,
                symbol: plan.symbol,
                side: plan.isLong ? "long" : "short",
                orderId: result.orderId,
                riskUsd: plan.requestedRiskUsd,
                actualRiskUsd: plan.actualRiskUsd,
                expectedProfitUsd: plan.expectedProfitUsd,
                rrRatio: plan.rrRatio,
                leverage: plan.leverage,
                quantity: plan.quantity,
                notionalUsd: plan.notionalUsd,
                marginUsd: plan.marginUsd,
                entryPrice: plan.entryPrice,
                stopLoss: plan.stopLoss,
                takeProfit: plan.takeProfit,
                executedAt: Date(),
                status: "submitted",
                message: result.rawMessage
            )
            store.recordExecution(record)
            orderIsError = false
            orderMessage = "سفارش ثبت شد (Order ID: \(result.orderId))"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onOrderSubmitted?()
        } catch {
            let failed = LBankExecutionRecord(
                signalId: signal.id,
                symbol: plan.symbol,
                side: plan.isLong ? "long" : "short",
                orderId: nil,
                riskUsd: plan.requestedRiskUsd,
                actualRiskUsd: plan.actualRiskUsd,
                expectedProfitUsd: plan.expectedProfitUsd,
                rrRatio: plan.rrRatio,
                leverage: plan.leverage,
                quantity: plan.quantity,
                notionalUsd: plan.notionalUsd,
                marginUsd: plan.marginUsd,
                entryPrice: plan.entryPrice,
                stopLoss: plan.stopLoss,
                takeProfit: plan.takeProfit,
                executedAt: Date(),
                status: "failed",
                message: error.localizedDescription
            )
            store.recordExecution(failed)
            orderIsError = true
            orderMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }
}
