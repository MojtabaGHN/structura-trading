import UserNotifications
import Foundation
import CryptoKit
import Security
import Observation

struct MT5Quote: Codable {
    let symbol: String
    let bid, ask, lot, step, contract: Double
    var spread: Double { 200 * (ask - bid) / (ask + bid) }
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

struct MT5Record: Codable, Identifiable {
    let id, signal, symbol, status: String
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
              buy ? loss < entry : loss > entry else { throw MT5Error("ریسک باید بیشتر از صفر و حداکثر ۵۰ دلار باشد. جهت حد ضرر را هم بررسی کنید.") }
        guard quote.spread >= 0, quote.spread <= 0.15 else { throw MT5Error("اسپرد بیشتر از ۰٫۱۵٪ است.") }
        sl = (loss * 100).rounded() / 100
        tp = ((entry + (buy ? 1 : -1) * abs(entry - loss) * rr) * 100).rounded() / 100
        priceCap = buy ? quote.ask * 1.0005 : quote.bid * 0.9995
        guard tp.isFinite, tp > 0, sl > 0, quote.contract > 0, quote.step > 0,
              buy ? sl < quote.bid && tp > priceCap : sl > quote.ask && tp < priceCap else {
            throw MT5Error("قیمت بروکر با حدهای این سیگنال سازگار نیست.")
        }
        lots = floor(risk / (abs(priceCap - sl) * quote.contract) / quote.step) * quote.step
        guard lots >= quote.lot else { throw MT5Error("ریسک انتخابی برای حداقل حجم بروکر کافی نیست.") }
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
    private let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "Structura.MT5Demo",
        kSecAttrAccount as String: "WMMarkets-Demo"
    ]
    static let demoLogin: Int = {
        guard let url = Bundle.main.url(forResource: "StructuraDemoAccount", withExtension: "txt"),
              let value = try? String(contentsOf: url, encoding: .utf8) else { return 0 }
        return Int(value.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }()
    private var cacheKey: String { "mt5.demo.records.\(Self.demoLogin)" }
    private let session = URLSession(configuration: .ephemeral)

    private init() {
        paired = pairing() != nil
        if let data = UserDefaults.standard.data(forKey: cacheKey) {
            records = (try? JSONDecoder().decode([MT5Record].self, from: data)) ?? []
        }
    }

    private func pairing() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &value) == errSecSuccess,
              let bytes = value as? Data else { return nil }
        return String(data: bytes, encoding: .utf8)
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
        let values: [String: Any] = [kSecValueData as String: Data(text.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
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

    private func exchange(_ plan: MT5Plan?, telegram: (String, String)? = nil) async throws {
        let (url, key) = try parse(pairing() ?? "")
        let current = revision
        let requestID = UUID().uuidString
        var body: [String: Any] = ["kind": plan == nil ? "status" : "order",
            "time": Date().timeIntervalSince1970 * 1000, "requestID": requestID]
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
        guard current == revision, reply.requestID == requestID else { return }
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
            guard Self.demoLogin > 0, demo.login == Self.demoLogin, demo.server == "wmmarkets-demo", demo.currency == "USD" else {
                throw MT5Error("حساب دمو مطابقت ندارد.")
            }
        }
        telegramConfigured = reply.telegramConfigured == true
        snapshot = reply.snapshot
        refreshed = Date()
        if let list = reply.records {
            let encoded = try JSONEncoder().encode(list)
            if UserDefaults.standard.data(forKey: cacheKey) != encoded {
                let previous = records
                records = list
                for item in list where item.status == "closed" && ["target", "stop"].contains(item.exitReason ?? "") {
                    guard !previous.contains(where: { $0.id == item.id && $0.exitReason == item.exitReason }),
                          previous.contains(where: { $0.id == item.id }) || (item.closedAt ?? 0) > Date().timeIntervalSince1970 * 1000 - 86400000 else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = "دموی MT5 • \(item.symbol) • \(item.outcome)"
                    content.body = "خروج \(item.exitPrice ?? 0) • سود و زیان خالص \((item.pnl ?? 0).formatted(.number.precision(.fractionLength(2)))) دلار"
                    content.sound = .default
                    let request = UNNotificationRequest(identifier: "mt5.close." + item.id, content: content, trigger: nil)
                    UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
                }
                UserDefaults.standard.set(encoded, forKey: cacheKey)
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
