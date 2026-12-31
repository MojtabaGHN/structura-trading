import CryptoKit
import Foundation
import Observation
import Security

nonisolated enum NobitexDecimal {
    static func parse(_ raw: String) -> Decimal? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let value = Decimal(string: trimmed, locale: Locale(identifier: "en_US_POSIX")),
              !value.isNaN else { return nil }
        return value
    }

    static func format(_ value: Decimal) -> String {
        if value == 0 { return "0" }
        var copy = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &copy, 10, .plain)
        let raw = NSDecimalNumber(decimal: rounded).stringValue
        if !raw.contains(".") { return raw }
        var out = raw
        while out.hasSuffix("0") { out.removeLast() }
        if out.hasSuffix(".") { out.removeLast() }
        return out
    }

    static func snapDown(_ value: Decimal, step: Decimal) -> Decimal {
        guard step > 0, value > 0 else { return 0 }
        let ratio = (value as NSDecimalNumber).dividing(by: step as NSDecimalNumber)
        let floored = ratio.rounding(accordingToBehavior: NSDecimalNumberHandler(
            roundingMode: .down,
            scale: 0,
            raiseOnExactness: false,
            raiseOnOverflow: false,
            raiseOnUnderflow: false,
            raiseOnDivideByZero: false
        ))
        return floored.multiplying(by: step as NSDecimalNumber) as Decimal
    }

    static func snapNearest(_ value: Decimal, tick: Decimal) -> Decimal {
        guard tick > 0, value > 0 else { return 0 }
        let ratio = (value as NSDecimalNumber).dividing(by: tick as NSDecimalNumber)
        let rounded = ratio.rounding(accordingToBehavior: NSDecimalNumberHandler(
            roundingMode: .plain,
            scale: 0,
            raiseOnExactness: false,
            raiseOnOverflow: false,
            raiseOnUnderflow: false,
            raiseOnDivideByZero: false
        ))
        return rounded.multiplying(by: tick as NSDecimalNumber) as Decimal
    }
}

nonisolated struct NobitexMarginMarket: Decodable, Sendable {
    let maxLeverage: String
    let buyEnabled, sellEnabled: Bool
    let srcCurrency: String?
    let dstCurrency: String?
    let positionFeeRate: String?

    var maxLeverageValue: Int {
        Int(Double(maxLeverage) ?? 1)
    }
}

nonisolated struct NobitexOrderbook: Decodable, Sendable {
    let bids, asks: [[String]]

    var bestBid: Decimal? { bids.first?.first.flatMap(NobitexDecimal.parse) }
    var bestAsk: Decimal? { asks.first?.first.flatMap(NobitexDecimal.parse) }

    var spreadPct: Double? {
        guard let b = bids.first?.first, let a = asks.first?.first,
              let bid = Double(b), let ask = Double(a),
              bid > 0, ask >= bid, ask.isFinite else { return nil }
        return 200 * (ask - bid) / (ask + bid)
    }
}

nonisolated struct NobitexWalletBalance: Identifiable, Sendable {
    let currency: String
    let balance: String
    let blocked: String
    let active: String
    let rialBalance: String?

    var id: String { currency }

    var hasNonZeroBalance: Bool {
        (NobitexDecimal.parse(balance) ?? 0) > 0
            || (NobitexDecimal.parse(blocked) ?? 0) > 0
            || (NobitexDecimal.parse(active) ?? 0) > 0
    }
}

nonisolated struct NobitexPosition: Decodable, Identifiable, Sendable {
    let id: Int
    let srcCurrency, dstCurrency, side, status: String
    let leverage: String?
    let amount: String?
    let entryPrice: String?
    let markPrice: String?
    let unrealizedPNL: String?
    let unrealizedPNLPercent: String?
}

nonisolated struct NobitexPositionsReply: Decodable, Sendable {
    let positions: [NobitexPosition]
    let hasNext: Bool?
}

nonisolated struct NobitexAddOrderReply: Decodable, Sendable {
    struct OrderObj: Decodable, Sendable { let id: Int? }
    let order: OrderObj?
}

nonisolated struct NobitexDelegationTier: Decodable, Sendable {
    let leverage: String
    let limit: String
}

