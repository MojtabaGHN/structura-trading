import Foundation
import Security
import Observation

enum HLNetwork: String, Codable {
    case testnet, mainnet
    var title: String { self == .mainnet ? "شبکهٔ اصلی (پول واقعی)" : "شبکهٔ آزمایشی" }
    var domain: String { self == .mainnet ? "hyperliquid.xyz" : "hyperliquid-testnet.xyz" }
}

struct HLAccount: Codable {
    let masterAddress: String
    let agentPrivateKey: Data
    let agent: String

    static func parse(_ value: String, length: Int) throws -> Data {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("0x") { text.removeFirst(2) }
        guard text.count == length, text.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw HLFailure("طول یا قالب آدرس یا کلید درست نیست.")
        }
        var bytes = Data()
        while !text.isEmpty {
            guard let byte = UInt8(text.prefix(2), radix: 16) else { throw HLFailure("کلید نامعتبر است.") }
            bytes.append(byte)
            text.removeFirst(2)
        }
        if length == 64 {
            let number = U256(bigEndianBytes: bytes)
            guard !number.isZero, number < Secp256k1.n else { throw HLFailure("کلید نامعتبر است.") }
        }
        return bytes
    }

    static func query(_ network: HLNetwork) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Structura.Hyperliquid",
         kSecAttrAccount as String: network.rawValue]
    }

    static func read(_ network: HLNetwork) -> Self? {
        var query = query(network)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save(_ network: HLNetwork) throws {
        let query = Self.query(network)
        let values: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(self),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw HLFailure("ذخیره در دسته‌کلید آیفون انجام نشد.") }
    }
}

typealias HLJSON = [String: Any]

struct HyperliquidAPI {
    let network: HLNetwork
    nonisolated private static let session = URLSession(configuration: .ephemeral)
    private static var lastNonce: UInt64 = 0

    nonisolated static func resetConnections() {
        session.reset {}
    }

    private func post(_ path: String, _ body: Data) async throws -> Any {
        guard let url = URL(string: "https://api.\(network.domain)/\(path)") else { throw HLFailure("نشانی نامعتبر است.") }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let result = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else {
            throw HLFailure("پاسخ معتبر از هایپرلیکویید دریافت نشد.")
        }
        return result
    }

    private func info(_ type: String, _ user: String? = nil) async throws -> Any {
        var body = ["type": type]
        body["user"] = user
        return try await post("info", JSONEncoder().encode(body))
    }

    static func number(_ value: Any?) -> Double? {
        if let text = value as? String { return Double(text) }
        return (value as? NSNumber)?.doubleValue
    }

    func market(_ symbol: String) async throws -> HLMarket {
        guard let base = HyperliquidRiskCalculator.normalizedFuturesSymbol(symbol),
              let response = try await info("metaAndAssetCtxs") as? [Any], response.count == 2,
              let universe = (response[0] as? HLJSON)?["universe"] as? [HLJSON],
              let contexts = response[1] as? [HLJSON] else { throw HLFailure("اطلاعات بازار دریافت نشد.") }
        let thousand = base.hasPrefix("1000")
        let alias = "K" + (thousand ? String(base.dropFirst(4)) : base)
        for candidate in [base, alias] {
            guard let index = universe.firstIndex(where: { ($0["name"] as? String)?.uppercased() == candidate }),
                  contexts.indices.contains(index) else { continue }
            let item = universe[index], ctx = contexts[index]
            guard item["isDelisted"] as? Bool != true, item["onlyIsolated"] as? Bool != true,
                  let name = item["name"] as? String, candidate == base || name.hasPrefix("k"),
                  let decimals = item["szDecimals"] as? Int, (0...6).contains(decimals),
                  let maxLev = item["maxLeverage"] as? Int, maxLev > 0,
                  let mark = Self.number(ctx["markPx"]), mark > 0 else { break }
            return HLMarket(id: index, name: name, decimals: decimals, maxLeverage: maxLev,
                            mark: mark, mid: Self.number(ctx["midPx"]) ?? mark,
                            scale: candidate == base || thousand ? 1 : 1000)
        }
        throw HLFailure("این نماد برای معامله با مارجین مشترک در این شبکه در دسترس نیست.")
    }

