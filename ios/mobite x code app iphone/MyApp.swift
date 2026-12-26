import SwiftUI
import UserNotifications

/// Shared HTTP/2-capable REST session so AI Studio & market calls reuse TLS connections
/// across tabs instead of opening separate connection pools per service.
/// WebSocket providers and ephemeral auth clients keep their own isolated sessions.
nonisolated enum AppNetwork {
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 50
        config.waitsForConnectivity = true
        config.httpMaximumConnectionsPerHost = 8
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()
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
        []
    }
}

@main struct MyApp: App {
    @UIApplicationDelegateAdaptor(AppNotificationDelegate.self) private var notificationDelegate
    @AppStorage("app_appearance") private var appearance = "system"

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        }
    }
}
