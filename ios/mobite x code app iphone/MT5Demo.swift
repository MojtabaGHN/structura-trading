import UserNotifications
import Foundation
import CryptoKit
import Security
import Observation

struct MT5Quote: Codable {
    let symbol: String
    let bid, ask, lot, step, contract: Double
    let tick: Double?
    let digits: Int?
    let stops: Double?

    var spread: Double { 200 * (ask - bid) / (ask + bid) }

    var priceDigits: Int {
        if let digits, (0...8).contains(digits) { return digits }
        if let tick, tick > 0, tick < 1 {
            let inferred = Int(ceil(-log10(tick)))
            return min(max(inferred, 0), 8)
        }
        let ref = max(abs(bid), abs(ask))
        if ref >= 1000 { return 2 }
        if ref >= 10 { return 3 }
        if ref >= 1 { return 4 }
        return 5
    }

    var effectiveTick: Double {
        if let tick, tick > 0 { return tick }
        return pow(10.0, -Double(priceDigits))
    }

    func roundPrice(_ value: Double) -> Double {
        let step = effectiveTick
        let snapped = (value / step).rounded() * step
        let scale = pow(10.0, Double(priceDigits))
        return (snapped * scale).rounded() / scale
    }
}

struct MT5Position: Codable, Identifiable {
    let positionID: String?
    let ticket, symbol: String
    let buy: Bool
    let lots, price, pnl, sl, tp: Double
    var id: String { ticket }
}

struct MT5Snapshot: Codable {
    let login: Int
    let server, currency: String
    let enabled: Bool
    let balance, equity: Double
    let quotes: [MT5Quote]
    let positions: [MT5Position]
}

struct MT5Record: Codable, Identifiable, Equatable {
    let id, signal, symbol, status: String
    let broker: String?
    let buy: Bool
    let created, risk, sl, tp: Double
    let lots, price, pnl: Double?
    let positionID, exitReason, exitTicket, telegramState: String?
    let openedAt, closedAt, exitPrice, closedLots, contract, gross, commission, swap, fee: Double?
    var outcome: String {
        switch exitReason {
        case "target": "حد سود"
        case "stop": "حد ضرر"
        case "manual": "خروج دستی"
        case "stopout": "خروج اجباری بروکر"
        default: title
        }
    }
    let code: Int?
    let ticket: String?

    var title: String {
        switch status {
        case "queued": "در صف ارسال"
        case "sent": "منتظر پاسخ بروکر"
        case "filled": "ورود انجام شد"
        case "closed": "بسته شد"
        case "expired": "مهلت ارسال گذشت"
        case "rejected":
            switch code {
            case 2: "قیمت قدیمی یا اسپرد بیش از حد مجاز"
            case 3: "قیمت یا فاصلهٔ حدها مجاز نیست"
            case 4: "حجم متناسب با ریسک مجاز نیست"
            default: "رد شد، کد \(code ?? 0)"
            }
        default: "نتیجه نامشخص است، متاتریدر را بررسی کنید"
        }
    }
}

struct MT5Plan: Codable, Identifiable {
    let signal, symbol: String
    let buy: Bool
    let risk, sl, tp, priceCap: Double
    let lots: Double
    var id: String { signal }

    init(signal: String, quote: MT5Quote, buy: Bool, entry: Double, loss: Double, rr: Double, risk: Double) throws {
        self.signal = signal
        symbol = quote.symbol
        self.buy = buy
        self.risk = risk
        guard risk > 0, risk <= 50, rr > 0, entry > 0, loss > 0,
              buy ? loss < entry : loss > entry else {
            throw MT5Error("ریسک باید بیشتر از صفر و حداکثر ۵۰ دلار باشد. جهت حد ضرر را هم بررسی کنید.")
        }
        guard quote.spread >= 0, quote.spread <= 0.15 else {
            throw MT5Error("اسپرد بیشتر از ۰٫۱۵٪ است.")
        }
        sl = quote.roundPrice(loss)
        let rawTP = entry + (buy ? 1 : -1) * abs(entry - loss) * rr
        tp = quote.roundPrice(rawTP)
        priceCap = buy ? quote.ask * 1.0005 : quote.bid * 0.9995
        let minGap = quote.stops ?? 0
        guard tp.isFinite, tp > 0, sl > 0, quote.contract > 0, quote.step > 0,
              buy ? (sl < quote.bid - minGap && tp > max(quote.bid + minGap, priceCap))
                  : (sl > quote.ask + minGap && tp < min(quote.ask - minGap, priceCap)) else {
            throw MT5Error("قیمت بروکر با حدهای این سیگنال سازگار نیست.")
        }
        lots = floor(risk / (abs(priceCap - sl) * quote.contract) / quote.step) * quote.step
        guard lots >= quote.lot else {
            throw MT5Error("ریسک انتخابی برای حداقل حجم بروکر کافی نیست.")
        }
    }
}

