import SwiftUI
import Foundation
import Security
import Observation

enum TradeExecutionSource: String, Codable {
    case hyperliquidFutures = "hyperliquid"
    case telegramOnly = "telegram_only"
    var badgeTitle: String { self == .hyperliquidFutures ? "معامله Hyperliquid" : "تأیید دستی (ژورنال)" }
}

struct HyperliquidExecutionRecord: Codable {
    let signalId: String
    let orderId: String
    let quantity: Double
    let entryPrice: Double
    let actualRiskUsd: Double
    let leverage: Int
    let warning: String
    var status: String { "submitted" }
}

@MainActor @Observable
final class HyperliquidExecutionStore {
    static let shared = HyperliquidExecutionStore()
    private(set) var network = HLNetwork(rawValue: UserDefaults.standard.string(forKey: "hl.network") ?? "") ?? .testnet
    private(set) var account: HLAccount?
    private(set) var recordsBySignalID = [String: HyperliquidExecutionRecord]()
    private(set) var isConnected: Bool?
    private(set) var busy = false
    private(set) var message = ""
    private(set) var orderMessage = ""
    private(set) var orderSignalID: String?
    private(set) var ip: String?
    var hasConfiguredKeys: Bool { account != nil }
    var api: HyperliquidAPI { HyperliquidAPI(network: network) }
    private var recordsKey: String {
        "hyperliquid_execution_records_v1.\(network.rawValue).\(account?.masterAddress ?? "")"
    }

    private init() { load() }

    private func load() {
        account = HLAccount.read(network)
        let data = UserDefaults.standard.data(forKey: recordsKey) ?? Data()
        recordsBySignalID = (try? JSONDecoder().decode([String: HyperliquidExecutionRecord].self, from: data)) ?? [:]
        isConnected = nil
        message = ""
        ip = nil
        orderSignalID = nil
        orderMessage = ""
    }

    func select(_ value: HLNetwork) {
        guard !busy else { return }
        network = value
        UserDefaults.standard.set(value.rawValue, forKey: "hl.network")
        load()
    }

    func save(_ value: HLAccount) throws {
        guard !busy else { throw HLFailure("درخواست دیگری در حال اجراست.") }
        try value.save(network)
        load()
        message = "اطلاعات ذخیره شد."
    }

    func submittedRecord(for id: String) -> HyperliquidExecutionRecord? { recordsBySignalID[id] }

    func clearAllRecords() {
        recordsBySignalID = [:]
        UserDefaults.standard.removeObject(forKey: recordsKey)
    }

    func test() async {
        guard !busy, let account else { return }
        busy = true
        defer { busy = false }
        message = "در حال بررسی مجوز و موجودی…"
        ip = await api.ip()
        do {
            let free = try await api.verify(account)
            message = "مجوز فعال است. موجودی آزاد به دلار‌ " + free.formatted(.number.precision(.fractionLength(2)))
            isConnected = true
        } catch {
            message = (error as? HLFailure)?.message ?? "اتصال برقرار نشد. اینترنت و شبکه را بررسی کنید."
            isConnected = false
        }
    }

    func submit(_ plan: HLPlan, id: String, network expected: HLNetwork, agent: String) async -> Bool {
        guard !busy, let account, expected == network, agent == account.agent,
              recordsBySignalID[id] == nil else { return false }
        busy = true
        defer { busy = false }
        orderSignalID = id
        orderMessage = "در حال بررسی حساب و ارسال سفارش…"
        do {
            let record = try await api.submit(plan, account: account, signalID: id)
            recordsBySignalID[id] = record
            UserDefaults.standard.set(try JSONEncoder().encode(recordsBySignalID), forKey: recordsKey)
            orderMessage = ""
            return true
        } catch {
            orderMessage = (error as? HLFailure)?.message ?? "نتیجه نامشخص است. قبل از تلاش دوباره سفارش‌ها و موقعیت‌ها را در صرافی بررسی کنید."
            return false
        }
    }
}

struct HyperliquidSettingsView: View {
    private let store = HyperliquidExecutionStore.shared
    @State private var master = ""
    @State private var secret = ""
    @State private var address = ""
    @State private var notice = ""
    @State private var generating = false
    @State private var replace = false

