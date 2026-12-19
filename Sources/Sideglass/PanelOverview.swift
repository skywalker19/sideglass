import Foundation
import SideglassCore
import SwiftUI

struct PanelClockHeader: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        monthAndDay(context.date)
                        weekday(context.date)
                    }
                    Spacer(minLength: 0)
                    clock(context.date)
                }
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        monthAndDay(context.date)
                        weekday(context.date)
                    }
                    Spacer(minLength: 0)
                    clock(context.date)
                }
            }
            .padding(.vertical, 5)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("panel-clock-header")
        }
    }

    private func monthAndDay(_ date: Date) -> some View {
        Text(PanelDate.monthAndDay(date))
            .font(.callout.weight(.semibold))
    }

    private func weekday(_ date: Date) -> some View {
        Text(date.formatted(.dateTime.weekday(.wide).locale(PanelDate.locale)))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func clock(_ date: Date) -> some View {
        Text(PanelDate.clock(date))
            .font(.title2.weight(.semibold).monospacedDigit())
            .fixedSize()
    }
}

struct PanelResumeCard: View {
    let task: BoardTask
    let now: Date
    let tint: Color
    let open: () -> Void

    var body: some View {
        let title = String(task.displayTitle.characters)
        let due = task.dueAt.map { date in
            Calendar.autoupdatingCurrent.isDate(date, inSameDayAs: now)
                ? PanelDate.clock(date) : PanelDate.monthAndDay(date)
        }

        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                Text("接着做")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let due {
                        Text(due)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(tint)
                    .frame(width: 2)
                    .padding(.vertical, 6)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(Text("接着做：\(title)"))
        .accessibilityValue(Text(due.map { "截止 \($0)" } ?? ""))
        .accessibilityIdentifier("panel-resume-task")
    }
}

private enum PanelDate {
    static let locale = Locale(identifier: "zh_CN")

    static func monthAndDay(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().locale(locale))
    }

    static func clock(_ date: Date) -> String {
        let components = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
    }
}