struct MT5Error: LocalizedError {
    let text: String
    init(_ message: String) { text = message }
    var errorDescription: String? { text }
}

@MainActor @Observable
final class MT5Store {
    static let shared = MT5Store()
    private(set) var snapshot: MT5Snapshot?
    private(set) var records: [MT5Record] = []
    private(set) var message = ""
    private(set) var sending = false
    private(set) var paired = false
    private(set) var telegramConfigured = false
    private var reading = false
    private var revision = 0
    private var refreshed = Date.distantPast

    private let primaryQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "Structura.MT5Demo",
        kSecAttrAccount as String: "Structura-MT5Demo"
    ]
    private let legacyQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "Structura.MT5Demo",
        kSecAttrAccount as String: "WMMarkets-Demo"
    ]

    private static let accountLines: [String] = {
        guard let url = Bundle.main.url(forResource: "StructuraDemoAccount", withExtension: "txt"),
              let value = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return value
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }()

    static let demoLogin: Int = {
        guard let first = accountLines.first else { return 0 }
        return Int(first) ?? 0
    }()

    static let expectedServer: String = {
        accountLines.count > 1 ? accountLines[1].lowercased() : ""
    }()

    static func isAllowedDemoServer(_ server: String) -> Bool {
        let lower = server.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !expectedServer.isEmpty { return lower == expectedServer }
        if lower == "wmmarkets-demo" { return true }
        return lower.contains("vittaverse") && lower.contains("demo")
    }

    var brokerDisplayName: String {
        guard let s = snapshot?.server.lowercased() else {
            return Self.expectedServer.isEmpty ? "Vittaverse / WM Demo" : Self.expectedServer
        }
        if s.contains("vittaverse") { return "Vittaverse Demo" }
        if s.contains("wmmarkets") { return "WM Markets Demo" }
        return snapshot?.server ?? "MT5 Demo"
    }

    private var cacheKey: String { "mt5.demo.records.\(Self.demoLogin)" }
    private let session = URLSession(configuration: .ephemeral)

    private init() {
        paired = pairing() != nil
        if let data = UserDefaults.standard.data(forKey: cacheKey) {
            records = (try? JSONDecoder().decode([MT5Record].self, from: data)) ?? []
        }
    }

    private func readKeychain(_ baseQuery: [String: Any]) -> String? {
        var request = baseQuery
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &value) == errSecSuccess,
              let bytes = value as? Data else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    private func pairing() -> String? {
        readKeychain(primaryQuery) ?? readKeychain(legacyQuery)
    }

    private func parse(_ text: String) throws -> (URL, SymmetricKey) {
        guard Self.demoLogin > 0 else { throw MT5Error("ابتدا شمارهٔ حساب دمو را روی مک تنظیم و اپ را دوباره نصب کنید.") }
        let parts = text.split(separator: "|")
        guard parts.count == 2, parts[0].hasSuffix(".local"),
              parts[0].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-.".contains($0)) }),
              let url = URL(string: "http://\(parts[0]):18766/demo"),
              let bytes = Data(base64Encoded: String(parts[1])), bytes.count == 32 else {
            throw MT5Error("کد اتصال مک معتبر نیست.")
        }
        return (url, SymmetricKey(data: bytes))
    }

    func pair(_ input: String) throws {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try parse(text)
        let values: [String: Any] = [
            kSecValueData as String: Data(text.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(primaryQuery as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(primaryQuery.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw MT5Error("کد اتصال ذخیره نشد.") }
        revision += 1
        paired = true
        snapshot = nil
    }

    private struct Response: Decodable {
        let requestID: String
        let error: String?
        let snapshot: MT5Snapshot?
        let records: [MT5Record]?
        let telegramConfigured: Bool?
    }

    // Bind each encrypted reply to a fresh request, including status reads.
    func configureTelegram(token: String, chat: String) async throws {
        guard !sending else { throw MT5Error("منتظر پایان ارسال سفارش بمانید.") }
        revision += 1
        try await exchange(nil, telegram: (token, chat))
        guard telegramConfigured else { throw MT5Error("نسخهٔ سرویس مک را بررسی کنید.") }
    }

    func report(_ id: String, text: String) async throws {
        try await exchange(nil, report: (id,text))
    }

    private func exchange(_ plan: MT5Plan?, telegram: (String, String)? = nil, report: (String, String)? = nil) async throws {
        let (url, key) = try parse(pairing() ?? "")
        let current = revision
        let requestID = UUID().uuidString
        var body: [String: Any] = [
            "kind": plan == nil ? "status" : "order",
            "time": Date().timeIntervalSince1970 * 1000,
            "requestID": requestID
        ]
        if let report {
            body["kind"] = "venueReport"
            body["reportID"] = report.0
            body["report"] = report.1
        }
        if let telegram {
            body["kind"] = "telegram"
            body["token"] = telegram.0
            body["chat"] = telegram.1
        }
        if let plan {
            body["signal"] = plan.signal
            body["symbol"] = plan.symbol
            body["risk"] = plan.risk
            body["buy"] = plan.buy
            body["sl"] = plan.sl
            body["tp"] = plan.tp
            body["priceCap"] = plan.priceCap
        }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = try AES.GCM.seal(JSONSerialization.data(withJSONObject: body), using: key).combined
        let (data, _) = try await session.data(for: request)
        let clear = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
        let reply = try JSONDecoder().decode(Response.self, from: clear)
        guard current == revision, reply.requestID == requestID else { throw URLError(.cancelled) }
        if report != nil {
            guard reply.error == nil, reply.telegramConfigured == true else { throw URLError(.badServerResponse) }
            return
        }
        if let error = reply.error {
            switch error {
            case "telegram": throw MT5Error("قالب توکن یا شناسهٔ عددی چت درست نیست.")
            case "price": throw MT5Error("قیمت یا اسپرد تغییر کرد. دوباره بررسی کنید.")
            case "duplicate": throw MT5Error("این سیگنال قبلاً ارسال شده است.")
            case "busy": throw MT5Error("سفارش یا موقعیت دیگری باز است. متاتریدر را بررسی کنید.")
            default: throw MT5Error("سفارش پذیرفته نشد. اتصال و مجوز ربات را بررسی کنید.")
            }
        }
        if let demo = reply.snapshot {
            guard Self.demoLogin > 0, demo.login == Self.demoLogin,
                  Self.isAllowedDemoServer(demo.server), demo.currency == "USD" else {
                throw MT5Error("حساب دمو مطابقت ندارد.")
            }
        }
        telegramConfigured = reply.telegramConfigured == true
        snapshot = reply.snapshot
        refreshed = Date()
        if let list = reply.records, list != records {
            let encoded = try JSONEncoder().encode(list)
            let previous = Dictionary(grouping: records, by: \.id)
            let cutoff = Date().timeIntervalSince1970 * 1000 - 86400000
            records = list
            UserDefaults.standard.set(encoded, forKey: cacheKey)
            for item in list where item.status == "closed" || item.status == "filled" {
                let closed = item.status == "closed"
                let old = previous[item.id]?.first
                guard old?.status != item.status,
                      old != nil || (closed ? item.closedAt : item.openedAt) ?? 0 > cutoff else { continue }
                let venue = item.broker ?? snapshot?.server ?? brokerDisplayName
                let title = "دمو • \(venue) • \(item.symbol) • \(closed ? item.outcome : "باز شد")"
                let price = item.price.map { String($0) } ?? "—"
                let lots = item.lots.map { String($0) } ?? "—"
                var text = "\(title)\n\(item.buy ? "خرید" : "فروش") • \(lots) لات • ورود \(price) • TP \(item.tp) • SL \(item.sl)"
                if closed {
                    let pnl = item.pnl.map { $0.formatted(.number.precision(.fractionLength(2))) } ?? "—"
                    text += "\nخروج \(item.exitPrice.map { String($0) } ?? "—") • خالص \(pnl) USD"
                }
                VenueAlerts.shared.post("mt5.\(Self.demoLogin).\(item.id).\(item.status)", text, telegram: !closed)
            }
        }
        message = snapshot == nil ? "مک متصل است. منتظر اتصال ربات به حساب دمو…" : ""
    }

    func refresh() async {
        guard paired, !reading, !sending else { return }
        reading = true
        defer { reading = false }
        do { try await exchange(nil) }
        catch {
            guard !Task.isCancelled, !sending else { return }
            snapshot = nil
            message = "اتصال به مک برقرار نشد. شبکهٔ محلی، دسترسی آیفون و کد اتصال را بررسی کنید."
        }
    }

    func watch() async {
        while !Task.isCancelled && paired {
            await refresh()
            await VenueAlerts.shared.flush()
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
        }
    }

    func submit(_ plan: MT5Plan) async {
        guard !sending, snapshot?.enabled == true, Date().timeIntervalSince(refreshed) < 8 else {
            message = "قیمت را به‌روز کنید و اتصال ربات را بررسی کنید."
            return
        }
        sending = true
        revision += 1
        defer { sending = false }
        do { try await exchange(plan) }
        catch {
            snapshot = nil
            message = (error as? MT5Error)?.text ?? "نتیجه نامشخص است. پیش از تلاش دوباره ژورنال و متاتریدر را بررسی کنید."
        }
    }
}

nonisolated enum VenueAlertSanitizer {
    static func sanitizeID(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789:._-")
        var filtered = ""
        filtered.reserveCapacity(min(raw.count, 150))
        for scalar in raw.unicodeScalars {
            if allowed.contains(scalar) {
                filtered.unicodeScalars.append(scalar)
            } else {
                filtered.append("_")
            }
            if filtered.count >= 150 { break }
        }
        if !filtered.isEmpty { return filtered }
        let digest = SHA256.hash(data: Data(raw.utf8))
        return "id." + digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func clampText(_ raw: String, limit: Int = 2800) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.count <= limit { return trimmed }
        return String(trimmed.prefix(max(1, limit - 1))) + "…"
    }
}

@MainActor @Observable
final class VenueAlerts {
    static let shared = VenueAlerts()
    private let storage = "forward.venue.outbox.v1"
    private let orderStorage = "forward.venue.order.v1"
    private let seenStorage = "forward.venue.seen.v1"
    private var flushing = false
    private(set) var pending: [String: String]
    private var pendingOrder: [String]
    private var seenOrder: [String]
    private var seenSet: Set<String>
    private(set) var status = ""
    private(set) var recent: [String] = UserDefaults.standard.stringArray(forKey: "forward.venue.history") ?? []

    private init() {
        let defaults = UserDefaults.standard
        let storedPending = defaults.dictionary(forKey: storage) as? [String: String] ?? [:]
        var storedOrder = (defaults.stringArray(forKey: orderStorage) ?? []).filter { storedPending[$0] != nil }
        for key in storedPending.keys.sorted() where !storedOrder.contains(key) {
            storedOrder.append(key)
        }
        let storedSeen = defaults.stringArray(forKey: seenStorage) ?? []
        self.pending = storedPending
        self.pendingOrder = storedOrder
        self.seenOrder = storedSeen
        self.seenSet = Set(storedSeen)
    }

    func hasSeen(_ id: String) -> Bool {
        seenSet.contains(VenueAlertSanitizer.sanitizeID(id))
    }

    func post(_ id: String, _ text: String, notify: Bool = true, telegram: Bool = true) {
        guard notify || telegram else { return }
        let safeID = VenueAlertSanitizer.sanitizeID(id)
        let cleanText = VenueAlertSanitizer.clampText(text)
        guard !cleanText.isEmpty, !seenSet.contains(safeID) else { return }

        seenSet.insert(safeID)
        seenOrder.append(safeID)
        if seenOrder.count > 1000 {
            let dropCount = seenOrder.count - 1000
            for dropped in seenOrder.prefix(dropCount) {
                seenSet.remove(dropped)
            }
            seenOrder.removeFirst(dropCount)
        }
        UserDefaults.standard.set(seenOrder, forKey: seenStorage)

        if notify {
            recent.insert(cleanText, at: 0)
            recent = Array(recent.prefix(50))
            UserDefaults.standard.set(recent, forKey: "forward.venue.history")
            let content = UNMutableNotificationContent()
            let parts = cleanText.split(separator: "\n", maxSplits: 1)
            content.title = String(parts.first ?? "")
            content.body = parts.count > 1 ? String(parts[1]) : ""
            content.sound = .default
            let request = UNNotificationRequest(identifier: "venue." + safeID, content: content, trigger: nil)
            Task { try? await UNUserNotificationCenter.current().add(request) }
        }
        if telegram {
            if pending[safeID] == nil {
                pendingOrder.append(safeID)
            }
            pending[safeID] = cleanText
            if pendingOrder.count > 240 {
                let dropCount = pendingOrder.count - 240
                for dropped in pendingOrder.prefix(dropCount) {
                    pending.removeValue(forKey: dropped)
                }
                pendingOrder.removeFirst(dropCount)
            }
            UserDefaults.standard.set(pending, forKey: storage)
            UserDefaults.standard.set(pendingOrder, forKey: orderStorage)
            Task { await flush() }
        }
    }

    func flush() async {
        let mt = MT5Store.shared
        guard !flushing, mt.paired, mt.telegramConfigured, !pending.isEmpty else { return }
        flushing = true
        defer { flushing = false }
        while !pendingOrder.isEmpty, !Task.isCancelled {
            let key = pendingOrder[0]
            guard let value = pending[key] else {
                pendingOrder.removeFirst()
                UserDefaults.standard.set(pendingOrder, forKey: orderStorage)
                continue
            }
            do {
                try await mt.report(key, text: value)
                pending.removeValue(forKey: key)
                if pendingOrder.first == key {
                    pendingOrder.removeFirst()
                } else {
                    pendingOrder.removeAll { $0 == key }
                }
                UserDefaults.standard.set(pending, forKey: storage)
                UserDefaults.standard.set(pendingOrder, forKey: orderStorage)
                status = "گزارش به صف تلگرام مک رسید."
            } catch {
                status = "ارسال به مک ناموفق بود؛ تلاش دوباره با اتصال بعدی."
                break
            }
        }
    }
}
