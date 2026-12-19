import Foundation

public enum HandNavigation: Equatable, Sendable {
    case previous, next
}

public enum HandGesture: Equatable, Sendable {
    case ready, resting, navigate(HandNavigation, isRepeat: Bool = false), pinch

    public var isRepeat: Bool {
        if case .navigate(_, true) = self { return true }
        return false
    }
}

public enum HandPose: Equatable, Sendable {
    case oneFinger, victory, pinch, neutral, uncertain

    fileprivate var navigation: HandNavigation? {
        switch self {
        case .oneFinger: .previous
        case .victory: .next
        case .pinch, .neutral, .uncertain: nil
        }
    }
}

public struct HandGestureRecognizer: Sendable {
    public enum Feedback: Equatable, Sendable {
        case holding(Double), recognized, repeating
    }

    private struct HeldPose: Sendable {
        let pose: HandPose
        let since: TimeInterval
        var lastSeen: TimeInterval
    }

    private static let readyDuration = 0.30
    private static let holdDuration = 0.40
    private static let repeatDelay = 1.00
    private static let repeatInterval = 0.80
    private static let releaseDuration = 0.18
    private static let sampleGap = 0.18
    private static let trackingTimeout = 0.45

    private var ready = false
    private var trackingSince: TimeInterval?
    private var lastTracked: TimeInterval?
    private var candidate: HeldPose?
    private var firedNavigation: HandNavigation?
    private var nextRepeatAt: TimeInterval?
    private var pinchLatched = false
    private var pinchReleaseSince: TimeInterval?

    public init() {}

    public mutating func receive(_ pose: HandPose?, pinchOpen: Bool = false, at time: TimeInterval) -> HandGesture? {
        if let lastTracked, time - lastTracked > Self.trackingTimeout {
            self.lastTracked = nil
            trackingSince = nil
            candidate = nil
            nextRepeatAt = nil
            pinchReleaseSince = nil
            if ready {
                ready = false
                return .resting
            }
        }

        if let candidate, time - candidate.lastSeen > Self.sampleGap {
            self.candidate = nil
        }
        guard let pose else {
            pinchReleaseSince = nil
            return nil
        }

        if let lastTracked, time - lastTracked > Self.sampleGap {
            trackingSince = nil
            pinchReleaseSince = nil
        }
        lastTracked = time
        let trackedFrom = trackingSince ?? time
        trackingSince = trackedFrom
        if pinchLatched && pinchOpen {
            let openedAt = pinchReleaseSince ?? time
            pinchReleaseSince = openedAt
            if time - openedAt >= Self.releaseDuration {
                pinchLatched = false
                pinchReleaseSince = nil
            }
        } else {
            pinchReleaseSince = nil
        }

        // A briefly obscured fingertip can interrupt classification without releasing a held gesture.
        if pose != .uncertain {
            if candidate?.pose == pose {
                candidate?.lastSeen = time
            } else {
                candidate = HeldPose(pose: pose, since: time, lastSeen: time)
            }
        }

        if !ready {
            guard time - trackedFrom >= Self.readyDuration else { return nil }
            ready = true
            return .ready
        }

        guard let candidate, candidate.pose == pose else { return nil }
        let duration = time - candidate.since
        if pose == .neutral {
            if duration >= Self.releaseDuration {
                firedNavigation = nil
                nextRepeatAt = nil
            }
            return nil
        }
        if pose == .pinch {
            guard !pinchLatched, duration >= Self.holdDuration else { return nil }
            pinchLatched = true
            firedNavigation = nil
            nextRepeatAt = nil
            return .pinch
        }
        guard let direction = pose.navigation, duration >= Self.holdDuration else { return nil }
        if firedNavigation == direction {
            guard let nextRepeatAt, time >= nextRepeatAt else { return nil }
            self.nextRepeatAt = time + Self.repeatInterval
            return .navigate(direction, isRepeat: true)
        }
        firedNavigation = direction
        nextRepeatAt = time + Self.repeatDelay
        return .navigate(direction)
    }

    public func feedback(for pose: HandPose, at time: TimeInterval) -> Feedback? {
        if pose == .pinch {
            if pinchLatched { return .recognized }
        } else if let direction = pose.navigation {
            if firedNavigation == direction {
                return nextRepeatAt == nil ? .recognized : .repeating
            }
        } else {
            return nil
        }
        guard let candidate, candidate.pose == pose else { return nil }
        return .holding(min(1, (time - candidate.since) / Self.holdDuration))
    }
}

public struct GestureTaskSelection: Sendable {
    public private(set) var id: UUID?

    public init() {}

    public mutating func reconcile(in ids: [UUID]) {
        if let id, !ids.contains(id) { self.id = nil }
    }

    public mutating func selectFirstIfNeeded(in ids: [UUID]) {
        reconcile(in: ids)
        if id == nil { id = ids.first }
    }

    public mutating func move(_ direction: HandNavigation, in ids: [UUID]) {
        guard let id, let index = ids.firstIndex(of: id) else {
            self.id = ids.first
            return
        }
        let next = index + (direction == .previous ? -1 : 1)
        if ids.indices.contains(next) { self.id = ids[next] }
    }
}