nonisolated struct NobitexDelegationLimits: Decodable, Sendable {
    let buy: [NobitexDelegationTier]?
    let sell: [NobitexDelegationTier]?

    func capacity(buy isBuy: Bool, leverage: Int) -> Decimal? {
        guard let rows = isBuy ? buy : sell else { return nil }
        guard let tier = rows.first(where: { Int(Double($0.leverage) ?? -1) == leverage }) else { return nil }
        return NobitexDecimal.parse(tier.limit)
    }
}

nonisolated struct NobitexOptionsData: Decodable, Sendable {
    let amountPrecisions: [String: String]
    let pricePrecisions: [String: String]
    let minOrders: [String: String]
}

struct NobitexOrderReceipt: Identifiable, Sendable {
    let id: String
    let orderID: String
    let clientOrderID: String
    let symbol: String
    let buy: Bool
    let amount: String
    let price: String
    let tp: String
    let sl: String
    let slLimit: String
    let hasExits: Bool
    let leverage: Int
    let budgetUSDT: String
    let createdAt: Date

    var exitSummary: String {
        hasExits ? "TP \(tp) • SL \(sl) (لیمیت \(slLimit))" : "بدون حد سود و حد ضرر"
    }
}

struct NobitexMarginPlan: Identifiable, Sendable {
    let id = UUID().uuidString
    let symbol: String
    let srcCurrency: String
    let buy: Bool
    let leverage: Int
    let budgetUSDT: Decimal
    let amount: Decimal
    let notionalUSDT: Decimal
    let entryPrice: Decimal
    let tpPrice: Decimal?
    let slPrice: Decimal?
    let slLimitPrice: Decimal?
    let spreadPct: Double
    let estimatedLossUSDT: Double?
    let estimatedProfitUSDT: Double?
    let rrRatio: Double?
    let feeRate: Double
    let liquidationPrice: Decimal

    var hasExits: Bool { tpPrice != nil && slPrice != nil }
    var amountString: String { NobitexDecimal.format(amount) }
    var entryString: String { NobitexDecimal.format(entryPrice) }
    var tpString: String { tpPrice.map(NobitexDecimal.format) ?? "—" }
    var slString: String { slPrice.map(NobitexDecimal.format) ?? "—" }
    var slLimitString: String { slLimitPrice.map(NobitexDecimal.format) ?? "—" }
    var liquidationString: String { NobitexDecimal.format(liquidationPrice) }
    var notionalString: String { NobitexDecimal.format(notionalUSDT) }

