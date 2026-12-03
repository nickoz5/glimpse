import XCTest
@testable import Glimpse

final class CameraErrorTests: XCTestCase {
    func testEveryErrorHasTitleAndMessage() {
        for error in [CameraError.accessDenied, .noDevicesFound, .deviceUnavailable] {
            XCTAssertFalse(error.title.isEmpty)
            XCTAssertFalse(error.message.isEmpty)
        }
    }

    func testOnlyAccessDeniedIsPermissionError() {
        XCTAssertTrue(CameraError.accessDenied.isPermissionError)
        XCTAssertFalse(CameraError.noDevicesFound.isPermissionError)
        XCTAssertFalse(CameraError.deviceUnavailable.isPermissionError)
    }
}

final class RecordingErrorTests: XCTestCase {
    func testEveryErrorHasTitleAndMessage() {
        for error in [RecordingError.microphoneAccessDenied, .noMicrophone, .recordingFailed] {
            XCTAssertFalse(error.title.isEmpty)
            XCTAssertFalse(error.message.isEmpty)
        }
    }

    func testOnlyMicrophoneDeniedIsPermissionError() {
        XCTAssertTrue(RecordingError.microphoneAccessDenied.isPermissionError)
        XCTAssertFalse(RecordingError.noMicrophone.isPermissionError)
        XCTAssertFalse(RecordingError.recordingFailed.isPermissionError)
    }
}
