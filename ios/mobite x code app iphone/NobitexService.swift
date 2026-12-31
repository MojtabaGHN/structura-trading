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

nonisolated private struct NobitexFlexInt: Decodable, Sendable {
    let value: Int?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intVal = try? container.decode(Int.self) {
            value = intVal
        } else if let strVal = try? container.decode(String.self) {
            value = Int(strVal.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            value = nil
        }
    }
}

nonisolated private struct NobitexFlexString: Decodable, Sendable {
    let value: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let strVal = try? container.decode(String.self) {
            value = strVal
        } else if let intVal = try? container.decode(Int.self) {
            value = String(intVal)
        } else if let dblVal = try? container.decode(Double.self) {
            value = String(dblVal)
        } else {
            value = nil
        }
    }
}

nonisolated enum NobitexExitReason: String, Codable, Sendable, Equatable {
    case takeProfit
    case stopLoss
    case combined
    case manual
    case liquidated
    case expired
    case unknown

    var title: String {
        switch self {
        case .takeProfit: "حد سود (TP)"
        case .stopLoss: "حد ضرر (SL)"
        case .combined: "ترکیبی (TP + SL)"
        case .manual: "خروج دستی"
        case .liquidated: "لیکویید شد"
        case .expired: "منقضی شد"
        case .unknown: "نامشخص"
        }
    }

    var shortTitle: String {
        switch self {
        case .takeProfit: "حد سود"
        case .stopLoss: "حد ضرر"
        case .combined: "ترکیبی"
        case .manual: "خروج دستی"
        case .liquidated: "لیکویید"
        case .expired: "منقضی"
        case .unknown: "نامشخص"
        }
    }
}

nonisolated struct NobitexLinkedOrder: Codable, Sendable, Equatable, Hashable, Identifiable {
    let id: Int
    let positionId: Int?
    let side: String?
    let execution: String?
    let status: String?
    let matchedAmount: String?
    let averagePrice: String?
    let price: String?
    let param1: String?
    let pairId: Int?
    let isManualClose: Bool?
    let isKnownExitLeg: Bool?

    init(
        id: Int,
        positionId: Int? = nil,
        side: String? = nil,
        execution: String? = nil,
        status: String? = nil,
        matchedAmount: String? = nil,
        averagePrice: String? = nil,
        price: String? = nil,
        param1: String? = nil,
        pairId: Int? = nil,
        isManualClose: Bool? = nil,
        isKnownExitLeg: Bool? = nil
    ) {
        self.id = id
        self.positionId = positionId
        self.side = side
        self.execution = execution
        self.status = status
        self.matchedAmount = matchedAmount
        self.averagePrice = averagePrice
        self.price = price
        self.param1 = param1
        self.pairId = pairId
        self.isManualClose = isManualClose
        self.isKnownExitLeg = isKnownExitLeg
    }

    private enum CodingKeys: String, CodingKey {
        case id, orderId, orderID
        case positionId, positionID
        case side, execution, status, matchedAmount, averagePrice, price, param1, pairId
        case isManualClose, isKnownExitLeg
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedID = (try? c.decodeIfPresent(NobitexFlexInt.self, forKey: .id)?.value)
            ?? (try? c.decodeIfPresent(NobitexFlexInt.self, forKey: .orderId)?.value)
            ?? (try? c.decodeIfPresent(NobitexFlexInt.self, forKey: .orderID)?.value)
        guard let decodedID else {
            throw DecodingError.keyNotFound(
                CodingKeys.id,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Missing linked order id")
            )
        }
        id = decodedID
        positionId = (try? c.decodeIfPresent(NobitexFlexInt.self, forKey: .positionId)?.value)
            ?? (try? c.decodeIfPresent(NobitexFlexInt.self, forKey: .positionID)?.value)
        side = try? c.decodeIfPresent(String.self, forKey: .side)
        execution = try? c.decodeIfPresent(String.self, forKey: .execution)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        matchedAmount = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .matchedAmount)?.value
        averagePrice = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .averagePrice)?.value
        price = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .price)?.value
        param1 = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .param1)?.value
        pairId = try? c.decodeIfPresent(NobitexFlexInt.self, forKey: .pairId)?.value
        isManualClose = try? c.decodeIfPresent(Bool.self, forKey: .isManualClose)
        isKnownExitLeg = try? c.decodeIfPresent(Bool.self, forKey: .isKnownExitLeg)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(positionId, forKey: .positionId)
        try c.encodeIfPresent(side, forKey: .side)
        try c.encodeIfPresent(execution, forKey: .execution)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(matchedAmount, forKey: .matchedAmount)
        try c.encodeIfPresent(averagePrice, forKey: .averagePrice)
        try c.encodeIfPresent(price, forKey: .price)
        try c.encodeIfPresent(param1, forKey: .param1)
        try c.encodeIfPresent(pairId, forKey: .pairId)
        try c.encodeIfPresent(isManualClose, forKey: .isManualClose)
        try c.encodeIfPresent(isKnownExitLeg, forKey: .isKnownExitLeg)
    }
}

nonisolated struct NobitexPositionExitAttribution: Codable, Sendable, Equatable {
    let positionID: Int
    let reason: NobitexExitReason
    let isVerifiedByID: Bool
    let linkedOrderIDs: [Int]
    let tpExecutedVolume: Double
    let slExecutedVolume: Double
    let manualExecutedVolume: Double
    let totalExecutedVolume: Double
    let weightedExitPrice: Double?
    let oppositeOCOCanceled: Bool
    let note: String?

    var hasLinkedDetails: Bool {
        !linkedOrderIDs.isEmpty || totalExecutedVolume > 0
    }
}