    func verify(_ account: HLAccount) async throws -> Double {
        let user = account.masterAddress
        let extras = try? await info("extraAgents", user) as? [HLJSON]
        let web = try? await info("webData3", user) as? HLJSON
        let state = web?["userState"] as? HLJSON
        let now = max(Date().timeIntervalSince1970 * 1000, Self.number(state?["serverTime"]) ?? 0)
        func valid(_ address: Any?, _ expiry: Any?) -> Bool {
            (address as? String)?.lowercased() == account.agent && (Self.number(expiry) ?? 0) > now
        }
        guard valid(state?["agentAddress"], state?["agentValidUntil"]) ||
                extras?.contains(where: { valid($0["address"], $0["validUntil"]) }) == true else {
            throw HLFailure("مجوز فعال این نماینده تأیید نشد. آدرس، شبکه و تاریخ اعتبار را بررسی کنید.")
        }
        let mode = try await info("userAbstraction", user) as? String
        let perp = try await info("clearinghouseState", user) as? HLJSON
        let spot = try await info("spotClearinghouseState", user) as? HLJSON
        let summary = perp?["marginSummary"] as? HLJSON
        let available = Self.number(perp?["withdrawable"]) ?? Self.number(summary?["accountValue"]) ?? 0
        let tokens = spot?["tokenToAvailableAfterMaintenance"] as? [[Any]]
        let row = tokens?.first { $0.count == 2 && Self.number($0[0]) == 0 }
        let cash = (spot?["balances"] as? [HLJSON])?.first { $0["coin"] as? String == "USDC" }
        let free = Self.number(row?.last) ?? ((Self.number(cash?["total"]) ?? 0) - (Self.number(cash?["hold"]) ?? 0))
        if mode == "unifiedAccount" || mode == "portfolioMargin" || (available == 0 && free > 0) {
            return max(0, free)
        }
        return max(0, available)
    }

    func ip() async -> String? {
        guard let url = URL(string: "https://1.1.1.1/cdn-cgi/trace"),
              let (data, _) = try? await Self.session.data(for: URLRequest(url: url, timeoutInterval: 5)),
              let line = String(decoding: data, as: UTF8.self).split(separator: "\n").first(where: { $0.hasPrefix("ip=") })
        else { return nil }
        return String(line.dropFirst(3))
    }

    private func exchange(_ action: MsgPackValue, key: Data) async throws -> HLJSON {
        let nonce = max(Self.lastNonce + 1, UInt64(Date().timeIntervalSince1970 * 1000))
        Self.lastNonce = nonce
        let main = network == .mainnet
        let body = try await Task.detached { try action.signed(key: key, nonce: nonce, mainnet: main) }.value
        guard let result = try await post("exchange", body) as? HLJSON else { throw HLFailure("پاسخ نامعتبر است.") }
        guard result["status"] as? String == "ok", let response = result["response"] as? HLJSON else {
            throw HLFailure("درخواست رد شد. \(result["response"] as? String ?? "")")
        }
        return response
    }

    func submit(_ plan: HLPlan, account: HLAccount, signalID: String) async throws -> HyperliquidExecutionRecord {
        let balance = try await verify(account)
        guard let qty = Double(plan.size), let cap = Double(plan.limit),
              balance >= max(plan.notional, qty * cap) / Double(plan.leverage) else {
            throw HLFailure("موجودی آزاد برای مارجین کافی نیست.")
        }
        let current = try await market(plan.market.name)
        guard current.id == plan.market.id, current.name == plan.market.name,
              current.decimals == plan.market.decimals, abs(current.mid / plan.market.mid - 1) < 0.005,
              let sl = Double(plan.stop), let tp = Double(plan.target),
              [current.mid, current.mark].allSatisfy({ plan.long ? sl < $0 && $0 < tp : tp < $0 && $0 < sl })
        else { throw HLFailure("قیمت تغییر کرده است. قیمت را به‌روز و دوباره بررسی کنید.") }
        let key = account.agentPrivateKey
        let leverage = try await exchange(plan.leverageAction, key: key)
        guard leverage["type"] as? String == "default" else { throw HLFailure("تنظیم اهرم تأیید نشد.") }
        let response = try await exchange(plan.orderAction, key: key)
        return try Self.fill(response, plan: plan, signalID: signalID)
    }

    static func fill(_ response: HLJSON, plan: HLPlan, signalID: String) throws -> HyperliquidExecutionRecord {
        let data = response["data"] as? HLJSON
        let statuses = data?["statuses"] as? [Any] ?? []
        let first = statuses.first as? HLJSON
        if let error = first?["error"] as? String { throw HLFailure("سفارش ورود رد شد. \(error)") }
        guard let fill = first?["filled"] as? HLJSON, let oid = fill["oid"] as? NSNumber,
              let avg = number(fill["avgPx"]), avg > 0, let size = number(fill["totalSz"]), size > 0 else {
            throw HLFailure("اجرای سفارش تأیید نشد. پیش از تلاش دوباره وضعیت حساب را بررسی کنید.")
        }
        var warnings = [String]()
        if size != Double(plan.size) { warnings.append("ورود فقط بخشی از حجم را پوشش داد.") }
        for (i, label) in [(1, "حد ضرر"), (2, "حد سود")] {
            let value = statuses.indices.contains(i) ? statuses[i] : nil
            let child = value as? HLJSON
            if let error = child?["error"] as? String {
                warnings.append("\(label) رد شد. \(error)")
            } else if child?["resting"] == nil && child?["filled"] == nil &&
                        !["waitingForFill", "waitingForTrigger"].contains(value as? String ?? "") {
                warnings.append("\(label) تأیید نشد.")
            }
        }
        return HyperliquidExecutionRecord(signalId: signalID, orderId: oid.stringValue,
            quantity: size * plan.market.scale, entryPrice: avg / plan.market.scale,
            actualRiskUsd: size * abs(avg - (Double(plan.stop) ?? avg)), leverage: plan.leverage,
            warning: warnings.joined(separator: "\n"))
    }
}
