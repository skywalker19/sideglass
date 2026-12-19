import Foundation
import SideglassCore

enum BriefPreviewLayout {
    static let sectionLimit = 3
    static let cardVerticalPadding: CGFloat = 8
    static let outerVerticalPadding: CGFloat = 6
    static let headerSpacing: CGFloat = 4

    static func sections(in document: BriefDocument) -> [BriefDocument.Section] {
        let preview = document.sections.prefix(sectionLimit)
        guard !preview.contains(where: BriefBrowserPage.isDailyFable),
              let fable = document.sections.dropFirst(sectionLimit).first(where: BriefBrowserPage.isDailyFable)
        else { return Array(preview) }
        return Array(preview.dropLast()) + [fable]
    }

    static func outlineHeight(sectionCount: Int, headerHeight: CGFloat, rowHeight: CGFloat) -> CGFloat {
        let rows = min(sectionCount, sectionLimit)
        let headerAndPadding = headerHeight + 2 * (cardVerticalPadding + outerVerticalPadding)
        return headerAndPadding + headerSpacing + CGFloat(rows) * rowHeight
    }

    static func expandedHeight(
        available: CGFloat, sectionCount: Int, headerHeight: CGFloat,
        rowHeight: CGFloat, reservedTaskHeight: CGFloat, minimumTaskHeight: CGFloat = 0,
        showsExpandedSection: Bool = false
    ) -> CGFloat {
        let outline = outlineHeight(sectionCount: sectionCount, headerHeight: headerHeight, rowHeight: rowHeight)
        let maximumHeight = max(0, available - minimumTaskHeight)
        let desiredHeight = showsExpandedSection ? max(outline + rowHeight, available - reservedTaskHeight) : outline
        return min(maximumHeight, desiredHeight)
    }
}