nonisolated struct NobitexPosition: Codable, Identifiable, Sendable, Hashable {
    let id: Int
    let srcCurrency, dstCurrency, side, status: String
    let leverage: String?
    let amount: String?
    let entryPrice: String?
    let markPrice: String?
    let unrealizedPNL: String?
    let unrealizedPNLPercent: String?
    let openedAt, closedAt, createdAt, exitPrice, PNL, PNLPercent: String?
    let delegatedAmount, totalAsset, collateral, liquidationPrice: String?
    let entryOrderId: Int?
    let closeOrderId: Int?
    let orders: [NobitexLinkedOrder]?

    private enum CodingKeys: String, CodingKey {
        case id, srcCurrency, dstCurrency, side, status, leverage, amount
        case entryPrice, markPrice, unrealizedPNL, unrealizedPNLPercent
        case openedAt, closedAt, createdAt, exitPrice, PNL, PNLPercent
        case delegatedAmount, totalAsset, collateral, liquidationPrice
        case entryOrderId, entryOrderID, closeOrderId, closeOrderID, orders
    }

    init(
        id: Int,
        srcCurrency: String,
        dstCurrency: String,
        side: String,
        status: String,
        leverage: String? = nil,
        amount: String? = nil,
        entryPrice: String? = nil,
        markPrice: String? = nil,
        unrealizedPNL: String? = nil,
        unrealizedPNLPercent: String? = nil,
        openedAt: String? = nil,
        closedAt: String? = nil,
        createdAt: String? = nil,
        exitPrice: String? = nil,
        PNL: String? = nil,
        PNLPercent: String? = nil,
        delegatedAmount: String? = nil,
        totalAsset: String? = nil,
        collateral: String? = nil,
        liquidationPrice: String? = nil,
        entryOrderId: Int? = nil,
        closeOrderId: Int? = nil,
        orders: [NobitexLinkedOrder]? = nil
    ) {
        self.id = id
        self.srcCurrency = srcCurrency
        self.dstCurrency = dstCurrency
        self.side = side
        self.status = status
        self.leverage = leverage
        self.amount = amount
        self.entryPrice = entryPrice
        self.markPrice = markPrice
        self.unrealizedPNL = unrealizedPNL
        self.unrealizedPNLPercent = unrealizedPNLPercent
        self.openedAt = openedAt
        self.closedAt = closedAt
        self.createdAt = createdAt
        self.exitPrice = exitPrice
        self.PNL = PNL
        self.PNLPercent = PNLPercent
        self.delegatedAmount = delegatedAmount
        self.totalAsset = totalAsset
        self.collateral = collateral
        self.liquidationPrice = liquidationPrice
        self.entryOrderId = entryOrderId
        self.closeOrderId = closeOrderId
        self.orders = orders
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        srcCurrency = try c.decode(String.self, forKey: .srcCurrency)
        dstCurrency = try c.decode(String.self, forKey: .dstCurrency)
        side = try c.decode(String.self, forKey: .side)
        status = try c.decode(String.self, forKey: .status)
        leverage = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .leverage)?.value
        amount = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .amount)?.value
        entryPrice = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .entryPrice)?.value
        markPrice = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .markPrice)?.value
        unrealizedPNL = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .unrealizedPNL)?.value
        unrealizedPNLPercent = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .unrealizedPNLPercent)?.value
        openedAt = try? c.decodeIfPresent(String.self, forKey: .openedAt)
        closedAt = try? c.decodeIfPresent(String.self, forKey: .closedAt)
        createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
        exitPrice = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .exitPrice)?.value
        PNL = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .PNL)?.value
        PNLPercent = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .PNLPercent)?.value
        delegatedAmount = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .delegatedAmount)?.value
        totalAsset = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .totalAsset)?.value
        collateral = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .collateral)?.value
        liquidationPrice = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .liquidationPrice)?.value
        entryOrderId = (try? c.decodeIfPresent(NobitexFlexInt.self, forKey: .entryOrderId)?.value)
            ?? (try? c.decodeIfPresent(NobitexFlexInt.self, forKey: .entryOrderID)?.value)
        closeOrderId = (try? c.decodeIfPresent(NobitexFlexInt.self, forKey: .closeOrderId)?.value)
            ?? (try? c.decodeIfPresent(NobitexFlexInt.self, forKey: .closeOrderID)?.value)
        orders = try? c.decodeIfPresent([NobitexLinkedOrder].self, forKey: .orders)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(srcCurrency, forKey: .srcCurrency)
        try c.encode(dstCurrency, forKey: .dstCurrency)
        try c.encode(side, forKey: .side)
        try c.encode(status, forKey: .status)
        try c.encodeIfPresent(leverage, forKey: .leverage)
        try c.encodeIfPresent(amount, forKey: .amount)
        try c.encodeIfPresent(entryPrice, forKey: .entryPrice)
        try c.encodeIfPresent(markPrice, forKey: .markPrice)
        try c.encodeIfPresent(unrealizedPNL, forKey: .unrealizedPNL)
        try c.encodeIfPresent(unrealizedPNLPercent, forKey: .unrealizedPNLPercent)
        try c.encodeIfPresent(openedAt, forKey: .openedAt)
        try c.encodeIfPresent(closedAt, forKey: .closedAt)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(exitPrice, forKey: .exitPrice)
        try c.encodeIfPresent(PNL, forKey: .PNL)
        try c.encodeIfPresent(PNLPercent, forKey: .PNLPercent)
        try c.encodeIfPresent(delegatedAmount, forKey: .delegatedAmount)
        try c.encodeIfPresent(totalAsset, forKey: .totalAsset)
        try c.encodeIfPresent(collateral, forKey: .collateral)
        try c.encodeIfPresent(liquidationPrice, forKey: .liquidationPrice)
        try c.encodeIfPresent(entryOrderId, forKey: .entryOrderId)
        try c.encodeIfPresent(closeOrderId, forKey: .closeOrderId)
        try c.encodeIfPresent(orders, forKey: .orders)
    }

    var market: String { srcCurrency.uppercased() + "/" + dstCurrency.uppercased() }
    var direction: String { side.lowercased() == "buy" ? "خرید" : "فروش" }
    var state: String {
        switch status.lowercased() {
        case "open": "باز"
        case "closed": "تسویه شد"
        case "liquidated": "لیکویید شد"
        case "expired": "منقضی شد"
        default: status
        }
    }

    func report(closed: Bool, attribution: NobitexPositionExitAttribution? = nil) -> String {
        let unit = dstCurrency.uppercased()
        let rawRes = closed ? PNL : unrealizedPNL
        let rawPct = closed ? PNLPercent : unrealizedPNLPercent
        let resFormatted = rawRes.flatMap(NobitexDecimal.parse).map(NobitexDecimal.format) ?? (rawRes ?? "—")
        let pctFormatted = rawPct.flatMap(NobitexDecimal.parse).map { NobitexDecimal.format($0) + "%" }
        let pnlLine: String = if let pctFormatted {
            "سود و زیان \(closed ? "قطعی" : "شناور") \(resFormatted) \(unit) (\(pctFormatted))"
        } else {
            "سود و زیان \(closed ? "قطعی" : "شناور") \(resFormatted) \(unit)"
        }
        let entryStr = entryPrice.flatMap(NobitexDecimal.parse).map(NobitexDecimal.format) ?? (entryPrice ?? "—")
        let priceStr = (closed ? exitPrice : markPrice).flatMap(NobitexDecimal.parse).map(NobitexDecimal.format)
            ?? ((closed ? exitPrice : markPrice) ?? "—")
        let size = amount.flatMap(NobitexDecimal.parse).map { "حجم " + NobitexDecimal.format($0) }
            ?? delegatedAmount.flatMap(NobitexDecimal.parse).map { "وکالت " + NobitexDecimal.format($0) }
            ?? "حجم نامشخص"

        if closed {
            let attr = attribution ?? NobitexExitResolver.resolvePositionExit(position: self, linkedOrders: [])
            var reasonLine = "علت خروج: \(attr.reason.title) • \(size)"
            if attr.isVerifiedByID && attr.totalExecutedVolume > 0 && attr.reason != .liquidated && attr.reason != .expired {
                let volText = NobitexExitResolver.formatVolume(attr.totalExecutedVolume)
                if attr.reason == .combined {
                    let tpText = NobitexExitResolver.formatVolume(attr.tpExecutedVolume)
                    let slText = NobitexExitResolver.formatVolume(attr.slExecutedVolume)
                    reasonLine += " • حجم خروج \(volText) (TP \(tpText) + SL \(slText))"
                } else {
                    reasonLine += " • حجم خروج \(volText)"
                }
            }
            return "نوبیتکس واقعی • \(market) • \(direction) • \(state) #\(id)\n\(reasonLine)\nورود \(entryStr) • خروج \(priceStr)\n\(pnlLine)"
        } else {
            let liqSuffix = liquidationPrice.flatMap(NobitexDecimal.parse).map { " • لیکویید " + NobitexDecimal.format($0) } ?? ""
            return "نوبیتکس واقعی • \(market) • \(direction) • \(state) #\(id) • \(size)\nورود \(entryStr) • مارک \(priceStr)\(liqSuffix)\n\(pnlLine)"
        }
    }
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

