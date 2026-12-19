import Observation
import SwiftUI

@Observable
final class PanelPointer {
    var location: CGPoint?
}

struct PanelMagnification: Equatable {
    static let preferenceKey = "sideglass.hoverMagnification"
    static let coordinateSpace = "Sideglass.PanelPointer"

    let strength: CGFloat
    let reduceMotion: Bool

    init(pointer: CGPoint?, row: CGRect, reduceMotion: Bool = false) {
        self.reduceMotion = reduceMotion
        guard let pointer, !row.isEmpty else {
            strength = 0
            return
        }
        let dx = max(row.minX - pointer.x, pointer.x - row.maxX, 0)
        let dy = abs(row.midY - pointer.y)
        let proximity = max(0, 1 - hypot(dx, dy) / 56)
        strength = proximity * proximity * (3 - 2 * proximity)
    }

    private var enlargement: CGFloat { reduceMotion ? 0 : strength }

    var targetSize: CGFloat { 21 + 5 * enlargement }
    var iconScale: CGFloat { 1 + 0.70 * enlargement }
    var checkboxScale: CGFloat { 1 + 0.42 * enlargement }
    var labelScale: CGFloat { 1 + 0.15 * enlargement }
    var rowHighlight: CGFloat { 0.15 * strength }
}

struct PanelHoverRegion<Content: View>: View {
    var highlightsRow = true
    @ViewBuilder let content: (PanelMagnification) -> Content

    @Environment(PanelPointer.self) private var pointer: PanelPointer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frame = CGRect.zero

    var body: some View {
        let effect = PanelMagnification(pointer: pointer?.location, row: frame, reduceMotion: reduceMotion)
        return content(effect)
            .background {
                if highlightsRow {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.primary.opacity(effect.rowHighlight))
                        .allowsHitTesting(false)
                }
            }
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(PanelMagnification.coordinateSpace))
            } action: { frame = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: effect)
    }
}

struct PanelActionIcon: View {
    let symbol: String
    let effect: PanelMagnification
    var size: CGFloat = 13

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .medium))
            .scaleEffect(effect.iconScale)
            .frame(width: effect.targetSize, height: effect.targetSize)
            .background(.primary.opacity(0.16 * effect.strength), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .frame(width: 26, height: 26)
    }
}
