import XCTest
@testable import SideglassCore

final class HandGesturesTests: XCTestCase {
    func testSteadyTrackingArmsWithoutOpenPalmAndAcceptsFirstPose() {
        var recognizer = HandGestureRecognizer()
        for time in [0.0, 0.1, 0.2] {
            XCTAssertNil(recognizer.receive(.oneFinger, at: time))
        }
        XCTAssertEqual(recognizer.receive(.oneFinger, at: 0.31), .ready)
        guard case .holding(let progress) = recognizer.feedback(for: .oneFinger, at: 0.31) else {
            return XCTFail("The pose should still be confirming after tracking arms")
        }
        XCTAssertEqual(progress, 0.775, accuracy: 0.001)
        XCTAssertEqual(recognizer.receive(.oneFinger, at: 0.41), .navigate(.previous))
        XCTAssertEqual(recognizer.feedback(for: .oneFinger, at: 0.41), .repeating)
    }

    func testHoldingEitherNavigationPoseRepeatsAndNeutralHandStopsIt() {
        for (pose, direction) in [(HandPose.victory, HandNavigation.next), (.oneFinger, .previous)] {
            var recognizer = armedRecognizer()
            for time in [0.4, 0.5, 0.6, 0.7] {
                XCTAssertNil(recognizer.receive(pose, at: time))
            }
            XCTAssertEqual(recognizer.receive(pose, at: 0.81), .navigate(direction))
            for time in [0.91, 1.01, 1.11, 1.21, 1.31, 1.41, 1.51, 1.61, 1.71, 1.80] {
                XCTAssertNil(recognizer.receive(pose, at: time))
            }
            XCTAssertEqual(recognizer.receive(pose, at: 1.82), .navigate(direction, isRepeat: true))
            for time in [1.92, 2.02, 2.12, 2.22, 2.32, 2.42, 2.52, 2.61] {
                XCTAssertNil(recognizer.receive(pose, at: time))
            }
            XCTAssertEqual(recognizer.receive(pose, at: 2.63), .navigate(direction, isRepeat: true))
            for time in [2.73, 2.83, 2.94, 3.04] {
                XCTAssertNil(recognizer.receive(.neutral, at: time))
            }
            for time in [3.14, 3.24, 3.34, 3.44] {
                XCTAssertNil(recognizer.receive(pose, at: time))
            }
            XCTAssertEqual(recognizer.receive(pose, at: 3.55), .navigate(direction))
        }
    }

    func testSwitchingToPinchDoesNotFireTransientOneFingerPose() {
        var recognizer = armedRecognizer()
        for (pose, time) in [(HandPose.oneFinger, 0.40), (.oneFinger, 0.51), (.pinch, 0.61),
                             (.pinch, 0.71), (.pinch, 0.81), (.pinch, 0.91)] {
            XCTAssertNil(recognizer.receive(pose, at: time))
        }
        XCTAssertEqual(recognizer.receive(.pinch, at: 1.02), .pinch)
        XCTAssertNil(recognizer.receive(.pinch, at: 1.14))
    }

    func testUnknownPosePausesContinuousNavigationUntilThePoseIsSteadyAgain() {
        var recognizer = armedRecognizer()
        for time in [0.4, 0.5, 0.6, 0.7] {
            XCTAssertNil(recognizer.receive(.victory, at: time))
        }
        XCTAssertEqual(recognizer.receive(.victory, at: 0.81), .navigate(.next))
        for time in [0.91, 1.01, 1.11] {
            XCTAssertNil(recognizer.receive(.uncertain, at: time))
        }
        for time in [1.21, 1.31, 1.41, 1.51, 1.61, 1.71, 1.80] {
            XCTAssertNil(recognizer.receive(.victory, at: time))
        }
        XCTAssertEqual(recognizer.receive(.victory, at: 1.82), .navigate(.next, isRepeat: true))
    }

    func testHeldPinchDoesNotRepeatAndOpeningTwoFingersReleasesIt() {
        var recognizer = armedRecognizer()
        for time in [0.4, 0.5, 0.6, 0.7] {
            XCTAssertNil(recognizer.receive(.pinch, at: time))
        }
        XCTAssertEqual(recognizer.receive(.pinch, at: 0.81), .pinch)
        for time in [0.91, 1.01, 1.11, 1.21, 1.31, 1.41, 1.51, 1.61] {
            XCTAssertNil(recognizer.receive(.pinch, at: time))
        }
        for time in [1.71, 1.81, 1.92] {
            XCTAssertNil(recognizer.receive(.uncertain, pinchOpen: true, at: time))
        }
        for time in [2.02, 2.12, 2.22, 2.32] {
            XCTAssertNil(recognizer.receive(.pinch, at: time))
        }
        XCTAssertEqual(recognizer.receive(.pinch, at: 2.43), .pinch)
    }

    func testLosingHandClearsPendingCommandAndRequiresTrackingAgain() {
        var recognizer = armedRecognizer()
        XCTAssertNil(recognizer.receive(.pinch, at: 0.41))
        XCTAssertNil(recognizer.receive(.pinch, at: 0.51))
        XCTAssertNil(recognizer.receive(nil, at: 0.61))
        XCTAssertEqual(recognizer.receive(nil, at: 0.98), .resting)
        for time in [1.05, 1.16, 1.27] {
            XCTAssertNil(recognizer.receive(.pinch, at: time))
        }
        XCTAssertEqual(recognizer.receive(.pinch, at: 1.37), .ready)
        XCTAssertEqual(recognizer.receive(.pinch, at: 1.47), .pinch)
    }

    func testSelectionFollowsTaskIdentityAfterReorderAndClearsAfterRemoval() {
        let first = UUID(), second = UUID(), third = UUID()
        var selection = GestureTaskSelection()
        selection.selectFirstIfNeeded(in: [first, second, third])
        selection.move(.next, in: [first, second, third])
        XCTAssertEqual(selection.id, second)
        selection.reconcile(in: [second, first, third])
        XCTAssertEqual(selection.id, second)
        selection.move(.previous, in: [second, first, third])
        XCTAssertEqual(selection.id, second)
        selection.reconcile(in: [first, third])
        XCTAssertNil(selection.id)
        selection.move(.next, in: [first, third])
        XCTAssertEqual(selection.id, first)
    }

    private func armedRecognizer() -> HandGestureRecognizer {
        var recognizer = HandGestureRecognizer()
        for time in [0.0, 0.1, 0.2] {
            XCTAssertNil(recognizer.receive(.neutral, at: time))
        }
        XCTAssertEqual(recognizer.receive(.neutral, at: 0.31), .ready)
        return recognizer
    }
}
