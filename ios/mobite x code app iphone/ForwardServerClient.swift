import Foundation
import Security

enum ForwardServerAddress {
    static let cloud = "https://mjrubxmysidzcmbvawys.supabase.co/functions/v1/forward-journal"
}

enum ForwardCredentials {
    private static let service = "Structura.ForwardJournal"

    private static func query(for baseURL: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: baseURL,
         kSecUseDataProtectionKeychain as String: true]
    }

    static func read(for baseURL: String) throws -> String? {
        var request = query(for: baseURL)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else { throw ConnectionError.keychain }
        return value
    }

    static func validate(_ token: String) throws {
        let normalized = token.lowercased()
        guard normalized.utf8.count == 64,
              normalized.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw ConnectionError.invalidToken
        }
    }

    static func save(_ token: String, for baseURL: String) throws {
        let normalized = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        try validate(normalized)
        let data = Data(normalized.utf8)
        let request = query(for: baseURL)
        let updates = [kSecValueData as String: data]
        let status = SecItemUpdate(request as CFDictionary, updates as CFDictionary)
        if status == errSecItemNotFound {
            var entry = request
            entry[kSecValueData as String] = data
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else { throw ConnectionError.keychain }
        } else if status != errSecSuccess {
            throw ConnectionError.keychain
        }
    }

    enum ConnectionError: LocalizedError {
        case keychain, invalidToken, missingToken
        var errorDescription: String? {
            switch self {
            case .keychain: return "خواندن یا ذخیره کلید دسترسی ناموفق بود."
            case .invalidToken: return String(localized: "کلید دسترسی باید ۶۴ نویسهٔ هگزادسیمال باشد.")
            case .missingToken: return String(localized: "کلید ژورنال آنلاین را یک‌بار در تنظیمات وارد کنید.")
            }
        }
    }
}

nonisolated struct ForwardSnapshot: Codable, Equatable {
    let signalId: String
    let symbol: String
    let ticker: String
    let timeframe: String
    let tfLabel: String
    let label: String
    let direction: String
    let entryPrice: Double
    let originPivotPrice: Double
    let stopLoss: Double
    let takeProfit: Double
    let rrRatio: Double
    let priceReference: String?
    let confirmedAt: Int64
    let note: String?

    init(trade: ConfirmedTrade, note: String?) {
        self.note = note
        signalId = trade.signalId
        symbol = trade.symbol
        ticker = trade.ticker
        timeframe = trade.timeframe
        tfLabel = trade.tfLabel
        label = trade.label
        direction = trade.direction
        entryPrice = trade.entryPrice
        originPivotPrice = trade.originPivotPrice
        stopLoss = trade.stopLoss
        takeProfit = trade.takeProfit
        rrRatio = trade.rrRatio
        priceReference = trade.priceReference
        confirmedAt = Int64((trade.confirmedAt.timeIntervalSince1970 * 1000).rounded())
    }

    func localTrade() -> ConfirmedTrade {
        ConfirmedTrade(signalId: signalId, symbol: symbol, ticker: ticker, timeframe: timeframe,
                       tfLabel: tfLabel, label: label, direction: direction, entryPrice: entryPrice,
                       originPivotPrice: originPivotPrice, stopLoss: stopLoss, takeProfit: takeProfit,
                       rrRatio: rrRatio, priceReference: priceReference,
                       confirmedAt: Date(timeIntervalSince1970: Double(confirmedAt) / 1000), note: note)
    }
}

nonisolated struct ForwardServerTrade: Decodable {
    let signalId: String
    let snapshot: ForwardSnapshot
    let status: String
    let reason: String?
    let outcomeCandle: Int64?
    let updatedAt: Int64
}

nonisolated struct TelegramSignalAlert: Codable, Identifiable, Hashable {
    let stableZoneId: String
    let initialScanMs: Double
    let promotedScanMs: Double?
    let snapshot: OteSignal

    var id: String { stableZoneId }
    var alertedAtMs: Double { promotedScanMs ?? initialScanMs }
    var isMultiWitness: Bool { promotedScanMs != nil }
    var isPromoted: Bool {
        guard let promotedScanMs else { return false }
        return promotedScanMs > initialScanMs
    }

    var relativeAlertText: String {
        let diffSec = max(0, Int(Date().timeIntervalSince1970 - alertedAtMs / 1000.0))
        if diffSec < 60 { return "الان" }
        let mins = diffSec / 60
        if mins < 60 { return "\(mins)د پیش" }
        let hrs = mins / 60
        if hrs < 24 { return "\(hrs)س پیش" }
        let days = hrs / 24
        return "\(days)ر پیش"
    }

    var alertDateText: String {
        Self.formatPersianDate(ms: alertedAtMs)
    }

    var initialDateText: String {
        Self.formatPersianDate(ms: initialScanMs)
    }

    private static let persianDateStyle = Date.FormatStyle(
        date: .numeric,
        time: .shortened,
        locale: Locale(identifier: "fa_IR"),
        calendar: Calendar(identifier: .persian)
    )

    private static func formatPersianDate(ms: Double) -> String {
        Date(timeIntervalSince1970: ms / 1000.0).formatted(persianDateStyle)
    }
}

