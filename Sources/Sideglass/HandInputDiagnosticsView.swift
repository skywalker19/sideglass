import SideglassCore
import SwiftUI

struct HandInputDiagnosticsView: View {
    let diagnostics: HandInputDiagnostics
    let tint: Color
    let allowsNavigationRepeat: Bool

    var body: some View {
        let latestFrame = diagnostics.frame
        let recognition = diagnostics.lastRecognition
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let frame = latestFrame.flatMap { frame in
                ProcessInfo.processInfo.systemUptime - frame.time < 1 ? frame : nil
            }
            HStack(spacing: 10) {
                skeleton(frame)
                    .frame(width: 100, height: 75)
                    .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("手势调试")
                        .fontWeight(.semibold)
                        .accessibilityAddTraits(.isHeader)
                    Text(statusText(frame, receivedFrame: latestFrame != nil))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("hand-tracking-status")
                    if case .holding(let progress) = frame?.feedback {
                        ProgressView(value: progress)
                            .tint(tint)
                            .controlSize(.mini)
                            .accessibilityLabel("手型确认进度")
                    }
                    Group {
                        if let recognition {
                            let name = gestureName(recognition.gesture)
                            let result = recognition.result.map { " → \($0)" } ?? ""
                            Text("\(recognition.count) · \(name)\(result)")
                                .foregroundStyle(tint)
                        } else {
                            Text("尚未识别到动作")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("hand-last-gesture")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func skeleton(_ frame: HandTrackingFrame?) -> some View {
        Canvas { context, size in
            guard let frame else { return }
            let height = min(size.height - 8, (size.width - 8) / frame.aspectRatio)
            let width = height * frame.aspectRatio
            let origin = CGPoint(x: (size.width - width) / 2, y: (size.height - height) / 2)
            var bones = Path()
            var joints = Path()
            for finger in frame.fingers {
                var previous: CGPoint?
                for joint in finger {
                    guard let joint else {
                        previous = nil
                        continue
                    }
                    let point = CGPoint(x: origin.x + joint.x * width, y: origin.y + (1 - joint.y) * height)
                    if let previous {
                        bones.move(to: previous)
                        bones.addLine(to: point)
                    }
                    joints.addEllipse(in: CGRect(x: point.x - 1.5, y: point.y - 1.5, width: 3, height: 3))
                    previous = point
                }
            }
            context.stroke(bones, with: .color(tint), lineWidth: 1.3)
            context.fill(joints, with: .color(tint))
        }
    }

    private func statusText(_ frame: HandTrackingFrame?, receivedFrame: Bool) -> String {
        switch frame?.status {
        case nil:
            receivedFrame ? "摄像头画面已停止更新" : "等待摄像头画面…"
        case .analysisFailed:
            "收到画面，手部分析失败"
        case .noHand:
            "未检测到手，请把手伸入画面"
        case .multipleHands:
            "检测到多只手，请只伸一只"
        case .incomplete:
            "请把手指移入画面中央"
        case .tooFar:
            "检测到手，请靠近摄像头"
        case .pose(.oneFinger):
            poseStatus("一指", frame?.feedback)
        case .pose(.victory):
            poseStatus("V 手势", frame?.feedback)
        case .pose(.pinch):
            poseStatus("捏合", frame?.feedback)
        case .pose(.neutral):
            "已看到手，请做手势"
        case .pose(.uncertain):
            "手型还不清楚，请将掌心转向镜头"
        }
    }

    private func poseStatus(_ name: String, _ feedback: HandGestureRecognizer.Feedback?) -> String {
        switch feedback {
        case .holding: "\(name) · 保持片刻"
        case .recognized: "\(name) · 已确认"
        case .repeating: allowsNavigationRepeat ? "\(name) · 保持可连续切换" : "\(name) · 已确认"
        case nil: "当前手型 · \(name)"
        }
    }

    private func gestureName(_ gesture: HandGesture) -> String {
        switch gesture {
        case .ready: "手势就绪"
        case .resting: "手势暂停"
        case .pinch: "捏合"
        case .navigate(.previous, _): "一指"
        case .navigate(.next, _): "V 手势"
        }
    }
}
