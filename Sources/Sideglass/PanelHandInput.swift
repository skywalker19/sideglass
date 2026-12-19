import AVFoundation
import Combine
import Observation
import SideglassCore
import Vision

enum HandCaptureEvent: Sendable {
    case started, unavailable, tracking(HandTrackingFrame?, gesture: HandGesture? = nil)
}

struct HandTrackingFrame: Sendable {
    enum Status: Sendable {
        case analysisFailed, noHand, multipleHands, incomplete, tooFar, pose(HandPose)
    }

    let time: TimeInterval
    var status: Status = .analysisFailed
    var feedback: HandGestureRecognizer.Feedback?
    var aspectRatio: CGFloat = 4.0 / 3
    // Coordinates match the user's mirror view. A missing joint breaks the line.
    var fingers: [[CGPoint?]] = []
}

@MainActor
@Observable
final class HandInputDiagnostics {
    struct Recognition {
        let gesture: HandGesture
        let count: Int
        var result: String?
    }

    private(set) var frame: HandTrackingFrame?
    private(set) var lastRecognition: Recognition?

    func update(_ frame: HandTrackingFrame) {
        self.frame = frame
    }

    func record(_ gesture: HandGesture) {
        guard gesture != .resting else { return }
        lastRecognition = Recognition(gesture: gesture, count: (lastRecognition?.count ?? 0) + 1)
    }

    func reportResult(_ result: String) {
        lastRecognition?.result = result
    }

    func reset() {
        frame = nil
        lastRecognition = nil
    }
}

protocol HandCapture: AnyObject {
    @MainActor func start()
    @MainActor func stop()
}

@MainActor
final class PanelHandInput: ObservableObject {
    enum State: Equatable {
        case off, starting, waiting, ready, denied, unavailable

        var isOn: Bool { self == .starting || isCapturing }
        var isCapturing: Bool { self == .waiting || self == .ready }
    }

    @Published private(set) var state = State.off
    let gestures = PassthroughSubject<HandGesture, Never>()
    let diagnostics = SideglassBuild.showsHandDiagnostics ? HandInputDiagnostics() : nil
    private let authorize: () async -> Bool
    private let makeCapture: (@escaping @Sendable (HandCaptureEvent) -> Void) -> any HandCapture
    private var capture: (any HandCapture)?
    private var runID: UUID?

    init(
        authorize: @escaping () async -> Bool = PanelHandInput.authorizeCamera,
        makeCapture: @escaping (@escaping @Sendable (HandCaptureEvent) -> Void) -> any HandCapture = {
            HandCameraCapture(onEvent: $0)
        }
    ) {
        self.authorize = authorize
        self.makeCapture = makeCapture
    }

    func toggle() {
        if state.isOn { stop(); return }
        let id = UUID()
        runID = id
        state = .starting
        Task { [weak self, authorize] in
            let allowed = await authorize()
            guard let self, runID == id else { return }
            guard allowed else {
                stop()
                state = .denied
                return
            }
            let capture = makeCapture { [weak self] event in
                Task { @MainActor in self?.receive(event, run: id) }
            }
            self.capture = capture
            capture.start()
        }
    }

    func stop() {
        runID = nil
        capture?.stop()
        capture = nil
        diagnostics?.reset()
        if state != .off { state = .off }
    }

    private static func authorizeCamera() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    private func receive(_ event: HandCaptureEvent, run id: UUID) {
        guard runID == id else { return }
        switch event {
        case .started:
            state = .waiting
        case .unavailable:
            stop()
            state = .unavailable
        case .tracking(let frame, let gesture):
            guard state.isCapturing else { return }
            if let frame { diagnostics?.update(frame) }
            guard let gesture else { return }
            if gesture == .ready { state = .ready }
            if gesture == .resting { state = .waiting }
            // The page records repeats that still belong to its active navigation.
            if !gesture.isRepeat { diagnostics?.record(gesture) }
            gestures.send(gesture)
        }
    }
}