nonisolated struct ForwardDelivery: Decodable {
    let configured: Bool
    let pending: Int
}

struct ForwardReport {
    let trades: [ForwardServerTrade]
    let delivery: ForwardDelivery?
}

private nonisolated struct ForwardResponse: Decodable {
    let ok: Bool
    let delivery: ForwardDelivery?
    let trades: [ForwardServerTrade]?
    let trade: ForwardServerTrade?
    let error: String?
}

private nonisolated struct LossyTelegramAlert: Decodable {
    let value: TelegramSignalAlert?
    init(from decoder: Decoder) {
        self.value = try? TelegramSignalAlert(from: decoder)
    }
}

private nonisolated struct ForwardAlertsResponse: Decodable {
    let ok: Bool
    let alerts: [LossyTelegramAlert]?
    let error: String?
}

private nonisolated struct ForwardCreatePayload: Encodable {
    let signalId: String
    let symbol: String
    let ticker: String
    let timeframe: String
    let tfLabel: String
    let label: String
    let direction: String
    let entryPrice: Double
    let originPivotPrice: Double
    let stopLoss: Double
    let takeProfit: Double
    let rrRatio: Double
    let priceReference: String?
    let confirmedAt: Int64
    let note: String?
    let frozenAnalysis: SignalAnalysisResponse?

    init(snapshot: ForwardSnapshot, frozenAnalysis: SignalAnalysisResponse?) {
        signalId = snapshot.signalId
        symbol = snapshot.symbol
        ticker = snapshot.ticker
        timeframe = snapshot.timeframe
        tfLabel = snapshot.tfLabel
        label = snapshot.label
        direction = snapshot.direction
        entryPrice = snapshot.entryPrice
        originPivotPrice = snapshot.originPivotPrice
        stopLoss = snapshot.stopLoss
        takeProfit = snapshot.takeProfit
        rrRatio = snapshot.rrRatio
        priceReference = snapshot.priceReference
        confirmedAt = snapshot.confirmedAt
        note = snapshot.note
        self.frozenAnalysis = frozenAnalysis
    }
}

private nonisolated struct ForwardAnalysisResponse: Decodable {
    let ok: Bool
    let analysis: SignalAnalysisResponse?
}

