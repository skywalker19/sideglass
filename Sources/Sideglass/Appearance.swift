import AppKit
import Foundation
import SwiftUI

enum PanelTheme: String, CaseIterable, Identifiable {
    case tech, anime, classic, milan

    var id: String { rawValue }

    var label: String {
        switch self {
        case .tech: "科技"
        case .anime: "二次元"
        case .classic: "古典"
        case .milan: "红黑球迷"
        }
    }

    var symbol: String {
        switch self {
        case .tech: "cpu"
        case .anime: "sparkles"
        case .classic: "book.closed"
        case .milan: "soccerball"
        }
    }

    var fontDesign: Font.Design {
        switch self {
        case .tech: .monospaced
        case .anime: .rounded
        case .classic: .serif
        case .milan: .default
        }
    }

    var accent: Color {
        switch self {
        case .tech: Color(nsColor: .systemCyan)
        case .anime: Color(nsColor: .systemPink)
        case .classic: Color(nsColor: .systemBrown)
        case .milan: Color(nsColor: .systemRed)
        }
    }

    var actionColor: Color {
        switch self {
        case .tech: Color(red: 0.07, green: 0.37, blue: 0.48)
        case .anime: Color(red: 0.55, green: 0.22, blue: 0.48)
        case .classic: Color(red: 0.46, green: 0.31, blue: 0.18)
        case .milan: Color(red: 0.64, green: 0.15, blue: 0.22)
        }
    }
}

struct ThemedPanelSurface: View {
    let theme: PanelTheme
    let opaque: Bool

    @Environment(\.colorScheme) private var colorScheme

    private var dark: Bool { colorScheme == .dark }

    private var shadedEdge: Color {
        switch theme {
        case .tech: Color(nsColor: .systemTeal)
        case .anime: Color(nsColor: .systemPurple)
        case .classic: Color(nsColor: .systemOrange)
        case .milan: Color(nsColor: .black)
        }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if opaque {
                Color(nsColor: .windowBackgroundColor)
            }

            LinearGradient(
                colors: [
                    theme.accent.opacity(dark ? 0.25 : 0.16),
                    theme.accent.opacity(dark ? 0.08 : 0.04),
                    shadedEdge.opacity(dark ? 0.23 : 0.11),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Image(systemName: theme.symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 114, weight: .ultraLight))
                .foregroundStyle(theme.accent.opacity(dark ? 0.10 : 0.07))
                .offset(x: 13, y: 13)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@MainActor
final class AppearanceSettings: ObservableObject {
    static let dailyChoice = "daily"

    @Published private(set) var theme: PanelTheme = .tech
    @Published private(set) var choice = PanelTheme.tech.rawValue
    @Published private(set) var colorScheme: ColorScheme = .dark

    private let defaults: UserDefaults
    private let seed: UInt32
    private var lightModes: [String: Bool]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.lightModes = defaults.dictionary(forKey: "appearance.lightModes") as? [String: Bool] ?? [:]

        if let savedSeed = defaults.object(forKey: "appearance.dailySeed") as? Int,
           let validSeed = UInt32(exactly: savedSeed) {
            self.seed = validSeed
        } else {
            let newSeed = UInt32.random(in: .min ... .max)
            self.seed = newSeed
            defaults.set(Int(newSeed), forKey: "appearance.dailySeed")
        }

        if let preferredChoice = defaults.string(forKey: "appearance.choice"),
           Self.isValidChoice(preferredChoice) {
            self.choice = preferredChoice
        }
        refresh()
    }

    func select(_ choice: String) {
        guard Self.isValidChoice(choice) else { return }
        self.choice = choice
        defaults.set(choice, forKey: "appearance.choice")
        refresh()
    }

    func select(_ scheme: ColorScheme) {
        lightModes[theme.rawValue] = scheme == .light
        defaults.set(lightModes, forKey: "appearance.lightModes")
        colorScheme = scheme
    }

    func refresh(now: Date = .now) {
        let resolvedTheme = PanelTheme(rawValue: choice) ?? dailyTheme(at: now)
        let resolvedScheme: ColorScheme = lightModes[resolvedTheme.rawValue] == true ? .light : .dark

        if theme != resolvedTheme { theme = resolvedTheme }
        if colorScheme != resolvedScheme { colorScheme = resolvedScheme }
    }

    private static func isValidChoice(_ choice: String) -> Bool {
        choice == dailyChoice || PanelTheme(rawValue: choice) != nil
    }

    private func dailyTheme(at date: Date) -> PanelTheme {
        let localDate = Calendar.autoupdatingCurrent.dateComponents([.year, .month, .day], from: date)
        let dateNumber = (localDate.year ?? 0) * 10_000 + (localDate.month ?? 0) * 100 + (localDate.day ?? 0)
        var mixed = UInt32(truncatingIfNeeded: dateNumber) ^ seed

        // Mix the local date and stored seed so each day has a stable selection.
        mixed = (mixed ^ (mixed >> 16)) &* 0x045d_9f3b
        mixed = (mixed ^ (mixed >> 16)) &* 0x045d_9f3b
        mixed ^= mixed >> 16
        return PanelTheme.allCases[Int(mixed) % PanelTheme.allCases.count]
    }
}