    init(
        symbol: String,
        buy: Bool,
        budgetUSDT: Decimal,
        maxBudgetUSDT: Decimal,
        leverage: Int,
        rawEntry: Decimal,
        rawTP: Decimal?,
        rawSL: Decimal?,
        rawSLLimit: Decimal? = nil,
        maxSpreadPct: Double,
        market: NobitexMarginMarket,
        book: NobitexOrderbook,
        options: NobitexOptionsData,
        limits: NobitexDelegationLimits?
    ) throws {
        let sym = symbol.uppercased()
        self.symbol = sym
        let src = (market.srcCurrency ?? String(sym.dropLast(4))).lowercased()
        let dst = (market.dstCurrency ?? "usdt").lowercased()
        guard sym.hasSuffix("USDT"), dst == "usdt", !src.isEmpty else {
            throw NobitexError("فقط بازارهای تعهدی USDT پشتیبانی می‌شوند.")
        }
        guard buy ? market.buyEnabled : market.sellEnabled else {
            throw NobitexError(buy ? "خرید تعهدی در این بازار غیرفعال است." : "فروش تعهدی در این بازار غیرفعال است.")
        }
        guard let stepStr = options.amountPrecisions[sym], let step = NobitexDecimal.parse(stepStr), step > 0,
              let tickStr = options.pricePrecisions[sym], let tick = NobitexDecimal.parse(tickStr), tick > 0,
              let minOrderStr = options.minOrders["usdt"], let minOrderUSDT = NobitexDecimal.parse(minOrderStr) else {
            throw NobitexError("مشخصات دقت سفارش نوبیتکس برای \(sym) دریافت نشد.")
        }
        guard budgetUSDT > 0, budgetUSDT <= maxBudgetUSDT else {
            throw NobitexError("بودجهٔ مارجین باید بین حداقل سفارش و \(NobitexDecimal.format(maxBudgetUSDT)) تتر باشد.")
        }
        let maxLev = min(5, max(1, market.maxLeverageValue))
        guard leverage >= 1, leverage <= maxLev else {
            throw NobitexError("اهرم مجاز برای این بازار بین ۱ تا \(maxLev)× است.")
        }
        guard let bid = book.bestBid, let ask = book.bestAsk, bid > 0, ask >= bid,
              let spread = book.spreadPct, spread <= maxSpreadPct else {
            let capText = maxSpreadPct.formatted(.number.precision(.fractionLength(0...2)))
            throw NobitexError("اسپرد دفتر سفارش بیشتر از \(capText)٪ یا قیمت دوطرفه ناموجود است.")
        }

        let snappedEntry = NobitexDecimal.snapNearest(rawEntry, tick: tick)
        let entry: Decimal
        if snappedEntry >= bid && snappedEntry <= ask {
            entry = snappedEntry
        } else {
            entry = NobitexDecimal.snapNearest(buy ? ask : bid, tick: tick)
        }
        guard entry >= bid, entry <= ask else {
            throw NobitexError("قیمت ورود باید بین بهترین خرید و فروش لحظه‌ای باشد.")
        }

        // TP/SL are optional: a naked position is allowed, but the UI must warn about liquidation.
        let hasTP = (rawTP ?? 0) > 0
        let hasSL = (rawSL ?? 0) > 0
        guard hasTP == hasSL else {
            throw NobitexError("حد سود و حد ضرر باید هر دو با هم وارد شوند یا هر دو خالی باشند.")
        }
        var tp: Decimal?
        var sl: Decimal?
        var slLimit: Decimal?
        if hasTP, hasSL, let rawTP, let rawSL {
            let tpSnap = NobitexDecimal.snapNearest(rawTP, tick: tick)
            let slSnap = NobitexDecimal.snapNearest(rawSL, tick: tick)
            let defaultLimitRaw: Decimal = buy ? (slSnap * Decimal(string: "0.998")!) : (slSnap * Decimal(string: "1.002")!)
            var limitSnap = NobitexDecimal.snapNearest(rawSLLimit ?? defaultLimitRaw, tick: tick)
            if buy && limitSnap >= slSnap { limitSnap = max(tick, slSnap - tick) }
            if !buy && limitSnap <= slSnap { limitSnap = slSnap + tick }

            guard buy ? (limitSnap < slSnap && slSnap < entry && entry < tpSnap)
                      : (tpSnap < entry && entry < slSnap && slSnap < limitSnap) else {
                throw NobitexError("ترتیب قیمت ورود، حد ضرر، حد لیمیت و حد سود معتبر نیست.")
            }
            tp = tpSnap
            sl = slSnap
            slLimit = limitSnap
        }

        let positionBudget = budgetUSDT * Decimal(leverage)
        let rawAmount = (positionBudget as NSDecimalNumber).dividing(by: entry as NSDecimalNumber) as Decimal
        let amount = NobitexDecimal.snapDown(rawAmount, step: step)
        let notional = amount * entry
        guard amount > 0, notional >= minOrderUSDT else {
            throw NobitexError("حجم محاسبه‌شده کمتر از حداقل سفارش نوبیتکس (\(NobitexDecimal.format(minOrderUSDT)) USDT) است.")
        }

        if let limits, let cap = limits.capacity(buy: buy, leverage: leverage) {
            let needed = buy ? notional : amount
            if needed > cap {
                let unit = buy ? "USDT" : src.uppercased()
                throw NobitexError("ظرفیت اهرم \(leverage)× نوبیتکس کافی نیست (سقف \(NobitexDecimal.format(cap)) \(unit)).")
            }
        }

        let entryD = NSDecimalNumber(decimal: entry).doubleValue
        let amtD = NSDecimalNumber(decimal: amount).doubleValue
        var lossUSDT: Double?
        var profitUSDT: Double?
        var rr: Double?
        if let tp, let sl {
            let loss = abs(entryD - NSDecimalNumber(decimal: sl).doubleValue) * amtD
            let profit = abs(NSDecimalNumber(decimal: tp).doubleValue - entryD) * amtD
            lossUSDT = loss
            profitUSDT = profit
            rr = loss > 0 ? profit / loss : 0
        }

        // Isolated-margin estimate: maintenance margin is approximated at half the position fee rate.
        // The exchange's exact liquidation engine (which may use cross margin) can differ.
        let feeRate = max(0, Double(market.positionFeeRate ?? "0.0005") ?? 0.0005)
        let maintenance = feeRate * 0.5
        let liqMove = entryD * max(0, 1 / Double(leverage) - maintenance)
        let rawLiq = buy ? entryD - liqMove : entryD + liqMove
        let liqSnap = NobitexDecimal.snapNearest(Decimal(max(0, rawLiq)), tick: tick)

        self.srcCurrency = src
        self.buy = buy
        self.leverage = leverage
        self.budgetUSDT = budgetUSDT
        self.amount = amount
        self.notionalUSDT = notional
        self.entryPrice = entry
        self.tpPrice = tp
        self.slPrice = sl
        self.slLimitPrice = slLimit
        self.spreadPct = spread
        self.estimatedLossUSDT = lossUSDT
        self.estimatedProfitUSDT = profitUSDT
        self.rrRatio = rr
        self.feeRate = feeRate
        self.liquidationPrice = liqSnap
    }

