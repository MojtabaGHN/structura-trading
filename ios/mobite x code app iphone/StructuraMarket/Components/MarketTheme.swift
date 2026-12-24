import SwiftUI

// MARK: - TradingView-inspired Light Theme

nonisolated enum MarketTheme {
    /// Clean white canvas (light mode is the primary theme).
    static let canvas = Color(red: 1.0, green: 1.0, blue: 1.0)
    /// Slightly raised surface for cards / chips.
    static let surface = Color(red: 0.965, green: 0.969, blue: 0.976)
    /// Soft gray pill/chip background.
    static let chip = Color(red: 0.941, green: 0.949, blue: 0.961)
    /// Hairline divider.
    static let hairline = Color.black.opacity(0.07)

    /// Bullish green (#16A34A).
    static let bullish = Color(red: 22.0 / 255.0, green: 163.0 / 255.0, blue: 74.0 / 255.0)
    /// Bearish red (#DC2626).
    static let bearish = Color(red: 220.0 / 255.0, green: 38.0 / 255.0, blue: 38.0 / 255.0)
    /// Primary text.
    static let text = Color(red: 0.071, green: 0.078, blue: 0.098)
    /// Secondary text.
    static let secondaryText = Color(red: 0.42, green: 0.45, blue: 0.50)
    /// Tertiary / axis text.
    static let tertiaryText = Color(red: 0.58, green: 0.62, blue: 0.68)
    /// Dark promo card surface.
    static let promoSurface = Color(red: 0.102, green: 0.114, blue: 0.145)
    /// Primary CTA black.
    static let cta = Color(red: 0.067, green: 0.075, blue: 0.094)
    /// Active accent (TradingView blue).
    static let accent = Color(red: 41.0 / 255.0, green: 98.0 / 255.0, blue: 1.0)
    /// Chart gridline.
    static let gridLine = Color.black.opacity(0.06)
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
