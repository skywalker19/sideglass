import CoreText
import SwiftUI

struct PanelLaunchScreen: View {
    let dismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = ContinuousClock.now
    @State private var animatesArtwork = true

    private static let wordmarkFont: Font = {
        let url = Bundle.main.url(forResource: "ChenyeBrand-Regular", withExtension: "ttf")
            ?? Bundle.module.url(forResource: "ChenyeBrand-Regular", withExtension: "ttf")
        guard let url,
              CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) else {
            return .system(size: 44, weight: .medium)
        }
        return .custom("ChenyeBrand-Regular", size: 44)
    }()

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            TimelineView(.animation(paused: reduceMotion || !animatesArtwork)) { _ in
                let elapsed = reduceMotion ? 3 : elapsedSeconds
                let arrival = easedProgress(elapsed / 1.35)
                let title = easedProgress((elapsed - 0.72) / 0.85)
                let daylight = easedProgress((elapsed - 0.08) / 1.52)

                ZStack {
                    backdrop(daylight: daylight)
                        .ignoresSafeArea()
                        .accessibilityHidden(true)

                    VStack(spacing: 11) {
                        GlassMark(arrival: arrival)
                            .opacity(0.15 + 0.85 * arrival)
                            .accessibilityHidden(true)

                        VStack(spacing: 12) {
                            Text("晨页")
                                .font(Self.wordmarkFont)
                                .tracking(2.4)
                                .foregroundStyle(launchColor(0xF7EFE5))
                                .accessibilityAddTraits(.isHeader)

                            Text("你的每日助手看板")
                                .font(.custom("PingFangSC-Regular", size: 15))
                                .tracking(0.65)
                                .foregroundStyle(launchColor(0xBAAFA2))
                        }
                        .opacity(title)
                        .offset(y: 7 * (1 - title))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            Button(action: finish) {
                Text("跳过")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.76))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(.white.opacity(0.065), in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.10), lineWidth: 1) }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape, modifiers: [])
            .padding(18)
        }
        .task(id: reduceMotion) {
            startedAt = .now
            animatesArtwork = true
            do {
                if reduceMotion {
                    try await Task.sleep(for: .milliseconds(650))
                } else {
                    try await Task.sleep(until: startedAt.advanced(by: .milliseconds(2400)), clock: .continuous)
                    animatesArtwork = false
                    try await Task.sleep(until: startedAt.advanced(by: .milliseconds(4100)), clock: .continuous)
                }
                finish()
            } catch {}
        }
    }

    private var elapsedSeconds: Double {
        let duration = startedAt.duration(to: .now).components
        return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
    }

    private func backdrop(daylight: Double) -> some View {
        let sunlight = launchColor(0xFFE4BD)
        return ZStack {
            launchColor(0x1B1918)
            RadialGradient(
                colors: [launchColor(0x4A4036), .clear],
                center: UnitPoint(x: 0.39, y: 0.30), startRadius: 0, endRadius: 310
            )
            ZStack {
                RadialGradient(
                    colors: [sunlight.opacity(0.13), .clear],
                    center: UnitPoint(x: 0.12, y: 0.08), startRadius: 0, endRadius: 220
                )
                GeometryReader { geometry in
                    Rectangle()
                        .fill(.linearGradient(
                            colors: [.clear, sunlight.opacity(0.29), .clear],
                            startPoint: .leading, endPoint: .trailing
                        ))
                        .frame(width: 55, height: geometry.size.height * 0.9)
                        .mask {
                            LinearGradient(
                                colors: [.clear, .white, .white, .clear],
                                startPoint: .top, endPoint: .bottom
                            )
                        }
                        .rotationEffect(.degrees(-34))
                        .blur(radius: 9)
                        .position(x: geometry.size.width * 0.34, y: geometry.size.height * 0.29)
                }
            }
            .opacity(daylight)
            LinearGradient(
                colors: [.clear, .black.opacity(0.15)], startPoint: .center, endPoint: .bottom
            )
        }
    }

    private func finish() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.40), dismiss)
    }

    private func easedProgress(_ value: Double) -> Double {
        let progress = min(max(value, 0), 1)
        return progress * progress * (3 - 2 * progress)
    }
}

private struct GlassMark: View {
    let arrival: Double

    private let pane = RoundedRectangle(cornerRadius: 27, style: .continuous)

    var body: some View {
        ZStack {
            rearPane
                .rotationEffect(.degrees(-10))
                .offset(x: 15, y: -11)

            frontPane
                .offset(x: -13, y: 6)
        }
        .scaleEffect(0.85 + 0.15 * arrival)
        .offset(y: 10 * (1 - arrival))
        .frame(width: 184, height: 174)
    }

    private var rearPane: some View {
        pane
            .fill(launchColor(0x5A5047))
            .overlay {
                pane.strokeBorder(LinearGradient(
                    colors: [.white.opacity(0.49), .white.opacity(0.20)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ), lineWidth: 1)
            }
            .frame(width: 112, height: 129)
            .shadow(color: .black.opacity(0.29), radius: 15, x: 4, y: 12)
    }

    private var frontPane: some View {
        pane
            .fill(LinearGradient(
                colors: [
                    launchColor(0xA09587),
                    launchColor(0x665A50),
                    launchColor(0x433932),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .overlay { checklist }
            .overlay {
                pane.strokeBorder(LinearGradient(
                    colors: [.white.opacity(0.72), .white.opacity(0.30)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ), lineWidth: 1.2)
            }
            .frame(width: 112, height: 129)
            .shadow(color: .black.opacity(0.48), radius: 17, x: 0, y: 13)
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "checkmark")
                    .font(.system(size: 21, weight: .semibold))
                Capsule()
                    .fill(launchColor(0xF8EDE0).opacity(0.80))
                    .frame(width: 30, height: 3)
            }
            Capsule()
                .fill(launchColor(0xF8EDE0).opacity(0.48))
                .frame(width: 41, height: 2)
                .padding(.leading, 2)
        }
        .foregroundStyle(launchColor(0xF8EDE0))
    }
}

private func launchColor(_ hex: UInt32) -> Color {
    Color(
        red: Double((hex >> 16) & 255) / 255,
        green: Double((hex >> 8) & 255) / 255,
        blue: Double(hex & 255) / 255
    )
}