    func payload(clientOrderID: String) -> [String: Any] {
        var body: [String: Any] = [
            "type": buy ? "buy" : "sell",
            "execution": "limit",
            "srcCurrency": srcCurrency,
            "dstCurrency": "usdt",
            "amount": amountString,
            "price": entryString,
            "leverage": String(leverage),
            "clientOrderId": clientOrderID
        ]
        if hasExits, let tpPrice, let slPrice, let slLimitPrice {
            body["exitOrders"] = [[
                "price": NobitexDecimal.format(tpPrice),
                "stopPrice": NobitexDecimal.format(slPrice),
                "stopLimitPrice": NobitexDecimal.format(slLimitPrice)
            ]]
        }
        return body
    }
}

struct NobitexError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

private final class NobitexNoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

@MainActor @Observable
final class NobitexStore {
    static let shared = NobitexStore()

    private(set) var markets: [String: NobitexMarginMarket] = [:]
    private(set) var books: [String: NobitexOrderbook] = [:]
    private(set) var options: NobitexOptionsData?
    private(set) var positions: [NobitexPosition] = []
    private(set) var hasMorePositions = false
    private(set) var usdtBalance: String?
    private(set) var usdtActiveBalance: String?
    private(set) var usdtBlockedBalance: String?
    private(set) var marginWallets: [NobitexWalletBalance] = []
    private(set) var spotUsdtBalance: String?
    private(set) var walletError = ""
    private(set) var positionsError = ""
    private(set) var updated: Date?
    private(set) var loading = false
    private(set) var submitting = false
    private(set) var message = ""
    private(set) var receipts: [NobitexOrderReceipt] = []

    /// The Secret Key is persisted locally on the device (UserDefaults) and loaded once at launch.
    /// Keychain is still tried first as a fallback for older installs.
    private static let savedSecretKey = "nobitex.margin.secret.v1"
    private var secretSeed: String = ""
    private(set) var authenticated = false
    private(set) var hasSavedSecret = false