private final class HandCameraCapture: NSObject, HandCapture, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    // The capture session, Vision request and recognizer are confined to this queue.
    private static let queue = DispatchQueue(label: "org.sideglass.hand-camera", qos: .userInitiated)
    private static let fingerJoints: [[VNHumanHandPoseObservation.JointName]] = [
        [.wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip],
        [.wrist, .indexMCP, .indexPIP, .indexDIP, .indexTip],
        [.wrist, .middleMCP, .middlePIP, .middleDIP, .middleTip],
        [.wrist, .ringMCP, .ringPIP, .ringDIP, .ringTip],
        [.wrist, .littleMCP, .littlePIP, .littleDIP, .littleTip],
    ]
    private let onEvent: @Sendable (HandCaptureEvent) -> Void
    private let request = VNDetectHumanHandPoseRequest()
    private var session: AVCaptureSession?
    private var failureObservers: [NSObjectProtocol] = []
    private var recognizer = HandGestureRecognizer()
    private var lastAnalysis = -Double.infinity

    init(onEvent: @escaping @Sendable (HandCaptureEvent) -> Void) {
        self.onEvent = onEvent
        super.init()
    }

    func start() {
        Self.queue.async { self.startOnCaptureQueue() }
    }

    func stop() {
        Self.queue.async {
            self.session?.stopRunning()
            self.session = nil
            self.failureObservers.forEach(NotificationCenter.default.removeObserver)
            self.failureObservers.removeAll()
        }
    }

    private func startOnCaptureQueue() {
        let builtIn = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified
        ).devices.first
        guard let camera = builtIn ?? AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera) else {
            onEvent(.unavailable)
            return
        }

        let session = AVCaptureSession()
        let output = AVCaptureVideoDataOutput()
        guard session.canAddInput(input), session.canAddOutput(output) else {
            onEvent(.unavailable)
            return
        }

        session.addInput(input)
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: Self.queue)
        session.addOutput(output)
        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        request.maximumHandCount = 2
        self.session = session
        let notifications = NotificationCenter.default
        failureObservers = [
            notifications.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) {
                [onEvent] _ in onEvent(.unavailable)
            },
            notifications.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: camera, queue: nil) {
                [onEvent] _ in onEvent(.unavailable)
            }
        ]
        session.startRunning()
        onEvent(session.isRunning ? .started : .unavailable)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard session != nil else { return }
        let time = ProcessInfo.processInfo.systemUptime
        guard time - lastAnalysis >= 1.0 / 16 else { return }
        lastAnalysis = time
        var frame = HandTrackingFrame(time: time)
        let sample = sample(from: buffer, tracking: &frame)
        let gesture = recognizer.receive(sample?.pose, pinchOpen: sample?.pinchOpen ?? false, at: time)
        if SideglassBuild.showsHandDiagnostics {
            if let sample { frame.feedback = recognizer.feedback(for: sample.pose, at: time) }
            onEvent(.tracking(frame, gesture: gesture))
        } else if let gesture {
            onEvent(.tracking(nil, gesture: gesture))
        }
    }

    private func sample(
        from buffer: CMSampleBuffer, tracking: inout HandTrackingFrame
    ) -> (pose: HandPose, pinchOpen: Bool)? {
        guard let pixels = CMSampleBufferGetImageBuffer(buffer),
              (try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform([request])) != nil
        else { return nil }
        let aspect = CGFloat(CVPixelBufferGetWidth(pixels)) / CGFloat(CVPixelBufferGetHeight(pixels))
        tracking.aspectRatio = aspect
        let hands = request.results ?? []
        guard let hand = hands.first else {
            tracking.status = .noHand
            return nil
        }
        guard hands.count == 1 else {
            tracking.status = .multipleHands
            return nil
        }
        tracking.status = .incomplete
        guard let points = try? hand.recognizedPoints(.all) else { return nil }
        let visibleJoints = points.filter { joint, point in
            switch joint {
            case .thumbTip, .indexTip, .middleTip, .ringTip, .littleTip:
                point.confidence >= 0.45
            default:
                point.confidence >= 0.35
            }
        }.mapValues {
            CGPoint(x: 1 - $0.location.x, y: $0.location.y)
        }
        if SideglassBuild.showsHandDiagnostics {
            tracking.fingers = Self.fingerJoints.map { finger in finger.map { visibleJoints[$0] } }
        }
        let classifier = HandPoseClassifier(joints: visibleJoints.mapValues {
            CGPoint(x: $0.x * aspect, y: $0.y)
        })
        switch classifier.classify() {
        case .incomplete:
            return nil
        case .tooFar:
            tracking.status = .tooFar
            return nil
        case .pose(let pose, let pinchOpen):
            tracking.status = .pose(pose)
            return (pose, pinchOpen)
        }
    }
}
