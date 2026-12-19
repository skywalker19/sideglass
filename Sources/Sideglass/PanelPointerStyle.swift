import SwiftUI

extension View {
    @ViewBuilder
    func panelArrowPointer() -> some View {
        if #available(macOS 15.0, *) {
            pointerStyle(.default)
        } else {
            self
        }
    }

    @ViewBuilder
    func panelEditingPointer() -> some View {
        if #available(macOS 15.0, *) {
            pointerStyle(.horizontalText)
        } else {
            self
        }
    }
}