nonisolated struct NobitexPositionStatus: Decodable, Sendable { let position: NobitexPosition }

nonisolated struct NobitexOrderStatus: Decodable, Sendable {
    struct Exit: Decodable, Sendable, Equatable {
        let status: String?
        let orderId: Int?
        let execution: String?
        let matchedAmount: String?
        let averagePrice: String?
        let param1: String?
        let price: String?
        let pairId: Int?

        init(
            status: String?,
            orderId: Int? = nil,
            execution: String? = nil,
            matchedAmount: String? = nil,
            averagePrice: String? = nil,
            param1: String? = nil,
            price: String? = nil,
            pairId: Int? = nil
        ) {
            self.status = status
            self.orderId = orderId
            self.execution = execution
            self.matchedAmount = matchedAmount
            self.averagePrice = averagePrice
            self.param1 = param1
            self.price = price
            self.pairId = pairId
        }
    }

    struct Order: Decodable, Sendable, Equatable {
        let id: Int
        let status, execution, matchedAmount, averagePrice: String?
        let pairId: Int?
        let param1, price: String?
        let unmatchedAmount, side: String?
        let positionId, positionID: Int?
        let partial: Bool?
        let exitOrders: [Exit]?

        private enum CodingKeys: String, CodingKey {
            case id, status, execution, matchedAmount, averagePrice
            case pairId, param1, price, unmatchedAmount, side
            case positionId, positionID, partial, exitOrders
        }

        init(
            id: Int,
            status: String? = nil,
            execution: String? = nil,
            matchedAmount: String? = nil,
            averagePrice: String? = nil,
            pairId: Int? = nil,
            param1: String? = nil,
            price: String? = nil,
            unmatchedAmount: String? = nil,
            side: String? = nil,
            positionId: Int? = nil,
            positionID: Int? = nil,
            partial: Bool? = nil,
            exitOrders: [Exit]? = nil
        ) {
            self.id = id
            self.status = status
            self.execution = execution
            self.matchedAmount = matchedAmount
            self.averagePrice = averagePrice
            self.pairId = pairId
            self.param1 = param1
            self.price = price
            self.unmatchedAmount = unmatchedAmount
            self.side = side
            self.positionId = positionId
            self.positionID = positionID
            self.partial = partial
            self.exitOrders = exitOrders
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(Int.self, forKey: .id)
            status = try? c.decodeIfPresent(String.self, forKey: .status)
            execution = try? c.decodeIfPresent(String.self, forKey: .execution)
            matchedAmount = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .matchedAmount)?.value
            averagePrice = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .averagePrice)?.value
            pairId = try? c.decodeIfPresent(NobitexFlexInt.self, forKey: .pairId)?.value
            param1 = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .param1)?.value
            price = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .price)?.value
            unmatchedAmount = try? c.decodeIfPresent(NobitexFlexString.self, forKey: .unmatchedAmount)?.value
            side = try? c.decodeIfPresent(String.self, forKey: .side)
            positionId = try? c.decodeIfPresent(NobitexFlexInt.self, forKey: .positionId)?.value
            positionID = try? c.decodeIfPresent(NobitexFlexInt.self, forKey: .positionID)?.value
            partial = try? c.decodeIfPresent(Bool.self, forKey: .partial)
            exitOrders = try? c.decodeIfPresent([Exit].self, forKey: .exitOrders)
        }

        var effectivePositionID: Int? { positionId ?? positionID }

        // A trigger is not a fill. Only a completed, non-zero linked exit leg can establish TP/SL on that leg.
        var confirmedExit: String? {
            guard status == "Done", let matchedAmount, let volume = Double(matchedAmount), volume > 0 else { return nil }
            if execution == "StopLimit" || execution == "StopMarket" || (Double(param1 ?? "") ?? 0) > 0 {
                return "حد ضرر اجرا شد"
            }
            return execution == "Limit" ? "حد سود اجرا شد" : nil
        }

        func asLinkedOrder(isKnownExitLeg: Bool) -> NobitexLinkedOrder {
            NobitexLinkedOrder(
                id: id,
                positionId: effectivePositionID,
                side: side,
                execution: execution,
                status: status,
                matchedAmount: matchedAmount,
                averagePrice: averagePrice,
                price: price,
                param1: param1,
                pairId: pairId,
                isManualClose: nil,
                isKnownExitLeg: isKnownExitLeg
            )
        }
    }
    let order: Order
}

nonisolated struct NobitexOrderResolution: Codable, Sendable, Equatable {
    enum Stage: String, Codable, Sendable, Equatable {
        case entryPending
        case entryCanceled
        case entryFilledNoExits
        case exitsFailed
        case exitsArmedPending
        case exitsPartial
        case exitsCompletedTP
        case exitsCompletedSL
        case exitsCompletedCombined
        case exitsCanceled
    }

    let stage: Stage
    let reason: NobitexExitReason?
    let entryMatchedVolume: Double
    let tpExecutedVolume: Double
    let slExecutedVolume: Double
    let otherExecutedVolume: Double
    let totalExitVolume: Double
    let weightedExitPrice: Double?
    let oppositeOCOCanceled: Bool
    let isFullExit: Bool
    let shouldStopPolling: Bool
    let displayText: String
    let badgeText: String

    var alertKeySuffix: String? {
        switch stage {
        case .exitsCompletedTP: "tp"
        case .exitsCompletedSL: "sl"
        case .exitsCompletedCombined: "combined"
        case .exitsFailed: "failed"
        case .exitsCanceled: "canceled"
        default: nil
        }
    }
}

