import SwiftUI
import UserNotifications
import os

/// In-memory lock-protected cache for `app_appearance == "crystal"` so `MarketTheme` and
/// `ChartPalette` dynamic `UIColor` providers never hit `UserDefaults` CFPreferences on scroll/draw hot paths.
nonisolated enum AppAppearanceCache {
    private static let crystalLock = OSAllocatedUnfairLock(
        initialState: UserDefaults.standard.string(forKey: "app_appearance") == "crystal"
    )

    static var isCrystalLight: Bool {
        crystalLock.withLock { $0 }
    }

    static func setCrystalLight(_ isCrystal: Bool) {
        crystalLock.withLock { $0 = isCrystal }
    }

    static func refreshFromDefaults() {
        setCrystalLight(UserDefaults.standard.string(forKey: "app_appearance") == "crystal")
    }
}

/// Shared main-actor coders so UI stores and caches avoid allocating new `JSONDecoder`/`JSONEncoder` instances.
@MainActor
enum AppMainCoders {
    static let decoder = JSONDecoder()
    static let encoder = JSONEncoder()
}

/// Shared HTTP/2-capable REST session so AI Studio & market calls reuse TLS connections
/// across tabs instead of opening separate connection pools per service.
/// WebSocket providers and ephemeral auth clients keep their own isolated sessions.
nonisolated enum AppNetwork {
    private static let lastResetLock = OSAllocatedUnfairLock(initialState: Date.distantPast)

    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 14
        config.timeoutIntervalForResource = 100
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 8
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    /// Tears down stale/half-open pooled sockets (e.g. after VPN toggles) so subsequent requests
    /// immediately establish fresh connections on the active network interface.
    static func resetConnections(force: Bool = false) {
        let shouldReset = lastResetLock.withLock { last -> Bool in
            let now = Date()
            guard force || now.timeIntervalSince(last) >= 0.6 else { return false }
            last = now
            return true
        }
        guard shouldReset else { return }
        session.reset {}
        MarketHTTPSession.tickSession.reset {}
        ForwardServerClient.resetConnections()
    }
}

final class AppNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private(set) static var receivesForwardPush = false

    private static var pushEnvironment: String? {
        #if STRUCTURA_APNS_DEVELOPMENT
        "development"
        #elseif STRUCTURA_APNS_PRODUCTION
        "production"
        #else
        nil
        #endif
    }

    static func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await registerIfAuthorized()
    }

    static func registerIfAuthorized() async {
        guard pushEnvironment != nil else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else {
            receivesForwardPush = false
            return
        }
        UIApplication.shared.registerForRemoteNotifications()
    }

    private static var uploadTask: Task<Void, Never>?

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        guard let environment = Self.pushEnvironment else { return }
        let encodedToken = deviceToken.map { String(format: "%02x", $0) }.joined()
        Self.uploadTask?.cancel()
        Self.uploadTask = Task {
            do {
                guard let journalKey = try ForwardCredentials.read(for: ForwardServerAddress.cloud) else { return }
                try await ForwardServerClient.registerPushDevice(deviceToken: encodedToken, environment: environment, token: journalKey)
                guard !Task.isCancelled else { return }
                Self.receivesForwardPush = true
            } catch is CancellationError {
                return
            } catch {
                Self.receivesForwardPush = false
            }
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        Self.receivesForwardPush = false
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        (notification.request.identifier.hasPrefix("mt5.close.") || notification.request.identifier.hasPrefix("venue.")) ? [.banner, .sound, .list] : []
    }
}

@main struct MyApp: App {
    @UIApplicationDelegateAdaptor(AppNotificationDelegate.self) private var notificationDelegate
    @Environment(\.scenePhase) private var phase
    @AppStorage("app_appearance") private var appearance = "system"

    var body: some Scene {
        WindowGroup {
            ContentView()
                .task(id: phase == .active && NobitexStore.shared.authenticated) {
                    guard phase == .active, NobitexStore.shared.authenticated else { return }
                    if !MT5Store.shared.paired { await AppNotificationDelegate.requestAuthorization() }
                    await NobitexStore.shared.watchJournal()
                }
                .task(id: phase == .active && MT5Store.shared.paired) {
                    guard phase == .active, MT5Store.shared.paired else { return }
                    await AppNotificationDelegate.requestAuthorization()
                    await MT5Store.shared.watch()
                }
                .preferredColorScheme((appearance == "light" || appearance == "crystal") ? .light : appearance == "dark" ? .dark : nil)
                .id(appearance == "crystal" ? "crystal" : "std")
                .onChange(of: appearance, initial: true) { _, newValue in
                    AppAppearanceCache.setCrystalLight(newValue == "crystal")
                }
        }
    }
}