    private let keychainQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "Structura.Nobitex",
        kSecAttrAccount as String: "Nobitex-Margin-Secret"
    ]

    private let redirectDelegate = NobitexNoRedirectDelegate()
    private var revision = 0

    private init() {
        if let saved = readSavedSecret(), parsePrivateKey(saved) != nil {
            secretSeed = saved
            authenticated = true
            hasSavedSecret = true
        }
    }

    private func readKeychainSecret() -> String? {
        var query = keychainQuery
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func readSavedSecret() -> String? {
        if let stored = UserDefaults.standard.string(forKey: Self.savedSecretKey) {
            let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return readKeychainSecret()
    }

    private func saveSecret(_ secret: String) -> Bool {
        UserDefaults.standard.set(secret, forKey: Self.savedSecretKey)
        // Best-effort Keychain copy for compatibility with earlier installs.
        SecItemDelete(keychainQuery as CFDictionary)
        let entry: [String: Any] = keychainQuery.merging([
            kSecValueData as String: Data(secret.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]) { _, new in new }
        _ = SecItemAdd(entry as CFDictionary, nil)
        return true
    }

    private func deleteSavedSecret() {
        UserDefaults.standard.removeObject(forKey: Self.savedSecretKey)
        SecItemDelete(keychainQuery as CFDictionary)
    }

    var usdtMarketSymbols: [String] {
        markets.keys.filter { $0.hasSuffix("USDT") }.sorted()
    }

    nonisolated static func resolveMarginSymbol(for rawSymbol: String, in markets: [String: NobitexMarginMarket]) -> String? {
        let upper = rawSymbol.uppercased().filter { !"/-_ ".contains($0) }
        guard !upper.isEmpty, !ChartSymbolCatalog.isIranStock(rawSymbol) else { return nil }
        if upper.hasSuffix("USDT"), markets[upper] != nil { return upper }
        if upper.hasSuffix("USDC") {
            let candidate = String(upper.dropLast(4)) + "USDT"
            if markets[candidate] != nil { return candidate }
        }
        let candidate = upper + "USDT"
        if markets[candidate] != nil { return candidate }
        return nil
    }

    func clearSecrets(removeSaved: Bool = true) {
        if removeSaved {
            deleteSavedSecret()
            hasSavedSecret = false
        }
        secretSeed = ""
        authenticated = false
        positions = []
        hasMorePositions = false
        usdtBalance = nil
        usdtActiveBalance = nil
        usdtBlockedBalance = nil
        marginWallets = []
        spotUsdtBalance = nil
        walletError = ""
        positionsError = ""
        revision += 1
    }

    func reconnectSavedSecret() async {
        guard let saved = readSavedSecret(), parsePrivateKey(saved) != nil else {
            hasSavedSecret = false
            message = "کلید ذخیره‌شده‌ای یافت نشد."
            return
        }
        secretSeed = saved
        authenticated = true
        hasSavedSecret = true
        await load(secret: saved)
    }

    func refreshPublic() async {
        await load(secret: authenticated ? secretSeed : "")
    }

    func connect(secret: String) async {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            message = "کلید خصوصی را وارد کنید."
            return
        }
        guard parsePrivateKey(trimmed) != nil else {
            message = "قالب Secret Key معتبر نیست."
            return
        }
        let previousSaved = hasSavedSecret
        secretSeed = trimmed
        authenticated = true
        await load(secret: trimmed)
        if authenticated && !secretSeed.isEmpty {
            _ = saveSecret(trimmed)
            hasSavedSecret = true
        } else {
            hasSavedSecret = previousSaved
            secretSeed = ""
        }
    }

    func refresh() async {
        await load(secret: authenticated ? secretSeed : "")
    }

    func fetchOrderbook(symbol: String) async throws -> NobitexOrderbook {
        let data = try await request("/v3/orderbook/\(symbol.uppercased())", authenticated: false)
        return try JSONDecoder().decode(NobitexOrderbook.self, from: data)
    }

    func refreshOrderbook(symbol: String) async {
        let sym = symbol.uppercased()
        if let fresh = try? await fetchOrderbook(symbol: sym) {
            books[sym] = fresh
        }
    }

    func fetchDelegationLimits(symbol: String) async throws -> NobitexDelegationLimits {
        guard authenticated, !secretSeed.isEmpty else {
            throw NobitexError("ابتدا به حساب نوبیتکس متصل شوید.")
        }
        struct Wrapper: Decodable { let limits: NobitexDelegationLimits }
        let data = try await request("/margin/v2/delegation-limit?market=\(symbol.uppercased())", authenticated: true, secretOverride: secretSeed)
        return try JSONDecoder().decode(Wrapper.self, from: data).limits
    }

    func prepareAndSubmit(
        symbol: String,
        buy: Bool,
        budgetUSDT: Decimal,
        maxBudgetUSDT: Decimal,
        leverage: Int,
        entry: Decimal,
        tp: Decimal?,
        sl: Decimal?,
        slLimit: Decimal?,
        maxSpreadPct: Double
    ) async throws -> NobitexOrderReceipt {
        guard authenticated, !secretSeed.isEmpty else {
            throw NobitexError("ابتدا Secret Key نوبیتکس را وارد و تأیید کنید.")
        }
        guard !submitting else {
            throw NobitexError("در حال ارسال سفارش قبلی هستیم.")
        }
        submitting = true
        defer { submitting = false }

        // Always verify fresh market options, orderbook, and delegation capacity right before submission.
        let sym = symbol.uppercased()
        async let marketsTask = fetchMarkets()
        async let optionsTask = fetchOptions()
        async let bookTask = fetchOrderbook(symbol: sym)
        async let limitsTask = fetchDelegationLimits(symbol: sym)

        let freshMarkets = try await marketsTask
        let freshOptions = try await optionsTask
        let freshBook = try await bookTask
        let freshLimits = try await limitsTask

        markets = freshMarkets
        options = freshOptions
        books[sym] = freshBook

        guard let market = freshMarkets[sym] else {
            throw NobitexError("بازار \(sym) در فهرست تعهدی نوبیتکس یافت نشد.")
        }

        let plan = try NobitexMarginPlan(
            symbol: sym,
            buy: buy,
            budgetUSDT: budgetUSDT,
            maxBudgetUSDT: maxBudgetUSDT,
            leverage: leverage,
            rawEntry: entry,
            rawTP: tp,
            rawSL: sl,
            rawSLLimit: slLimit,
            maxSpreadPct: maxSpreadPct,
            market: market,
            book: freshBook,
            options: freshOptions,
            limits: freshLimits
        )

        let clientID = "S-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24)
        let payloadData = try JSONSerialization.data(withJSONObject: plan.payload(clientOrderID: clientID))
        guard let bodyString = String(data: payloadData, encoding: .utf8) else {
            throw NobitexError("خطا در آماده‌سازی سفارش.")
        }

        let rawResponse = try await request("/margin/orders/add", body: bodyString, authenticated: true, secretOverride: secretSeed)
        let decoded = try JSONDecoder().decode(NobitexAddOrderReply.self, from: rawResponse)
        guard let orderID = decoded.order?.id else {
            throw NobitexError("وضعیت سفارش نامشخص است؛ پیش از تلاش دوباره سفارش‌های نوبیتکس را بررسی کنید.")
        }

        let receipt = NobitexOrderReceipt(
            id: UUID().uuidString,
            orderID: String(orderID),
            clientOrderID: clientID,
            symbol: sym,
            buy: buy,
            amount: plan.amountString,
            price: plan.entryString,
            tp: plan.tpString,
            sl: plan.slString,
            slLimit: plan.slLimitString,
            hasExits: plan.hasExits,
            leverage: plan.leverage,
            budgetUSDT: NobitexDecimal.format(plan.budgetUSDT),
            createdAt: Date()
        )
        receipts.insert(receipt, at: 0)
        if receipts.count > 50 { receipts.removeLast(receipts.count - 50) }
        Task { await refresh() }
        return receipt
    }

    private func load(secret: String) async {
        let current = revision
        loading = true
        message = ""
        defer { if current == revision { loading = false } }

        do {
            async let marketsTask = fetchMarkets()
            async let booksTask = fetchAllOrderbooks()
            async let optionsTask = fetchOptions()

            let loadedMarkets = try await marketsTask
            let loadedBooks = try await booksTask
            let loadedOptions = try await optionsTask

            guard !Task.isCancelled, current == revision else { return }
            markets = loadedMarkets
            books = loadedBooks
            options = loadedOptions
            updated = Date()

            guard !secret.isEmpty else {
                positions = []
                hasMorePositions = false
                usdtBalance = nil
                usdtActiveBalance = nil
                usdtBlockedBalance = nil
                marginWallets = []
                spotUsdtBalance = nil
                walletError = ""
                positionsError = ""
                return
            }

            walletError = ""
            positionsError = ""

            // Fetch margin wallets, spot USDT, and active positions independently so one failure
            // never hides the user's actual margin balance.
            async let marginOutcome: Result<[NobitexWalletBalance], Error> = {
                do { return .success(try await self.fetchMarginWallets(secret: secret)) }
                catch { return .failure(error) }
            }()
            async let spotOutcome: String? = {
                try? await self.fetchSpotUSDT(secret: secret)
            }()
            async let positionsOutcome: Result<NobitexPositionsReply, Error> = {
                do {
                    let data = try await self.request("/positions/list?status=active", authenticated: true, secretOverride: secret)
                    return .success(try JSONDecoder().decode(NobitexPositionsReply.self, from: data))
                } catch {
                    return .failure(error)
                }
            }()

            let marginResult = await marginOutcome
            let spotResult = await spotOutcome
            let posResult = await positionsOutcome

            guard !Task.isCancelled, current == revision else { return }

            switch marginResult {
            case .success(let wallets):
                marginWallets = wallets.filter { $0.hasNonZeroBalance }
                if let usdt = wallets.first(where: { $0.currency == "USDT" }) {
                    usdtBalance = usdt.balance
                    usdtActiveBalance = usdt.active
                    usdtBlockedBalance = usdt.blocked
                } else {
                    usdtBalance = "0"
                    usdtActiveBalance = "0"
                    usdtBlockedBalance = "0"
                }
                walletError = ""
            case .failure(let error):
                if (error as? URLError)?.code == .userAuthenticationRequired {
                    throw error
                }
                usdtBalance = nil
                usdtActiveBalance = nil
                usdtBlockedBalance = nil
                marginWallets = []
                if let nobitexErr = error as? NobitexError {
                    walletError = nobitexErr.text
                } else {
                    walletError = "خواندن موجودی تعهدی ناموفق بود (\(error.localizedDescription))."
                }
            }

            spotUsdtBalance = spotResult

            switch posResult {
            case .success(let pos):
                positions = pos.positions
                hasMorePositions = pos.hasNext == true
                positionsError = ""
            case .failure(let error):
                if (error as? URLError)?.code == .userAuthenticationRequired {
                    throw error
                }
                positions = []
                hasMorePositions = false
                if let nobitexErr = error as? NobitexError {
                    positionsError = nobitexErr.text
                } else {
                    positionsError = "خواندن فهرست موقعیت‌های فعال ناموفق بود."
                }
            }

            updated = Date()
        } catch {
            guard !Task.isCancelled, current == revision else { return }
            if let nobitexErr = error as? NobitexError {
                message = nobitexErr.text
            } else if (error as? URLError)?.code == .userAuthenticationRequired {
                clearSecrets(removeSaved: false)
                message = "کلید API یا IP مجاز آیفون در نوبیتکس را بررسی کنید."
            } else {
                message = "دریافت اطلاعات نوبیتکس ناموفق بود. دوباره تلاش کنید."
            }
        }
    }

    private func fetchMarginWallets(secret: String) async throws -> [NobitexWalletBalance] {
        do {
            let data = try await request(
                "/users/wallets/list",
                body: #"{"type":"margin","includeDepositAddresses":false}"#,
                authenticated: true,
                secretOverride: secret
            )
            return try Self.parseWallets(from: data)
        } catch {
            if (error as? URLError)?.code == .userAuthenticationRequired {
                throw error
            }
            let fallbackData = try await request(
                "/v2/wallets?currencies=usdt&type=margin",
                authenticated: true,
                secretOverride: secret
            )
            return try Self.parseWallets(from: fallbackData)
        }
    }

    private func fetchSpotUSDT(secret: String) async throws -> String? {
        let data = try await request(
            "/v2/wallets?currencies=usdt&type=spot",
            authenticated: true,
            secretOverride: secret
        )
        let wallets = try Self.parseWallets(from: data)
        return wallets.first(where: { $0.currency == "USDT" })?.balance ?? "0"
    }

    nonisolated static func parseWallets(from data: Data) throws -> [NobitexWalletBalance] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawWallets = root["wallets"] else {
            throw NobitexError("ساختار پاسخ کیف‌پول نوبیتکس قابل خواندن نبود.")
        }

        func stringify(_ value: Any?) -> String? {
            if let s = value as? String { return s }
            if let n = value as? NSNumber {
                if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
                return n.stringValue
            }
            return nil
        }

        func buildWallet(currency rawCurrency: String, dict: [String: Any]) -> NobitexWalletBalance? {
            let currency = rawCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !currency.isEmpty else { return nil }
            let rawBal = stringify(dict["balance"]) ?? "0"
            let rawBlocked = stringify(dict["blockedBalance"]) ?? stringify(dict["blocked"]) ?? "0"
            let balDec = NobitexDecimal.parse(rawBal) ?? 0
            let blockedDec = NobitexDecimal.parse(rawBlocked) ?? 0
            let activeDec: Decimal
            if let rawActive = stringify(dict["activeBalance"]), let parsed = NobitexDecimal.parse(rawActive) {
                activeDec = parsed
            } else {
                activeDec = max(0, balDec - blockedDec)
            }
            let rial = stringify(dict["rialBalance"]).flatMap { raw in
                NobitexDecimal.parse(raw).map(NobitexDecimal.format) ?? raw
            }
            return NobitexWalletBalance(
                currency: currency,
                balance: NobitexDecimal.format(balDec),
                blocked: NobitexDecimal.format(blockedDec),
                active: NobitexDecimal.format(activeDec),
                rialBalance: rial
            )
        }

        var items: [NobitexWalletBalance] = []
        if let list = rawWallets as? [[String: Any]] {
            for dict in list {
                if let cur = dict["currency"] as? String,
                   let wallet = buildWallet(currency: cur, dict: dict) {
                    items.append(wallet)
                }
            }
        } else if let map = rawWallets as? [String: Any] {
            for (key, value) in map {
                if let dict = value as? [String: Any],
                   let wallet = buildWallet(currency: key, dict: dict) {
                    items.append(wallet)
                }
            }
        } else {
            throw NobitexError("فرمت فهرست کیف‌پول نوبیتکس ناشناخته است.")
        }

        return items.sorted { lhs, rhs in
            if lhs.currency == "USDT" { return true }
            if rhs.currency == "USDT" { return false }
            return lhs.currency < rhs.currency
        }
    }

    private func fetchMarkets() async throws -> [String: NobitexMarginMarket] {
        struct Reply: Decodable { let markets: [String: NobitexMarginMarket] }
        let data = try await request("/margin/markets/list", authenticated: false)
        return try JSONDecoder().decode(Reply.self, from: data).markets
    }

    private func fetchAllOrderbooks() async throws -> [String: NobitexOrderbook] {
        let data = try await request("/v3/orderbook/all", authenticated: false)
        return try JSONDecoder().decode([String: NobitexOrderbook].self, from: data)
    }

    private func fetchOptions() async throws -> NobitexOptionsData {
        struct Reply: Decodable { let nobitex: NobitexOptionsData }
        let data = try await request("/v2/options", authenticated: false)
        return try JSONDecoder().decode(Reply.self, from: data).nobitex
    }

    private func parsePrivateKey(_ raw: String) -> Curve25519.Signing.PrivateKey? {
        let base = raw.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let padded = base.count == 43 ? base + "=" : base
        guard let bytes = Data(base64Encoded: padded) else { return nil }
        return try? Curve25519.Signing.PrivateKey(rawRepresentation: bytes)
    }

    private func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
    }

    private func request(
        _ path: String,
        body: String = "",
        authenticated: Bool,
        secretOverride: String = ""
    ) async throws -> Data {
        guard let url = URL(string: "https://apiv2.nobitex.ir" + path) else {
            throw URLError(.badURL)
        }
        let session = URLSession(configuration: .ephemeral, delegate: redirectDelegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("TraderBot/Structura-1.0", forHTTPHeaderField: "User-Agent")
        let method = body.isEmpty ? "GET" : "POST"
        req.httpMethod = method
        if !body.isEmpty {
            req.httpBody = Data(body.utf8)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        if authenticated {
            guard let key = parsePrivateKey(secretOverride) else {
                throw URLError(.userAuthenticationRequired)
            }
            let timestamp = String(Int(Date().timeIntervalSince1970))
            let signature = try key.signature(for: Data((timestamp + method + path + body).utf8))
            req.setValue(base64URL(key.publicKey.rawRepresentation), forHTTPHeaderField: "Nobitex-Key")
            req.setValue(base64URL(signature), forHTTPHeaderField: "Nobitex-Signature")
            req.setValue(timestamp, forHTTPHeaderField: "Nobitex-Timestamp")
        }

        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 {
            throw URLError(.userAuthenticationRequired)
        }
        guard var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.badServerResponse)
        }
        let status = json.removeValue(forKey: "status") as? String
        guard code == 200, status == "ok" else {
            let detail = (json["detail"] as? String) ?? (json["message"] as? String) ?? (json["code"] as? String)
            if let detail, !detail.isEmpty {
                throw NobitexError("نوبیتکس (\(code)): \(detail)")
            }
            throw URLError(.badServerResponse)
        }
        return try JSONSerialization.data(withJSONObject: json)
    }
}