    var body: some View {
        Form {
            Section("شبکهٔ معامله") {
                Picker("شبکه", selection: Binding(get: { store.network }, set: { store.select($0) })) {
                    Text("آزمایشی").tag(HLNetwork.testnet)
                    Text("اصلی").tag(HLNetwork.mainnet)
                }.pickerStyle(.segmented)
                Text(store.network.title).foregroundStyle(store.network == .mainnet ? Color.red : .blue)
            }
            Section("حساب و نمایندهٔ معاملاتی") {
                Text("آدرس حساب اصلی یا زیرحساب")
                TextField("0x…", text: $master).environment(\.layoutDirection, .leftToRight)
                Text("فقط کلید خصوصی نمایندهٔ API را وارد کنید. کلید کیف پول اصلی را وارد نکنید.")
                SecureField("کلید خصوصی نماینده", text: $secret)
                    .environment(\.layoutDirection, .leftToRight)
                Button("ساخت کلید جدید روی آیفون") {
                    if store.account != nil { replace = true } else { generate() }
                }
                .confirmationDialog("کلید قبلی پس از ذخیره جایگزین می‌شود.", isPresented: $replace) {
                    Button("ساخت کلید جدید", role: .destructive) { generate() }
                }
                if !address.isEmpty {
                    Text("آدرس عمومی نماینده")
                    Text(address).font(.body.monospaced()).textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                }
                Button("ذخیره در دسته‌کلید آیفون") { save() }
                    .disabled(address.isEmpty || secret.isEmpty)
                if !notice.isEmpty { Text(notice).foregroundStyle(.orange) }
                if let url = URL(string: "https://app.\(store.network.domain)/API") {
                    Link("تأیید آدرس نماینده در هایپرلیکویید", destination: url)
                }
                Text("ابتدا ذخیره کنید و سپس فقط آدرس عمومی نماینده را در سایت ثبت کنید. کلید ساخته‌شده فقط روی همین آیفون ذخیره می‌شود.")
            }
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            Section("وضعیت حساب ذخیره‌شده") {
                Button("بررسی اتصال و مجوز") { Task { await store.test() } }
                    .disabled(!store.hasConfiguredKeys || !secret.isEmpty || master != store.account?.masterAddress)
                Text(store.message)
                if let ip = store.ip {
                    LabeledContent("آی‌پی خروجی") { Text(ip).environment(\.layoutDirection, .leftToRight) }
                }
            }
        }
        .disabled(store.busy || generating)
        .navigationTitle("اتصال به هایپرلیکویید")
        .environment(\.layoutDirection, .rightToLeft)
        .onChange(of: store.network, initial: true) {
            master = store.account?.masterAddress ?? ""
            secret = ""
            address = store.account?.agent ?? ""
            notice = ""
        }
        .task(id: secret) {
            address = ""
            if secret.isEmpty { address = store.account?.agent ?? ""; return }
            guard let key = try? HLAccount.parse(secret, length: 64) else {
                notice = "کلید نماینده باید ۶۴ رقم هگزادسیمال داشته باشد."
                return
            }
            notice = "در حال محاسبهٔ آدرس…"
            let result = await Task.detached { Secp256k1.ethereumAddress(privateKey: key) }.value
            guard !Task.isCancelled else { return }
            address = result
            notice = "کلید جدید هنوز ذخیره نشده است."
        }
    }

    private func generate() {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, 32, &bytes) == errSecSuccess else {
            notice = "ساخت کلید ممکن نشد."
            return
        }
        secret = bytes.map { String(format: "%02x", $0) }.joined()
    }

    private func save() {
        do {
            let user = master.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let raw = try HLAccount.parse(user, length: 40)
            guard user.hasPrefix("0x"), raw.contains(where: { $0 != 0 }), user != address else {
                throw HLFailure("آدرس حساب باید با 0x شروع شود و با نماینده متفاوت باشد.")
            }
            let key = try HLAccount.parse(secret, length: 64)
            generating = true
            Task {
                defer { generating = false }
                let derived = await Task.detached { Secp256k1.ethereumAddress(privateKey: key) }.value
                do {
                    guard derived == address else { throw HLFailure("آدرس را دوباره بررسی کنید.") }
                    try store.save(HLAccount(masterAddress: user, agentPrivateKey: key, agent: derived))
                    master = user
                    secret = ""
                    notice = ""
                } catch { notice = error.localizedDescription }
            }
        } catch { notice = error.localizedDescription }
    }
}