enum ForwardServerClient {
    nonisolated private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: config)
    }()

    nonisolated static func resetConnections() {
        session.reset {}
    }

    static func validateBaseURL(_ baseURL: String) throws {
        guard let components = URLComponents(string: baseURL),
              let scheme = components.scheme?.lowercased(), let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host))
        else { throw ServerError.invalidURL }
    }

    private static func request(baseURL: String, token: String, method: String, resource: String = "trades") throws -> URLRequest {
        try validateBaseURL(baseURL)
        guard let url = URL(string: baseURL + "/api/forward/" + resource) else { throw ServerError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if method != "GET" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    static func list(baseURL: String, token: String) async throws -> ForwardReport {
        let response = try await send(request(baseURL: baseURL, token: token, method: "GET"), badRequestError: .invalidResponse)
        guard let trades = response.trades else { throw ServerError.invalidResponse }
        return ForwardReport(trades: trades, delivery: response.delivery)
    }

    static func listAlerts(baseURL: String, token: String) async throws -> [TelegramSignalAlert] {
        let req = try request(baseURL: baseURL, token: token, method: "GET", resource: "alerts")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw ServerError.invalidResponse }
        if http.statusCode == 404 || http.statusCode == 405 { throw ServerError.alertsUnavailable }
        if http.statusCode == 401 { throw ServerError.unauthorized }
        if http.statusCode == 403 { throw ServerError.forbidden }
        guard (200...299).contains(http.statusCode) else { throw ServerError.unavailable }
        let decoded = await Task.detached(priority: .userInitiated) {
            try? JSONDecoder().decode(ForwardAlertsResponse.self, from: data)
        }.value
        guard let decoded, decoded.ok, let items = decoded.alerts else { throw ServerError.unavailable }
        let parsed = items.compactMap(\.value)
        // Guard against wiping cached alerts when every item fails decoding due to a schema mismatch.
        if !items.isEmpty && parsed.isEmpty {
            throw ServerError.invalidResponse
        }
        return parsed
    }

    static func create(baseURL: String, token: String, trade: ConfirmedTrade, note: String?, frozenAnalysis: SignalAnalysisResponse? = nil) async throws -> ForwardServerTrade {
        var request = try request(baseURL: baseURL, token: token, method: "POST")
        let snapshot = ForwardSnapshot(trade: trade, note: note)
        let payload = ForwardCreatePayload(snapshot: snapshot, frozenAnalysis: frozenAnalysis)
        request.httpBody = try await Task.detached(priority: .userInitiated) {
            try JSONEncoder().encode(payload)
        }.value
        let response = try await send(request, badRequestError: .invalidTrade)
        guard let trade = response.trade else { throw ServerError.invalidResponse }
        return trade
    }

    static func fetchFrozenAnalysis(signalID: String, token: String) async throws -> SignalAnalysisResponse? {
        try validateBaseURL(ForwardServerAddress.cloud)
        guard var components = URLComponents(string: ForwardServerAddress.cloud + "/api/forward/analysis") else {
            throw ServerError.invalidURL
        }
        components.queryItems = [URLQueryItem(name: "signalId", value: signalID)]
        guard let url = components.url else { throw ServerError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 12
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw ServerError.invalidResponse }
        if http.statusCode == 404 || http.statusCode == 405 { return nil }
        if http.statusCode == 401 { throw ServerError.unauthorized }
        if http.statusCode == 403 { throw ServerError.forbidden }
        guard (200...299).contains(http.statusCode) else { return nil }
        let decoded = await Task.detached(priority: .userInitiated) {
            try? JSONDecoder().decode(ForwardAnalysisResponse.self, from: data)
        }.value
        guard let decoded, decoded.ok else { return nil }
        return decoded.analysis
    }

    static func delete(signalID: String, token: String) async throws {
        var request = try request(baseURL: ForwardServerAddress.cloud, token: token, method: "DELETE")
        request.httpBody = try JSONEncoder().encode(["signalId": signalID])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ServerError.invalidResponse }
        if http.statusCode == 404 || http.statusCode == 405 { throw ServerError.deleteUnavailable }
        if http.statusCode == 401 { throw ServerError.unauthorized }
        if http.statusCode == 403 { throw ServerError.forbidden }
        if http.statusCode == 400 { throw ServerError.invalidResponse }
        guard (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(ForwardResponse.self, from: data),
              decoded.ok else { throw ServerError.unavailable }
    }

    static func registerPushDevice(deviceToken: String, environment: String, token: String) async throws {
        var request = try request(baseURL: ForwardServerAddress.cloud, token: token, method: "POST", resource: "push-device")
        request.httpBody = try JSONEncoder().encode(["token": deviceToken, "environment": environment])
        _ = try await send(request, badRequestError: .invalidResponse)
    }

    private static func send(_ request: URLRequest, badRequestError: ServerError) async throws -> ForwardResponse {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ServerError.invalidResponse }
        if http.statusCode == 401 { throw ServerError.unauthorized }
        if http.statusCode == 403 { throw ServerError.forbidden }
        if http.statusCode == 400 { throw badRequestError }
        guard (200...299).contains(http.statusCode) else { throw ServerError.unavailable }
        let decoded = await Task.detached(priority: .userInitiated) {
            try? JSONDecoder().decode(ForwardResponse.self, from: data)
        }.value
        guard let decoded, decoded.ok else { throw ServerError.unavailable }
        return decoded
    }

    enum ServerError: LocalizedError {
        case invalidURL, unauthorized, unavailable, invalidResponse, deleteUnavailable, alertsUnavailable, invalidTrade, forbidden
        var errorDescription: String? {
            switch self {
            case .invalidURL: return "اتصال به سرور فوروارد به آدرس HTTPS معتبر نیاز دارد."
            case .unauthorized: return "کلید دسترسی سرور فوروارد پذیرفته نشد."
            case .forbidden: return "سرور اجازه انجام این عملیات را نداد."
            case .invalidTrade: return "سرور اطلاعات معامله را نامعتبر تشخیص داد؛ قیمت ورود، حد ضرر و تارگت را بررسی کنید."
            case .unavailable: return "سرویس ژورنال پاسخ معتبر نداد؛ اتصال یا وضعیت سرور را بررسی کنید."
            case .invalidResponse: return "پاسخ سرویس فوروارد معتبر نیست."
            case .deleteUnavailable: return "حذف هنوز در سرور فوروارد فعال نشده است؛ معامله حذف نشد."
            case .alertsUnavailable: return "بخش تاریخچه اعلان‌ها هنوز روی سرور فوروارد (Supabase) دیپلوی نشده است."
            }
        }
    }
}