nonisolated enum NobitexExitResolver {
    static func formatVolume(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        return NobitexDecimal.format(Decimal(value))
    }

    static func classifyExitLeg(
        execution: String?,
        param1: String?,
        pairId: Int?,
        isManualClose: Bool?,
        isKnownExitLeg: Bool?
    ) -> NobitexExitReason {
        let exec = (execution ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if isManualClose == true && isKnownExitLeg != true && pairId == nil {
            return .manual
        }
        if exec == "StopLimit" || exec == "StopMarket" || (Double(param1 ?? "") ?? 0) > 0 {
            return .stopLoss
        }
        if exec == "Market" {
            return .manual
        }
        if exec == "Limit" {
            if isKnownExitLeg == true || pairId != nil {
                return .takeProfit
            }
            if isManualClose == true {
                return .manual
            }
            return .unknown
        }
        return .unknown
    }

    static func resolveOrderOutcome(
        entry: NobitexOrderStatus.Order,
        children: [NobitexOrderStatus.Order],
        expectsExits: Bool
    ) -> NobitexOrderResolution {
        var uniqueChildren: [NobitexOrderStatus.Order] = []
        var seenIDs: Set<Int> = [entry.id]
        for child in children where !seenIDs.contains(child.id) {
            seenIDs.insert(child.id)
            uniqueChildren.append(child)
        }

        let entryMatched = max(0, Double(entry.matchedAmount ?? "") ?? 0)
        let entryStatus = (entry.status ?? "").lowercased()
        let entryTerminal = entryStatus == "done" || entryStatus == "canceled"
        let amountDisplay = entry.matchedAmount.flatMap(NobitexDecimal.parse).map(NobitexDecimal.format)
            ?? (entry.matchedAmount ?? "—")
        let avgEntryDisplay = entry.averagePrice.flatMap(NobitexDecimal.parse).map(NobitexDecimal.format)
            ?? (entry.averagePrice ?? "—")
        let info = "حجم اجراشده \(amountDisplay) • میانگین \(avgEntryDisplay)"

        let inlineExits = entry.exitOrders ?? []
        let hasFailedExit = inlineExits.contains { ($0.status ?? "").lowercased() == "failed" }

        var tpVol = 0.0
        var slVol = 0.0
        var otherVol = 0.0
        var priceWeightedSum = 0.0
        var priceWeightVol = 0.0
        var activeExitCount = 0
        var canceledZeroCount = 0
        var hasPartialActiveExit = false

        for child in uniqueChildren {
            let childStatus = (child.status ?? "").lowercased()
            let vol = max(0, Double(child.matchedAmount ?? "") ?? 0)
            let isStillOpen = childStatus == "active" || childStatus == "inactive" || childStatus == "new"

            if vol <= 0 {
                if isStillOpen { activeExitCount += 1 }
                else if childStatus == "canceled" { canceledZeroCount += 1 }
                continue
            }

            if isStillOpen { hasPartialActiveExit = true }

            let legKind = classifyExitLeg(
                execution: child.execution,
                param1: child.param1,
                pairId: child.pairId,
                isManualClose: nil,
                isKnownExitLeg: true
            )
            switch legKind {
            case .takeProfit: tpVol += vol
            case .stopLoss: slVol += vol
            default: otherVol += vol
            }

            if let px = (Double(child.averagePrice ?? "") ?? Double(child.price ?? "")), px.isFinite, px > 0 {
                priceWeightedSum += px * vol
                priceWeightVol += vol
            }
        }

        let totalExitVol = tpVol + slVol + otherVol
        let weightedExitPrice: Double? = priceWeightVol > 0 ? (priceWeightedSum / priceWeightVol) : nil
        let tol = max(1e-9, entryMatched * 1e-6)
        let exitCoversEntry = entryMatched > 0 && (totalExitVol + tol >= entryMatched)

        if entryStatus == "canceled" && entryMatched <= 0 {
            return NobitexOrderResolution(
                stage: .entryCanceled,
                reason: nil,
                entryMatchedVolume: 0,
                tpExecutedVolume: 0,
                slExecutedVolume: 0,
                otherExecutedVolume: 0,
                totalExitVolume: 0,
                weightedExitPrice: nil,
                oppositeOCOCanceled: false,
                isFullExit: true,
                shouldStopPolling: true,
                displayText: "✓ سفارش ورود لغو شد",
                badgeText: "لغو شد"
            )
        }

        if hasFailedExit && totalExitVol <= 0 {
            return NobitexOrderResolution(
                stage: .exitsFailed,
                reason: nil,
                entryMatchedVolume: entryMatched,
                tpExecutedVolume: 0,
                slExecutedVolume: 0,
                otherExecutedVolume: 0,
                totalExitVolume: 0,
                weightedExitPrice: nil,
                oppositeOCOCanceled: false,
                isFullExit: false,
                shouldStopPolling: entryTerminal,
                displayText: "ثبت حد سود/ضرر ناموفق • \(info)",
                badgeText: "ثبت حد ناموفق"
            )
        }

        if totalExitVol > 0 {
            let reason: NobitexExitReason
            if (tpVol > 0 && slVol > 0) || (otherVol > 0 && (tpVol > 0 || slVol > 0)) {
                reason = .combined
            } else if tpVol > 0 {
                reason = .takeProfit
            } else if slVol > 0 {
                reason = .stopLoss
            } else {
                reason = .manual
            }

            let exitPriceText = weightedExitPrice.map(formatVolume) ?? "—"
            let exitVolText = formatVolume(totalExitVol)
            let entryVolText = formatVolume(entryMatched)
            let oppositeCanceled = (reason == .takeProfit || reason == .stopLoss)
                && canceledZeroCount > 0
                && exitCoversEntry
                && !hasPartialActiveExit
                && activeExitCount == 0

            let full = entryTerminal && exitCoversEntry && !hasPartialActiveExit && activeExitCount == 0
            let stopPolling = entryTerminal && (full || (!uniqueChildren.isEmpty && !hasPartialActiveExit && activeExitCount == 0))

            if full {
                switch reason {
                case .combined:
                    let text = "✓ خروج ترکیبی (TP \(formatVolume(tpVol)) + SL \(formatVolume(slVol))) • حجم خروج \(exitVolText) از \(entryVolText) • میانگین خروج \(exitPriceText) • \(info)"
                    return NobitexOrderResolution(
                        stage: .exitsCompletedCombined,
                        reason: .combined,
                        entryMatchedVolume: entryMatched,
                        tpExecutedVolume: tpVol,
                        slExecutedVolume: slVol,
                        otherExecutedVolume: otherVol,
                        totalExitVolume: totalExitVol,
                        weightedExitPrice: weightedExitPrice,
                        oppositeOCOCanceled: false,
                        isFullExit: true,
                        shouldStopPolling: true,
                        displayText: text,
                        badgeText: "خروج ترکیبی"
                    )
                case .takeProfit:
                    let cancelNote = oppositeCanceled ? " • سفارش مقابل لغو شد" : ""
                    let text = "✓ حد سود اجرا شد • خروج \(exitPriceText) • حجم خروج \(exitVolText)\(cancelNote) • \(info)"
                    return NobitexOrderResolution(
                        stage: .exitsCompletedTP,
                        reason: .takeProfit,
                        entryMatchedVolume: entryMatched,
                        tpExecutedVolume: tpVol,
                        slExecutedVolume: slVol,
                        otherExecutedVolume: otherVol,
                        totalExitVolume: totalExitVol,
                        weightedExitPrice: weightedExitPrice,
                        oppositeOCOCanceled: oppositeCanceled,
                        isFullExit: true,
                        shouldStopPolling: true,
                        displayText: text,
                        badgeText: "حد سود (TP)"
                    )
                case .stopLoss:
                    let cancelNote = oppositeCanceled ? " • سفارش مقابل لغو شد" : ""
                    let text = "✓ حد ضرر اجرا شد • خروج \(exitPriceText) • حجم خروج \(exitVolText)\(cancelNote) • \(info)"
                    return NobitexOrderResolution(
                        stage: .exitsCompletedSL,
                        reason: .stopLoss,
                        entryMatchedVolume: entryMatched,
                        tpExecutedVolume: tpVol,
                        slExecutedVolume: slVol,
                        otherExecutedVolume: otherVol,
                        totalExitVolume: totalExitVol,
                        weightedExitPrice: weightedExitPrice,
                        oppositeOCOCanceled: oppositeCanceled,
                        isFullExit: true,
                        shouldStopPolling: true,
                        displayText: text,
                        badgeText: "حد ضرر (SL)"
                    )
                default:
                    let text = "✓ خروج اجرا شد • خروج \(exitPriceText) • حجم خروج \(exitVolText) • \(info)"
                    return NobitexOrderResolution(
                        stage: .exitsCompletedCombined,
                        reason: reason,
                        entryMatchedVolume: entryMatched,
                        tpExecutedVolume: tpVol,
                        slExecutedVolume: slVol,
                        otherExecutedVolume: otherVol,
                        totalExitVolume: totalExitVol,
                        weightedExitPrice: weightedExitPrice,
                        oppositeOCOCanceled: false,
                        isFullExit: true,
                        shouldStopPolling: true,
                        displayText: text,
                        badgeText: reason.shortTitle
                    )
                }
            } else {
                let kindLabel: String = switch reason {
                case .combined: "خروج ترکیبی جزئی (TP \(formatVolume(tpVol)) + SL \(formatVolume(slVol)))"
                case .takeProfit: "خروج جزئی حد سود"
                case .stopLoss: "خروج جزئی حد ضرر"
                default: "خروج جزئی"
                }
                let text = "\(kindLabel) • حجم خروج \(exitVolText) از \(entryVolText) • میانگین \(exitPriceText) • \(info)"
                return NobitexOrderResolution(
                    stage: .exitsPartial,
                    reason: reason,
                    entryMatchedVolume: entryMatched,
                    tpExecutedVolume: tpVol,
                    slExecutedVolume: slVol,
                    otherExecutedVolume: otherVol,
                    totalExitVolume: totalExitVol,
                    weightedExitPrice: weightedExitPrice,
                    oppositeOCOCanceled: false,
                    isFullExit: false,
                    shouldStopPolling: stopPolling,
                    displayText: text,
                    badgeText: "خروج جزئی"
                )
            }
        }

        if !uniqueChildren.isEmpty {
            if activeExitCount > 0 {
                return NobitexOrderResolution(
                    stage: .exitsArmedPending,
                    reason: nil,
                    entryMatchedVolume: entryMatched,
                    tpExecutedVolume: 0,
                    slExecutedVolume: 0,
                    otherExecutedVolume: 0,
                    totalExitVolume: 0,
                    weightedExitPrice: nil,
                    oppositeOCOCanceled: false,
                    isFullExit: false,
                    shouldStopPolling: false,
                    displayText: "شرط خروج فعال و در انتظار اجرا (هنوز معامله نشده) • \(info)",
                    badgeText: "در انتظار خروج"
                )
            }
            if uniqueChildren.allSatisfy({ ($0.status ?? "").lowercased() == "canceled" }) {
                return NobitexOrderResolution(
                    stage: .exitsCanceled,
                    reason: nil,
                    entryMatchedVolume: entryMatched,
                    tpExecutedVolume: 0,
                    slExecutedVolume: 0,
                    otherExecutedVolume: 0,
                    totalExitVolume: 0,
                    weightedExitPrice: nil,
                    oppositeOCOCanceled: false,
                    isFullExit: false,
                    shouldStopPolling: entryTerminal,
                    displayText: "سفارش‌های خروج بدون اجرا لغو شدند • \(info)",
                    badgeText: "خروج لغو شد"
                )
            }
            return NobitexOrderResolution(
                stage: .exitsArmedPending,
                reason: nil,
                entryMatchedVolume: entryMatched,
                tpExecutedVolume: 0,
                slExecutedVolume: 0,
                otherExecutedVolume: 0,
                totalExitVolume: 0,
                weightedExitPrice: nil,
                oppositeOCOCanceled: false,
                isFullExit: false,
                shouldStopPolling: false,
                displayText: "در انتظار اجرای خروج • \(info)",
                badgeText: "در انتظار خروج"
            )
        }

        if entryStatus == "done" && !expectsExits && inlineExits.isEmpty {
            return NobitexOrderResolution(
                stage: .entryFilledNoExits,
                reason: nil,
                entryMatchedVolume: entryMatched,
                tpExecutedVolume: 0,
                slExecutedVolume: 0,
                otherExecutedVolume: 0,
                totalExitVolume: 0,
                weightedExitPrice: nil,
                oppositeOCOCanceled: false,
                isFullExit: true,
                shouldStopPolling: true,
                displayText: "✓ ورود اجرا شد (بدون حد سود/ضرر) • \(info)",
                badgeText: "ورود انجام شد"
            )
        }

        if entryStatus == "done" && expectsExits {
            return NobitexOrderResolution(
                stage: .exitsArmedPending,
                reason: nil,
                entryMatchedVolume: entryMatched,
                tpExecutedVolume: 0,
                slExecutedVolume: 0,
                otherExecutedVolume: 0,
                totalExitVolume: 0,
                weightedExitPrice: nil,
                oppositeOCOCanceled: false,
                isFullExit: false,
                shouldStopPolling: false,
                displayText: "ورود انجام شده • اجرای حدها تأیید نشده • \(info)",
                badgeText: "حدها در انتظار"
            )
        }

        return NobitexOrderResolution(
            stage: .entryPending,
            reason: nil,
            entryMatchedVolume: entryMatched,
            tpExecutedVolume: 0,
            slExecutedVolume: 0,
            otherExecutedVolume: 0,
            totalExitVolume: 0,
            weightedExitPrice: nil,
            oppositeOCOCanceled: false,
            isFullExit: false,
            shouldStopPolling: false,
            displayText: "سفارش \(entry.status ?? "—") • \(info)",
            badgeText: "در حال بررسی"
        )
    }

    static func resolvePositionExit(
        position: NobitexPosition,
        linkedOrders: [NobitexLinkedOrder]
    ) -> NobitexPositionExitAttribution {
        let statusLower = position.status.lowercased()
        if statusLower == "liquidated" {
            return NobitexPositionExitAttribution(
                positionID: position.id,
                reason: .liquidated,
                isVerifiedByID: true,
                linkedOrderIDs: [],
                tpExecutedVolume: 0,
                slExecutedVolume: 0,
                manualExecutedVolume: 0,
                totalExecutedVolume: 0,
                weightedExitPrice: Double(position.exitPrice ?? ""),
                oppositeOCOCanceled: false,
                note: "بر اساس وضعیت رسمی نوبیتکس (Liquidated)"
            )
        }
        if statusLower == "expired" {
            return NobitexPositionExitAttribution(
                positionID: position.id,
                reason: .expired,
                isVerifiedByID: true,
                linkedOrderIDs: [],
                tpExecutedVolume: 0,
                slExecutedVolume: 0,
                manualExecutedVolume: 0,
                totalExecutedVolume: 0,
                weightedExitPrice: Double(position.exitPrice ?? ""),
                oppositeOCOCanceled: false,
                note: "بر اساس وضعیت رسمی نوبیتکس (Expired)"
            )
        }
        guard statusLower == "closed" else {
            return NobitexPositionExitAttribution(
                positionID: position.id,
                reason: .unknown,
                isVerifiedByID: false,
                linkedOrderIDs: [],
                tpExecutedVolume: 0,
                slExecutedVolume: 0,
                manualExecutedVolume: 0,
                totalExecutedVolume: 0,
                weightedExitPrice: nil,
                oppositeOCOCanceled: false,
                note: nil
            )
        }

        // Strict non-inference rule: accept ONLY orders explicitly bound to this position ID.
        var candidatesByID: [Int: NobitexLinkedOrder] = [:]
        for order in (position.orders ?? []) {
            if let explicitPos = order.positionId, explicitPos != position.id { continue }
            candidatesByID[order.id] = order
        }
        for order in linkedOrders {
            let matchesPositionID = order.positionId == position.id
            let matchesCloseOrderID = position.closeOrderId != nil && position.closeOrderId == order.id
            let listedOnPosition = position.orders?.contains(where: { $0.id == order.id }) ?? false
            guard matchesPositionID || matchesCloseOrderID || listedOnPosition else { continue }
            candidatesByID[order.id] = order
        }

        let closeOrders = candidatesByID.values.filter { order in
            if let entryID = position.entryOrderId, order.id == entryID { return false }
            if let s = order.side?.lowercased(), s == "open" { return false }
            return true
        }
        .sorted { $0.id < $1.id }

        var tpVol = 0.0
        var slVol = 0.0
        var manualVol = 0.0
        var unattributedVol = 0.0
        var priceWeightedSum = 0.0
        var priceWeightVol = 0.0
        var executedIDs: [Int] = []
        var canceledZeroCount = 0

        for order in closeOrders {
            let vol = max(0, Double(order.matchedAmount ?? "") ?? 0)
            let st = (order.status ?? "").lowercased()
            if vol <= 0 {
                if st == "canceled" { canceledZeroCount += 1 }
                continue
            }
            executedIDs.append(order.id)
            let isManual = order.isManualClose == true || (position.closeOrderId != nil && position.closeOrderId == order.id)
            let kind = classifyExitLeg(
                execution: order.execution,
                param1: order.param1,
                pairId: order.pairId,
                isManualClose: isManual,
                isKnownExitLeg: order.isKnownExitLeg
            )
            switch kind {
            case .takeProfit: tpVol += vol
            case .stopLoss: slVol += vol
            case .manual: manualVol += vol
            default: unattributedVol += vol
            }
            if let px = (Double(order.averagePrice ?? "") ?? Double(order.price ?? "")), px.isFinite, px > 0 {
                priceWeightedSum += px * vol
                priceWeightVol += vol
            }
        }

        let totalExec = tpVol + slVol + manualVol + unattributedVol
        guard totalExec > 0 else {
            return NobitexPositionExitAttribution(
                positionID: position.id,
                reason: .unknown,
                isVerifiedByID: false,
                linkedOrderIDs: [],
                tpExecutedVolume: 0,
                slExecutedVolume: 0,
                manualExecutedVolume: 0,
                totalExecutedVolume: 0,
                weightedExitPrice: Double(position.exitPrice ?? ""),
                oppositeOCOCanceled: false,
                note: "پیوند شناسه‌دار بین موقعیت و سفارش خروج در پاسخ نوبیتکس نیست."
            )
        }

        let positionSize = max(0, Double(position.amount ?? "") ?? 0)
        let tol = max(1e-9, positionSize * 1e-6)
        let hasUnprovenRemainder = positionSize > 0 && (totalExec + tol < positionSize)
        let weightedPrice = priceWeightVol > 0 ? (priceWeightedSum / priceWeightVol) : Double(position.exitPrice ?? "")

        if hasUnprovenRemainder || unattributedVol > 0 {
            let note = "فقط \(formatVolume(totalExec)) از \(formatVolume(positionSize > 0 ? positionSize : totalExec)) با شناسه معتبر تطبیق یافت؛ علت کل تسویه قطعی نیست."
            return NobitexPositionExitAttribution(
                positionID: position.id,
                reason: .unknown,
                isVerifiedByID: false,
                linkedOrderIDs: executedIDs,
                tpExecutedVolume: tpVol,
                slExecutedVolume: slVol,
                manualExecutedVolume: manualVol,
                totalExecutedVolume: totalExec,
                weightedExitPrice: weightedPrice,
                oppositeOCOCanceled: false,
                note: note
            )
        }

        let reason: NobitexExitReason
        let nonZeroKinds = [tpVol > 0, slVol > 0, manualVol > 0].filter { $0 }.count
        if nonZeroKinds > 1 {
            reason = .combined
        } else if tpVol > 0 {
            reason = .takeProfit
        } else if slVol > 0 {
            reason = .stopLoss
        } else if manualVol > 0 {
            reason = .manual
        } else {
            reason = .unknown
        }

        let oppositeCanceled = (reason == .takeProfit || reason == .stopLoss) && canceledZeroCount > 0
        return NobitexPositionExitAttribution(
            positionID: position.id,
            reason: reason,
            isVerifiedByID: reason != .unknown,
            linkedOrderIDs: executedIDs,
            tpExecutedVolume: tpVol,
            slExecutedVolume: slVol,
            manualExecutedVolume: manualVol,
            totalExecutedVolume: totalExec,
            weightedExitPrice: weightedPrice,
            oppositeOCOCanceled: oppositeCanceled,
            note: oppositeCanceled ? "سفارش مقابل در جفت OCO لغو شد." : nil
        )
    }
}

struct NobitexOrderReceipt: Identifiable, Sendable, Codable {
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

    private(set) var settled: [NobitexPosition] = []
    private(set) var moreSettled = false
    private(set) var journalError = ""
    private(set) var journalTime: Date?
    private(set) var orderUpdates: [String: String] = [:]
    private(set) var orderResolutions: [String: NobitexOrderResolution] = [:]
    private(set) var positionLinkedOrders: [String: [NobitexLinkedOrder]] = [:]
    private(set) var hiddenPositionIDs: Set<Int> = []
    private var journalBusy = false
    private var listCalls: [Date] = []
    private var nextOrder = 0
    private var journalKey: String {
        guard let key = parsePrivateKey(secretSeed) else { return "" }
        return "venue." + SHA256.hash(data: key.publicKey.rawRepresentation).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    var hiddenPositionsCount: Int { hiddenPositionIDs.count }

    func hidePosition(id: Int) {
        guard !journalKey.isEmpty else { return }
        hiddenPositionIDs.insert(id)
        UserDefaults.standard.set(Array(hiddenPositionIDs).sorted(), forKey: journalKey + ".hiddenPositions.v1")
        positions.removeAll { $0.id == id }
        settled.removeAll { $0.id == id }
        persistPositionCaches(key: journalKey, saveSettled: true)
    }

    func restoreHiddenPositions() async {
        guard !journalKey.isEmpty else { return }
        hiddenPositionIDs.removeAll()
        UserDefaults.standard.removeObject(forKey: journalKey + ".hiddenPositions.v1")
        await refresh()
        await updateJournal()
    }

    func deleteReceipt(id: String) {
        guard let removed = receipts.first(where: { $0.id == id }) else { return }
        receipts.removeAll { $0.id == id }
        guard !journalKey.isEmpty else { return }
        let defaults = UserDefaults.standard
        defaults.set(try? JSONEncoder().encode(receipts), forKey: journalKey + ".orders")
        if !receipts.contains(where: { $0.orderID == removed.orderID }) {
            orderUpdates.removeValue(forKey: removed.orderID)
            orderResolutions.removeValue(forKey: removed.orderID)
            defaults.set(orderUpdates, forKey: journalKey + ".updates")
            if let encodedRes = try? JSONEncoder().encode(orderResolutions) {
                defaults.set(encodedRes, forKey: journalKey + ".resolutions.v1")
            }
        }
    }

    func resolution(for orderID: String) -> NobitexOrderResolution? {
        orderResolutions[orderID]
    }

    func exitAttribution(for position: NobitexPosition) -> NobitexPositionExitAttribution {
        NobitexExitResolver.resolvePositionExit(
            position: position,
            linkedOrders: positionLinkedOrders[String(position.id)] ?? []
        )
    }

    private func restoreReceipts() {
        receipts = []
        settled = []
        positions = []
        orderUpdates = [:]
        orderResolutions = [:]
        positionLinkedOrders = [:]
        hiddenPositionIDs = []
        journalTime = nil
        journalError = ""
        guard !journalKey.isEmpty else { return }
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: journalKey + ".orders") {
            receipts = (try? JSONDecoder().decode([NobitexOrderReceipt].self, from: data)) ?? []
        }
        orderUpdates = defaults.dictionary(forKey: journalKey + ".updates") as? [String: String] ?? [:]
        if let data = defaults.data(forKey: journalKey + ".resolutions.v1") {
            orderResolutions = (try? JSONDecoder().decode([String: NobitexOrderResolution].self, from: data)) ?? [:]
        }
        if let data = defaults.data(forKey: journalKey + ".positionLinks.v1") {
            positionLinkedOrders = (try? JSONDecoder().decode([String: [NobitexLinkedOrder]].self, from: data)) ?? [:]
        }
        let hidden = defaults.array(forKey: journalKey + ".hiddenPositions.v1") as? [Int] ?? []
        hiddenPositionIDs = Set(hidden)
        if let data = defaults.data(forKey: journalKey + ".positions.v1") {
            let cached = (try? JSONDecoder().decode([NobitexPosition].self, from: data)) ?? []
            positions = cached.filter { !hiddenPositionIDs.contains($0.id) }
        }
        if let data = defaults.data(forKey: journalKey + ".settled.v1") {
            let cached = (try? JSONDecoder().decode([NobitexPosition].self, from: data)) ?? []
            settled = cached.filter { !hiddenPositionIDs.contains($0.id) }
        }
        journalTime = defaults.object(forKey: journalKey + ".journalTime.v1") as? Date
    }

    private func persistPositionCaches(key: String, saveSettled: Bool) {
        guard !key.isEmpty else { return }
        let defaults = UserDefaults.standard
        if let encodedPositions = try? JSONEncoder().encode(positions) {
            defaults.set(encodedPositions, forKey: key + ".positions.v1")
        }
        if saveSettled {
            if let encodedSettled = try? JSONEncoder().encode(settled) {
                defaults.set(encodedSettled, forKey: key + ".settled.v1")
            }
            if let journalTime {
                defaults.set(journalTime, forKey: key + ".journalTime.v1")
            }
        }
    }

    private func positionPage(_ status: String, secret: String) async throws -> NobitexPositionsReply {
        listCalls.removeAll { Date().timeIntervalSince($0) >= 601 }
        guard listCalls.count < 29 else { throw NobitexError("محدودیت استعلام نوبیتکس؛ کمی صبر کنید.") }
        listCalls.append(Date())
        let data = try await request("/positions/list?status=\(status)", authenticated: true, secretOverride: secret)
        return try JSONDecoder().decode(NobitexPositionsReply.self, from: data)
    }

    func watchJournal() async {
        while authenticated && !Task.isCancelled {
            await updateJournal()
            do { try await Task.sleep(for: .seconds(55)) } catch { return }
        }
    }

    func updateJournal() async {
        guard authenticated, !journalBusy, !journalKey.isEmpty else { return }
        journalBusy = true
        defer { journalBusy = false }
        let key = journalKey, secret = secretSeed
        let defaults = UserDefaults.standard

        var newlyActiveForAlerts: [NobitexPosition] = []
        var newlySettledForAlerts: [NobitexPosition] = []
        var fetchedPositionsOK = false

        do {
            let active = try await positionPage("active", secret: secret)
            guard key == journalKey, !Task.isCancelled else { return }
            let hidden = hiddenPositionIDs
            positions = active.positions.filter { !hidden.contains($0.id) }
            hasMorePositions = active.hasNext == true
            positionsError = ""
            let past = try await positionPage("past", secret: secret)
            guard key == journalKey, !Task.isCancelled else { return }
            var history = past.positions
            let since = defaults.object(forKey: key + ".since") as? Date
            let prior = defaults.array(forKey: key + ".active") as? [Int]
            let missing = Set(prior ?? []).subtracting(active.positions.map(\.id)).subtracting(history.map(\.id)).subtracting(hidden)
            var unresolved = missing
            for id in missing.sorted().prefix(4) {
                guard let raw = try? await request("/positions/\(id)/status", authenticated: true, secretOverride: secret),
                      let result = try? JSONDecoder().decode(NobitexPositionStatus.self, from: raw),
                      result.position.id == id, result.position.PNL != nil,
                      result.position.status.lowercased() != "open" else { continue }
                history.append(result.position)
                unresolved.remove(id)
            }
            guard key == journalKey, !Task.isCancelled else { return }
            let settledIDs = Set(history.map(\.id))
            positions.removeAll { settledIDs.contains($0.id) }
            settled = history.filter { !hidden.contains($0.id) }
            moreSettled = past.hasNext == true
            journalTime = Date()
            persistPositionCaches(key: key, saveSettled: true)
            journalError = unresolved.isEmpty ? "" : "تسویهٔ بعضی موقعیت‌ها هنوز تأیید نشده است."
            let ids = Set(active.positions.map(\.id)).subtracting(history.map(\.id))
            let oldClosed = Set(defaults.array(forKey: key + ".closed") as? [Int] ?? [])
            let allClosed = Set(history.map(\.id))
            defaults.set(Array(ids.union(unresolved)), forKey: key + ".active")
            defaults.set(Array(allClosed.union(oldClosed).sorted().suffix(1000)), forKey: key + ".closed")
            if let prior {
                newlyActiveForAlerts = active.positions.filter {
                    !hidden.contains($0.id) && !prior.contains($0.id) && $0.status.lowercased() == "open" && !allClosed.contains($0.id)
                }
                newlySettledForAlerts = history.filter {
                    !hidden.contains($0.id) && !oldClosed.contains($0.id) && (prior.contains($0.id) || Self.closedAfter($0.closedAt, since))
                }
            }
            defaults.set(Date().addingTimeInterval(-120), forKey: key + ".since")
            fetchedPositionsOK = true
        } catch {
            guard key == journalKey, !Task.isCancelled else { return }
            if (error as? URLError)?.code == .timedOut {
                journalError = "اتصال به نوبیتکس زمان‌بر شد (Timeout)؛ داده‌های ذخیره‌شده نمایش داده می‌شوند."
            } else if (error as? URLError)?.code == .userAuthenticationRequired {
                journalError = "دسترسی API نوبیتکس رد شد؛ کلید API یا IP مجاز آیفون را بررسی کنید."
            } else if let nobitexErr = error as? NobitexError {
                journalError = nobitexErr.text
            } else {
                journalError = "گزارش نوبیتکس به‌روز نشد؛ داده‌های قبلی ممکن است قدیمی باشند."
            }
        }

        await pollPendingReceipts(key: key, secret: secret, defaults: defaults)
        guard key == journalKey, !Task.isCancelled else { return }

        if fetchedPositionsOK {
            for p in newlyActiveForAlerts {
                VenueAlerts.shared.post(key + ".open.\(p.id)", p.report(closed: false))
            }
            for p in newlySettledForAlerts {
                let attr = exitAttribution(for: p)
                VenueAlerts.shared.post(key + ".closed.\(p.id)", p.report(closed: true, attribution: attr))
            }
        }
    }

    private func pollPendingReceipts(key: String, secret: String, defaults: UserDefaults) async {
        let pending = receipts.filter { receipt in
            if let res = orderResolutions[receipt.orderID] {
                return !res.shouldStopPolling
            }
            return !(orderUpdates[receipt.orderID]?.hasPrefix("✓") ?? false)
        }
        guard !pending.isEmpty, key == journalKey, !Task.isCancelled else { return }
        for i in 0..<min(3, pending.count) {
            let receipt = pending[(nextOrder + i) % pending.count]
            guard key == journalKey, !Task.isCancelled else { return }
            guard let id = Int(receipt.orderID) else { continue }
            guard let result = try? await resolveOrderStatus(id, expectsExits: receipt.hasExits, secret: secret) else {
                if key == journalKey && !Task.isCancelled {
                    journalError = "بررسی وضعیت بعضی سفارش‌ها ناموفق بود."
                }
                continue
            }
            guard key == journalKey, !Task.isCancelled else { return }

            let resolution = result.resolution
            let oldStage = orderResolutions[receipt.orderID]?.stage
            let oldText = orderUpdates[receipt.orderID]

            orderResolutions[receipt.orderID] = resolution
            orderUpdates[receipt.orderID] = resolution.displayText
            defaults.set(orderUpdates, forKey: key + ".updates")
            if let encodedRes = try? JSONEncoder().encode(orderResolutions) {
                defaults.set(encodedRes, forKey: key + ".resolutions.v1")
            }

            if !result.linkedOrders.isEmpty {
                var didChangeLinks = false
                for linked in result.linkedOrders {
                    guard let posID = linked.positionId else { continue }
                    let posKey = String(posID)
                    var existing = positionLinkedOrders[posKey] ?? []
                    if let idx = existing.firstIndex(where: { $0.id == linked.id }) {
                        if existing[idx] != linked {
                            existing[idx] = linked
                            positionLinkedOrders[posKey] = existing
                            didChangeLinks = true
                        }
                    } else {
                        existing.append(linked)
                        positionLinkedOrders[posKey] = existing
                        didChangeLinks = true
                    }
                }
                if didChangeLinks {
                    // Keep link cache bounded to avoid unbounded UserDefaults growth.
                    if positionLinkedOrders.count > 250 {
                        let keepKeys = Array(positionLinkedOrders.keys.sorted().suffix(250))
                        positionLinkedOrders = positionLinkedOrders.filter { keepKeys.contains($0.key) }
                    }
                    if let encodedLinks = try? JSONEncoder().encode(positionLinkedOrders) {
                        defaults.set(encodedLinks, forKey: key + ".positionLinks.v1")
                    }
                }
            }

            if let suffix = resolution.alertKeySuffix, oldStage != resolution.stage, oldText != resolution.displayText {
                let alertID = "\(key).exit.\(receipt.orderID).\(suffix)"
                let exitLine = resolution.weightedExitPrice.map { " • میانگین خروج " + NobitexExitResolver.formatVolume($0) } ?? ""
                let msg = "نوبیتکس • \(receipt.symbol) • سفارش \(id)\n\(resolution.displayText)\nحجم درخواست \(receipt.amount) • TP \(receipt.tp) • SL \(receipt.sl)\(exitLine)"
                VenueAlerts.shared.post(alertID, msg)
            }
        }
        nextOrder = (nextOrder + 3) % pending.count
    }

    private static func closedAfter(_ raw: String?, _ since: Date?) -> Bool {
        guard let raw, let since else { return false }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = formatter.date(from: raw) ?? ISO8601DateFormatter().date(from: raw) else { return false }
        return date > since
    }

    private func resolveOrderStatus(
        _ id: Int,
        expectsExits: Bool,
        secret: String
    ) async throws -> (resolution: NobitexOrderResolution, linkedOrders: [NobitexLinkedOrder]) {
        func read(_ number: Int) async throws -> NobitexOrderStatus.Order {
            let data = try await request("/market/orders/status", body: "{\"id\":\(number)}", authenticated: true, secretOverride: secret)
            let order = try JSONDecoder().decode(NobitexOrderStatus.self, from: data).order
            guard order.id == number else { throw URLError(.badServerResponse) }
            return order
        }

        let entry = try await read(id)
        var visited: Set<Int> = [id]
        var queue: [Int] = []
        for exit in entry.exitOrders ?? [] {
            if let childID = exit.orderId, !visited.contains(childID) {
                visited.insert(childID)
                queue.append(childID)
            }
        }

        var children: [NobitexOrderStatus.Order] = []
        var fetchIndex = 0
        let maxChildFetches = 8
        while fetchIndex < queue.count && children.count < maxChildFetches {
            let childID = queue[fetchIndex]
            fetchIndex += 1
            let child = try await read(childID)
            children.append(child)
            if let siblingID = child.pairId, !visited.contains(siblingID) {
                visited.insert(siblingID)
                queue.append(siblingID)
            }
        }

        let resolution = NobitexExitResolver.resolveOrderOutcome(entry: entry, children: children, expectsExits: expectsExits)
        var linked: [NobitexLinkedOrder] = []
        if entry.effectivePositionID != nil {
            linked.append(entry.asLinkedOrder(isKnownExitLeg: false))
        }
        for child in children where child.effectivePositionID != nil {
            linked.append(child.asLinkedOrder(isKnownExitLeg: true))
        }
        return (resolution, linked)
    }

    private init() {
        if let saved = readSavedSecret(), parsePrivateKey(saved) != nil {
            secretSeed = saved
            restoreReceipts()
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
        restoreReceipts()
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
        restoreReceipts()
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
        revision += 1
        secretSeed = trimmed
        restoreReceipts()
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

        let receiptKey = journalKey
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
        guard receiptKey == journalKey else {
            throw NobitexError("حساب عوض شد. سفارش ثبت شده؛ پیش از اقدام دوباره وضعیت حساب قبلی را بررسی کنید.")
        }
        receipts.insert(receipt, at: 0)
        if receipts.count > 500 { receipts.removeLast(receipts.count - 500) }
        UserDefaults.standard.set(try? JSONEncoder().encode(receipts), forKey: journalKey + ".orders")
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
                    return .success(try await self.positionPage("active", secret: secret))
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
                let hidden = hiddenPositionIDs
                positions = pos.positions.filter { !hidden.contains($0.id) }
                hasMorePositions = pos.hasNext == true
                positionsError = ""
                persistPositionCaches(key: journalKey, saveSettled: false)
            case .failure(let error):
                if (error as? URLError)?.code == .userAuthenticationRequired {
                    throw error
                }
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
