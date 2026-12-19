import SideglassCore
import SwiftUI

struct BriefReader: View {
    let bodyContent: BriefBody

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(bodyContent.blocks.indices, id: \.self) { index in
                switch bodyContent.blocks[index] {
                case .passage(let passage): passageView(passage)
                case .table(let rows): table(rows)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .panelArrowPointer()
        .environment(\.openURL, PanelWebLink.open)
    }

    private func passageView(_ passage: BriefBody.Passage) -> some View {
        let inset = CGFloat(min(max(0, passage.listDepth - 1) + passage.quoteDepth, 5)) * 12
        return HStack(alignment: .firstTextBaseline, spacing: 7) {
            if passage.listDepth > 0 {
                Text(passage.marker ?? " ")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 14, alignment: .trailing)
                    .accessibilityHidden(passage.marker == "•" || passage.marker == nil)
            }
            passageContent(passage)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, inset)
        .padding(.vertical, passage.quoteDepth > 0 ? 4 : 0)
        .overlay(alignment: .leading) {
            if passage.quoteDepth > 0 {
                Capsule().fill(.tint.opacity(0.55)).frame(width: 3)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private func passageContent(_ passage: BriefBody.Passage) -> some View {
        switch passage.style {
        case .heading(let level):
            PanelWebLink.text(passage.text)
                .font((level <= 2 ? Font.title3 : .headline).weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 4)
        case .paragraph:
            PanelWebLink.text(passage.text)
                .font(.callout)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        case .code:
            let code = Text(passage.text)
                .font(.system(.caption, design: .monospaced))
                .fixedSize()
                .padding(9)
            ViewThatFits(in: .horizontal) {
                code
                ScrollView(.horizontal) { code }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        case .rule:
            Divider().accessibilityHidden(true)
        }
    }

    private func table(_ rows: [BriefBody.Row]) -> some View {
        ViewThatFits(in: .horizontal) {
            tableGrid(rows).fixedSize(horizontal: true, vertical: false)
            ScrollView(.horizontal) { tableGrid(rows) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func tableGrid(_ rows: [BriefBody.Row]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 1) {
            ForEach(rows.indices, id: \.self) { rowIndex in
                let row = rows[rowIndex]
                GridRow(alignment: .top) {
                    ForEach(row.cells.indices, id: \.self) { column in
                        PanelWebLink.text(row.cells[column])
                            .font(.caption.weight(row.isHeader ? .semibold : .regular))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minWidth: 60, maxWidth: 160, alignment: .leading)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .accessibilityAddTraits(row.isHeader ? .isHeader : [])
                    }
                }
                .background(.primary.opacity(row.isHeader ? 0.10 : 0.04))
            }
        }
    }
}
