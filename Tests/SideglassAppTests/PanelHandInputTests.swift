import SideglassCore
import XCTest
@testable import Sideglass

final class PanelHandInputTests: XCTestCase {
    @MainActor
    func testDeniedPermissionNeverStartsCapture() async throws {
        let factory = CaptureFactory()
        let input = PanelHandInput(authorize: { false }, makeCapture: factory.make)
        XCTAssertEqual(input.state, .off)
        input.toggle()
        try await waitUntil { input.state == .denied }
        XCTAssertTrue(factory.sessions.isEmpty)
        input.stop()
        XCTAssertEqual(input.state, .off)
    }

    @MainActor
    func testClosingWhilePermissionIsPendingDiscardsTheLateGrant() async throws {
        let factory = CaptureFactory()
        let permission = TestPermission()
        let input = PanelHandInput(authorize: permission.request, makeCapture: factory.make)
        input.toggle()
        try await waitUntil { permission.continuation != nil }
        input.stop()
        permission.continuation?.resume(returning: true)
        try await waitUntil { permission.didReturn }
        XCTAssertEqual(input.state, .off)
        XCTAssertTrue(factory.sessions.isEmpty)
    }

    @MainActor
    func testStoppingDropsEventsFromOldCameraAndDisconnectionStopsNewCamera() async throws {
        let factory = CaptureFactory()
        let input = PanelHandInput(authorize: { true }, makeCapture: factory.make)
        var gestures: [HandGesture] = []
        let subscription = input.gestures.sink { gestures.append($0) }

        input.toggle()
        try await waitUntil { input.state == .waiting }
        let first = try XCTUnwrap(factory.sessions.first)
        first.emit(.tracking(HandTrackingFrame(time: 1), gesture: .ready))
        try await waitUntil { input.state == .ready }
        input.stop()
        XCTAssertEqual(first.stopCount, 1)

        input.toggle()
        try await waitUntil { input.state == .waiting }
        let second = try XCTUnwrap(factory.sessions.last)
        first.emit(.tracking(HandTrackingFrame(time: 2), gesture: .pinch))
        second.emit(.tracking(nil, gesture: .ready))
        try await waitUntil { input.state == .ready }
        XCTAssertEqual(gestures, [.ready, .ready])

        second.emit(.unavailable)
        try await waitUntil { input.state == .unavailable }
        XCTAssertEqual(second.stopCount, 1)
        withExtendedLifetime(subscription) {}
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw WaitError.conditionFailed
    }

    private enum WaitError: Error {
        case conditionFailed
    }
}

@MainActor
private final class TestPermission {
    var continuation: CheckedContinuation<Bool, Never>?
    var didReturn = false

    func request() async -> Bool {
        let granted = await withCheckedContinuation { continuation = $0 }
        didReturn = true
        return granted
    }
}

@MainActor
private final class CaptureFactory {
    private(set) var sessions: [TestCapture] = []

    func make(_ emit: @escaping @Sendable (HandCaptureEvent) -> Void) -> any HandCapture {
        let capture = TestCapture(emit: emit)
        sessions.append(capture)
        return capture
    }
}

@MainActor
private final class TestCapture: HandCapture {
    let emit: @Sendable (HandCaptureEvent) -> Void
    private(set) var stopCount = 0

    init(emit: @escaping @Sendable (HandCaptureEvent) -> Void) { self.emit = emit }

    func start() { emit(.started) }
    func stop() { stopCount += 1 }
}
