import Foundation
import Security

enum ForwardServerAddress {
    static func resolve(_ configured: String, fallback: String) -> String {
        let cleaned = configured.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return cleaned.isEmpty ? fallback : cleaned
    }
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

    static func save(_ token: String, for baseURL: String) throws {
        guard token.utf8.count >= 32, token.utf8.count <= 256,
              token.utf8.allSatisfy({ (33...126).contains($0) }),
              let data = token.data(using: .utf8) else { throw ConnectionError.invalidToken }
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
        case keychain, invalidToken
        var errorDescription: String? {
            switch self {
            case .keychain: return "خواندن یا ذخیره کلید دسترسی ناموفق بود."
            case .invalidToken: return "کلید دسترسی باید حداقل ۳۲ نویسه بدون فاصله باشد."
            }
        }
    }
}

struct ForwardSnapshot: Codable, Equatable {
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

    init(trade: ConfirmedTrade) {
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
                       confirmedAt: Date(timeIntervalSince1970: Double(confirmedAt) / 1000))
    }
}

struct ForwardServerTrade: Decodable {
    let signalId: String
    let snapshot: ForwardSnapshot
    let status: String
    let reason: String?
    let outcomeCandle: Int64?
    let updatedAt: Int64
}

struct ForwardDelivery: Decodable {
    let configured: Bool
    let pending: Int
}

struct ForwardReport {
    let trades: [ForwardServerTrade]
    let delivery: ForwardDelivery?
}

private struct ForwardResponse: Decodable {
    let ok: Bool
    let delivery: ForwardDelivery?
    let trades: [ForwardServerTrade]?
    let trade: ForwardServerTrade?
    let error: String?
}

enum ForwardServerClient {
    static func validateBaseURL(_ baseURL: String) throws {
        guard let components = URLComponents(string: baseURL),
              let scheme = components.scheme?.lowercased(), let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host))
        else { throw ServerError.invalidURL }
    }

    private static func request(baseURL: String, token: String, method: String) throws -> URLRequest {
        try validateBaseURL(baseURL)
        guard let url = URL(string: baseURL + "/api/forward/trades") else { throw ServerError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    static func list(baseURL: String, token: String) async throws -> ForwardReport {
        let response = try await send(request(baseURL: baseURL, token: token, method: "GET"))
        guard let trades = response.trades else { throw ServerError.invalidResponse }
        return ForwardReport(trades: trades, delivery: response.delivery)
    }

    static func create(baseURL: String, token: String, trade: ConfirmedTrade) async throws -> ForwardServerTrade {
        var request = try request(baseURL: baseURL, token: token, method: "POST")
        request.httpBody = try JSONEncoder().encode(ForwardSnapshot(trade: trade))
        let response = try await send(request)
        guard let trade = response.trade else { throw ServerError.invalidResponse }
        return trade
    }

    private static func send(_ request: URLRequest) async throws -> ForwardResponse {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ServerError.invalidResponse }
        if http.statusCode == 401 { throw ServerError.unauthorized }
        guard (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(ForwardResponse.self, from: data),
              decoded.ok else { throw ServerError.unavailable }
        return decoded
    }

    enum ServerError: LocalizedError {
        case invalidURL, unauthorized, unavailable, invalidResponse, snapshotConflict
        var errorDescription: String? {
            switch self {
            case .invalidURL: return "اتصال به سرور فوروارد به آدرس HTTPS معتبر نیاز دارد."
            case .unauthorized: return "کلید دسترسی سرور فوروارد پذیرفته نشد."
            case .unavailable: return "سرویس فوروارد سرور در دسترس نیست یا معامله را نپذیرفت."
            case .invalidResponse: return "پاسخ سرویس فوروارد معتبر نیست."
            case .snapshotConflict: return "اطلاعات ذخیره‌شده برای یک سیگنال با نسخه سرور متفاوت است؛ همگام‌سازی متوقف شد."
            }
        }
    }
}
