import Foundation
import SideglassCore
import Vision

struct HandPoseClassifier {
    typealias Joint = VNHumanHandPoseObservation.JointName

    enum Result: Equatable {
        case incomplete, tooFar, pose(HandPose, pinchOpen: Bool)
    }

    private enum FingerShape {
        case extended, folded, uncertain
    }

    private let joints: [Joint: CGPoint]

    init(joints: [Joint: CGPoint]) {
        self.joints = joints
    }

    func classify() -> Result {
        guard let scale = handScale else { return .incomplete }
        guard scale >= 0.044 else { return .tooFar }

        let pinchGap = distance(.thumbTip, .indexTip)
        let reach = distance(.middleMCP, .indexTip) ?? distance(.indexMCP, .indexTip)
        let pinchAwayFromPalm = reach.map { $0 >= scale * 0.45 }
            ?? (distance(.indexPIP, .indexTip).map { $0 >= scale * 0.23 } ?? false)
        if let pinchGap, pinchGap <= scale * 0.30, pinchAwayFromPalm {
            return .pose(.pinch, pinchOpen: false)
        }
        let pinchOpen = pinchGap.map { $0 >= scale * 0.42 } ?? false

        let index = finger(.indexMCP, .indexPIP, .indexDIP, .indexTip, scale: scale)
        let middle = finger(.middleMCP, .middlePIP, .middleDIP, .middleTip, scale: scale)
        let ring = finger(.ringMCP, .ringPIP, .ringDIP, .ringTip, scale: scale)
        let little = finger(.littleMCP, .littlePIP, .littleDIP, .littleTip, scale: scale)
        if index == .folded || ring == .extended || little == .extended {
            return .pose(.neutral, pinchOpen: pinchOpen)
        }
        guard index == .extended, ring == .folded || little == .folded else {
            return .pose(.uncertain, pinchOpen: pinchOpen)
        }
        switch middle {
        case .extended: return .pose(.victory, pinchOpen: pinchOpen)
        case .folded: return .pose(.oneFinger, pinchOpen: pinchOpen)
        case .uncertain: return .pose(.uncertain, pinchOpen: pinchOpen)
        }
    }

    private var handScale: CGFloat? {
        let palm = [
            distance(.indexMCP, .littleMCP),
            distance(.wrist, .middleMCP).map { $0 * 0.75 },
            distance(.wrist, .ringMCP).map { $0 * 0.75 },
        ].compactMap { $0 }.max()
        if let palm, palm >= 0.044 { return palm }

        // Estimate palm width from a visible finger when the base of the hand is cropped.
        let fingers = [
            distance(.indexMCP, .indexPIP).map { $0 * 1.5 },
            distance(.middleMCP, .middlePIP).map { $0 * 1.5 },
            distance(.indexPIP, .indexDIP).map { $0 * 2.4 },
            distance(.middlePIP, .middleDIP).map { $0 * 2.4 },
        ]
        return (fingers + [palm]).compactMap { $0 }.max()
    }

    private func finger(_ mcp: Joint, _ pip: Joint, _ dip: Joint, _ tip: Joint, scale: CGFloat) -> FingerShape {
        guard let joint = joints[pip] else { return .uncertain }
        let fingertip = joints[tip]
        let distal = joints[dip]

        if let wrist = joints[.wrist] {
            let jointDistance = distance(joint, wrist)
            if let fingertip {
                let extensionLength = distance(fingertip, wrist) - jointDistance
                if extensionLength >= scale * 0.17 { return .extended }
                if extensionLength <= scale * 0.06 { return .folded }
            } else if let distal, distance(distal, wrist) - jointDistance <= scale * 0.03 {
                return .folded
            }
        }

        // Two neighboring finger segments can show a bend even without a wrist or fingertip.
        if let base = joints[mcp], let end = fingertip ?? distal {
            return fingerBend(from: base, through: joint, to: end, scale: scale)
        }
        if let distal, let fingertip {
            return fingerBend(from: joint, through: distal, to: fingertip, scale: scale)
        }
        return .uncertain
    }

    private func fingerBend(from: CGPoint, through joint: CGPoint, to: CGPoint, scale: CGFloat) -> FingerShape {
        let baseLength = distance(from, joint)
        let endLength = distance(joint, to)
        guard baseLength >= scale * 0.08, endLength >= scale * 0.08 else { return .uncertain }
        let dot = (joint.x - from.x) * (to.x - joint.x) + (joint.y - from.y) * (to.y - joint.y)
        let alignment = dot / (baseLength * endLength)
        if alignment >= 0.65 { return .extended }
        if alignment <= 0.20 { return .folded }
        return .uncertain
    }

    private func distance(_ first: Joint, _ second: Joint) -> CGFloat? {
        guard let a = joints[first], let b = joints[second] else { return nil }
        return distance(a, b)
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
