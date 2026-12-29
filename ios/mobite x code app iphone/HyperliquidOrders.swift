import Foundation

nonisolated struct HLFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum HyperliquidRiskCalculator {
    static func normalizedFuturesSymbol(_ raw: String) -> String? {
        var value = raw.uppercased().filter { !"/-_ ".contains($0) }
        if value.hasSuffix("USDT") || value.hasSuffix("USDC") { value.removeLast(4) }
        return value.isEmpty ? nil : value
    }
}

struct HLMarket {
    let id: Int
    let name: String
    let decimals: Int
    let maxLeverage: Int
    let mark: Double
    let mid: Double
    // A k-token represents 1000 underlying coins. Keep journal units in signal terms.
    let scale: Double

    func price(_ value: Double) throws -> String {
        guard value.isFinite, value > 0 else { throw HLFailure("قیمت معتبر نیست.") }
        let places = max(0, min(6 - decimals, 4 - Int(floor(log10(value)))))
        let result = Self.fixed(value, places)
        guard result != "0" else { throw HLFailure("قیمت از کوچک‌ترین گام مجاز کمتر است.") }
        return result
    }

    static func fixed(_ value: Double, _ places: Int) -> String {
        var text = String(format: "%.*f", places, value)
        if text.contains(".") {
            while text.last == "0" { text.removeLast() }
            if text.last == "." { text.removeLast() }
        }
        return text
    }
}

struct HLPlan {
    let market: HLMarket
    let long: Bool
    let leverage: Int
    let size: String
    let limit: String
    let stop: String
    let target: String
    let slLimit: String
    let tpLimit: String
    let notional: Double
    let estimatedRisk: Double
    let liquidationWarning: Bool

    init(market m: HLMarket, long: Bool, entry: Double, loss: Double, rr: Double, risk: Double, leverage: Int) throws {
        market = m
        self.long = long
        self.leverage = leverage
        guard leverage > 0, leverage <= m.maxLeverage, risk.isFinite, risk > 0, rr > 0,
              entry > 0, long ? loss < entry : loss > entry else {
            throw HLFailure("ریسک، اهرم یا جهت حد ضرر معتبر نیست.")
        }
        let direction = long ? 1.0 : -1.0
        stop = try m.price(loss * m.scale)
        target = try m.price((entry + direction * abs(entry - loss) * rr) * m.scale)
        // Keep the IOC cap inside the target even on narrow setups.
        let room = abs((Double(target) ?? m.mid) - m.mid)
        limit = try m.price(m.mid + direction * min(m.mid * 0.02, room / 4))
        guard let sl = Double(stop), let tp = Double(target), let worst = Double(limit),
              [m.mark, m.mid, worst].allSatisfy({ ($0 - sl) * direction > 0 && (tp - $0) * direction > 0 }) else {
            throw HLFailure("قیمت فعلی یا سقف لغزش ورود از محدودهٔ حد سود و ضرر خارج است.")
        }
        slLimit = try m.price(sl * (1 - direction * 0.08))
        tpLimit = try m.price(tp * (1 - direction * 0.08))
        let factor = pow(10.0, Double(m.decimals))
        let qty = floor(risk / abs(worst - sl) * factor) / factor
        guard qty.isFinite, qty > 0 else { throw HLFailure("حجم از حداقل گام بازار کمتر است.") }
        size = HLMarket.fixed(qty, m.decimals)
        notional = qty * m.mid
        estimatedRisk = qty * abs(m.mid - sl)
        liquidationWarning = abs(worst - sl) / worst >= 1 / Double(leverage) - 0.5 / Double(m.maxLeverage)
        guard [m.mid, m.mark, entry * m.scale, worst, Double(slLimit) ?? 0, Double(tpLimit) ?? 0]
            .allSatisfy({ $0 * qty >= 10 }) else {
            throw HLFailure("ارزش ورود و هر دو سفارش خروج باید دست‌کم ۱۰ دلار باشد.")
        }
    }

    var leverageAction: MsgPackValue {
        .map([("type", .string("updateLeverage")), ("asset", .int(Int64(market.id))),
              ("isCross", .bool(true)), ("leverage", .int(Int64(leverage)))])
    }

    var orderAction: MsgPackValue {
        func wire(_ price: String, trigger: String? = nil, kind: String = "") -> MsgPackValue {
            let type: MsgPackValue
            if let trigger {
                type = .map([("trigger", .map([("isMarket", .bool(true)), ("triggerPx", .string(trigger)),
                                               ("tpsl", .string(kind))]))])
            } else {
                type = .map([("limit", .map([("tif", .string("Ioc"))]))])
            }
            return .map([("a", .int(Int64(market.id))), ("b", .bool(trigger == nil ? long : !long)),
                         ("p", .string(price)), ("s", .string(size)), ("r", .bool(trigger != nil)), ("t", type)])
        }
        return .map([("type", .string("order")), ("orders", .array([
            wire(limit), wire(slLimit, trigger: stop, kind: "sl"), wire(tpLimit, trigger: target, kind: "tp")
        ])), ("grouping", .string("normalTpsl"))])
    }
}

nonisolated extension MsgPackValue {
    // Use the same ordered pairs for JSON and the signed MessagePack bytes.
    func json() throws -> String {
        switch self {
        case .string(let s): return String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
        case .bool(let b): return String(b)
        case .int(let i): return String(i)
        case .uint(let i): return String(i)
        case .map(let pairs):
            return "{" + (try pairs.map { try MsgPackValue.string($0.0).json() + ":" + $0.1.json() }).joined(separator: ",") + "}"
        case .array(let items): return "[" + (try items.map { try $0.json() }).joined(separator: ",") + "]"
        }
    }

    func signed(key: Data, nonce: UInt64, mainnet: Bool) throws -> Data {
        var preimage = Data()
        encode(into: &preimage)
        withUnsafeBytes(of: nonce.bigEndian) { preimage.append(contentsOf: $0) }
        preimage.append(0)
        let connectionId = Keccak256.hash(preimage)
        func hash(_ text: String) -> Data { Keccak256.hash(Data(text.utf8)) }
        let domain = hash("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)")
        let chain = U256(w0: 1337, w1: 0, w2: 0, w3: 0).bigEndianData
        let separator = Keccak256.hash(domain + hash("Exchange") + hash("1") + chain + Data(repeating: 0, count: 32))
        let agent = hash("Agent(string source,bytes32 connectionId)")
        let payload = Keccak256.hash(agent + hash(mainnet ? "a" : "b") + connectionId)
        let digest = Keccak256.hash(Data([0x19, 0x01]) + separator + payload)
        let signature = Secp256k1.signDigest(digest, privateKey: key)
        func hex(_ data: Data) -> String { "0x" + data.map { String(format: "%02x", $0) }.joined() }
        let body: MsgPackValue = .map([("action", self), ("nonce", .uint(nonce)), ("signature", .map([
            ("r", .string(hex(signature.r))), ("s", .string(hex(signature.s))), ("v", .int(Int64(signature.v)))
        ]))])
        return Data(try body.json().utf8)
    }
}
