import XCTest
@testable import Sideglass

final class HandPoseClassifierTests: XCTestCase {
    func testVisibleFingerSegmentsRecognizeVictoryWithoutWristOrAllFingertips() {
        XCTAssertEqual(
            HandPoseClassifier(joints: croppedVictory).classify(),
            .pose(.victory, pinchOpen: false)
        )
    }

    func testVisibleMiddleFingerBendDistinguishesOneFinger() {
        var joints = croppedVictory
        joints[.middleDIP] = CGPoint(x: 0.50, y: 0.58)
        XCTAssertEqual(HandPoseClassifier(joints: joints).classify(), .pose(.oneFinger, pinchOpen: false))
    }

    func testPinchAndReleaseWithCroppedPalm() {
        var joints = croppedVictory
        joints.removeValue(forKey: .middleMCP)
        joints[.thumbTip] = CGPoint(x: 0.41, y: 0.68)
        XCTAssertEqual(HandPoseClassifier(joints: joints).classify(), .pose(.pinch, pinchOpen: false))

        joints[.thumbTip] = CGPoint(x: 0.48, y: 0.69)
        XCTAssertEqual(HandPoseClassifier(joints: joints).classify(), .pose(.uncertain, pinchOpen: true))
    }

    func testSparseOrAmbiguousFingersDoNotTriggerNavigation() {
        XCTAssertEqual(
            HandPoseClassifier(joints: [.indexTip: CGPoint(x: 0.40, y: 0.69)]).classify(),
            .incomplete
        )
        var joints = croppedVictory
        joints.removeValue(forKey: .ringDIP)
        XCTAssertEqual(HandPoseClassifier(joints: joints).classify(), .pose(.uncertain, pinchOpen: false))
    }

    private var croppedVictory: [HandPoseClassifier.Joint: CGPoint] {
        [
            .indexPIP: CGPoint(x: 0.42, y: 0.61),
            .indexDIP: CGPoint(x: 0.41, y: 0.65),
            .indexTip: CGPoint(x: 0.40, y: 0.69),
            .middleMCP: CGPoint(x: 0.48, y: 0.54),
            .middlePIP: CGPoint(x: 0.49, y: 0.61),
            .middleDIP: CGPoint(x: 0.50, y: 0.65),
            .ringMCP: CGPoint(x: 0.53, y: 0.52),
            .ringPIP: CGPoint(x: 0.53, y: 0.57),
            .ringDIP: CGPoint(x: 0.52, y: 0.55),
        ]
    }
}
