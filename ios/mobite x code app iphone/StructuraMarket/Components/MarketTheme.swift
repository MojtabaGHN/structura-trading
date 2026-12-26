import SwiftUI
import UIKit

// MARK: - TradingView-inspired Adaptive Theme (Light & Dark)

nonisolated enum MarketTheme {
    private static var isCrystalLight: Bool {
        AppAppearanceCache.isCrystalLight
    }

    private static func dynamic(light: UIColor, crystal: UIColor? = nil, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark { return dark }
            return isCrystalLight ? (crystal ?? light) : light
        })
    }

    /// Clean canvas (pure #FFFFFF in Crystal/Light mode, TradingView #131722 in Dark mode).
    static let canvas = dynamic(
        light: UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        crystal: UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        dark: UIColor(red: 19.0 / 255.0, green: 23.0 / 255.0, blue: 34.0 / 255.0, alpha: 1.0)
    )
    /// Slightly raised surface for cards / chips.
    static let surface = dynamic(
        light: UIColor(red: 0.965, green: 0.969, blue: 0.976, alpha: 1.0),
        crystal: UIColor(red: 0.969, green: 0.976, blue: 0.988, alpha: 1.0),
        dark: UIColor(red: 30.0 / 255.0, green: 34.0 / 255.0, blue: 45.0 / 255.0, alpha: 1.0)
    )
    /// Soft pill/chip background.
    static let chip = dynamic(
        light: UIColor(red: 0.941, green: 0.949, blue: 0.961, alpha: 1.0),
        crystal: UIColor(red: 0.929, green: 0.945, blue: 0.969, alpha: 1.0),
        dark: UIColor(red: 42.0 / 255.0, green: 46.0 / 255.0, blue: 57.0 / 255.0, alpha: 1.0)
    )
    /// Hairline divider.
    static let hairline = dynamic(
        light: UIColor.black.withAlphaComponent(0.07),
        crystal: UIColor(red: 0.05, green: 0.09, blue: 0.16, alpha: 0.10),
        dark: UIColor.white.withAlphaComponent(0.09)
    )

    /// Bullish green (#16A34A / crisp emerald in Crystal / brighter in Dark mode).
    static let bullish = dynamic(
        light: UIColor(red: 22.0 / 255.0, green: 163.0 / 255.0, blue: 74.0 / 255.0, alpha: 1.0),
        crystal: UIColor(red: 5.0 / 255.0, green: 150.0 / 255.0, blue: 105.0 / 255.0, alpha: 1.0),
        dark: UIColor(red: 34.0 / 255.0, green: 197.0 / 255.0, blue: 94.0 / 255.0, alpha: 1.0)
    )
    /// Bearish red (#DC2626 / high-contrast crimson in Crystal / brighter in Dark mode).
    static let bearish = dynamic(
        light: UIColor(red: 220.0 / 255.0, green: 38.0 / 255.0, blue: 38.0 / 255.0, alpha: 1.0),
        crystal: UIColor(red: 217.0 / 255.0, green: 45.0 / 255.0, blue: 32.0 / 255.0, alpha: 1.0),
        dark: UIColor(red: 248.0 / 255.0, green: 113.0 / 255.0, blue: 113.0 / 255.0, alpha: 1.0)
    )
    /// Primary text.
    static let text = dynamic(
        light: UIColor(red: 0.071, green: 0.078, blue: 0.098, alpha: 1.0),
        crystal: UIColor(red: 0.047, green: 0.067, blue: 0.106, alpha: 1.0),
        dark: UIColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1.0)
    )
    /// Secondary text.
    static let secondaryText = dynamic(
        light: UIColor(red: 0.42, green: 0.45, blue: 0.50, alpha: 1.0),
        crystal: UIColor(red: 0.28, green: 0.33, blue: 0.40, alpha: 1.0),
        dark: UIColor(red: 0.62, green: 0.66, blue: 0.72, alpha: 1.0)
    )
    /// Tertiary / axis text.
    static let tertiaryText = dynamic(
        light: UIColor(red: 0.58, green: 0.62, blue: 0.68, alpha: 1.0),
        crystal: UIColor(red: 0.46, green: 0.51, blue: 0.58, alpha: 1.0),
        dark: UIColor(red: 0.47, green: 0.51, blue: 0.58, alpha: 1.0)
    )
    /// Dark promo card surface.
    static let promoSurface = dynamic(
        light: UIColor(red: 0.102, green: 0.114, blue: 0.145, alpha: 1.0),
        dark: UIColor(red: 0.16, green: 0.18, blue: 0.24, alpha: 1.0)
    )
    /// Primary CTA (black in light mode, crisp light in dark mode).
    static let cta = dynamic(
        light: UIColor(red: 0.067, green: 0.075, blue: 0.094, alpha: 1.0),
        crystal: UIColor(red: 0.055, green: 0.078, blue: 0.125, alpha: 1.0),
        dark: UIColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1.0)
    )
    /// Contrasting label color on `cta`.
    static let ctaText = dynamic(
        light: .white,
        dark: UIColor(red: 0.067, green: 0.075, blue: 0.094, alpha: 1.0)
    )
    /// Shimmer highlight tint.
    static let shimmerHighlight = dynamic(
        light: UIColor.white.withAlphaComponent(0.65),
        dark: UIColor.white.withAlphaComponent(0.14)
    )
    /// Active accent (TradingView blue).
    static let accent = Color(red: 41.0 / 255.0, green: 98.0 / 255.0, blue: 1.0)
    /// Chart gridline.
    static let gridLine = dynamic(
        light: UIColor.black.withAlphaComponent(0.06),
        crystal: UIColor(red: 0.05, green: 0.09, blue: 0.16, alpha: 0.07),
        dark: UIColor.white.withAlphaComponent(0.07)
    )
}

// MARK: - Typography helpers (SF Pro, tabular numerals everywhere)

extension Font {
    /// Price / delta font with tabular numerals so digits never jitter.
    static func marketPrice(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
    static func marketText(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

// MARK: - Price flash modifier

/// Briefly flashes the background behind a price cell when its value changes.
///
/// The flash color and opacity are driven by the same `token` that changes with
/// each tick, cancelling any previous fade task so rapid ticks never fight.
struct MarketPriceFlashModifier: ViewModifier {
    let token: Int
    let direction: Int
    @State private var visibleToken: Int = 0
    @State private var isLit = false
    @State private var lastFlashAt: Date = .distantPast
    @State private var fadeTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(flashColor.opacity(isLit ? 0.22 : 0))
            )
            .onChange(of: token) { _, newToken in
                guard direction != 0, newToken != visibleToken else { return }
                visibleToken = newToken
                let now = Date()
                // Cooldown prevents spawning/cancelling hundreds of animation tasks/sec during tick bursts.
                guard now.timeIntervalSince(lastFlashAt) >= 0.24 else { return }
                lastFlashAt = now
                fadeTask?.cancel()
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) { isLit = true }
                fadeTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.35)) { isLit = false }
                }
            }
            .onDisappear {
                fadeTask?.cancel()
                fadeTask = nil
                isLit = false
            }
    }

    private var flashColor: Color {
        direction > 0 ? MarketTheme.bullish : MarketTheme.bearish
    }
}

extension View {
    func marketPriceFlash(token: Int, direction: Int) -> some View {
        modifier(MarketPriceFlashModifier(token: token, direction: direction))
    }
}
