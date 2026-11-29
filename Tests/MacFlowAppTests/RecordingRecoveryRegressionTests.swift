import AVFoundation
import XCTest
@testable import MacFlowApp

@MainActor
final class RecordingRecoveryRegressionTests: XCTestCase {
    func testPauseClockPreservesSilentVideoGapsAndRejectsSamplesFromTwoPauses() {
        func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 48_000) }
        var clock = CapturePauseClock()
        let videoOrigin = time(100)
        let lastFrameBeforeStaticPeriod = time(102)
        XCTAssertTrue(clock.accepts(lastFrameBeforeStaticPeriod))
        clock.setPaused(true, at: time(110))
        XCTAssertFalse(clock.accepts(time(111)))
        clock.setPaused(false, at: time(113))
        XCTAssertFalse(clock.accepts(time(112.99)))
        XCTAssertTrue(clock.accepts(time(113.02)))
        let audioAfterResume = time(113.02) - videoOrigin - clock.removedDuration
        XCTAssertEqual(audioAfterResume.seconds, 10.02, accuracy: 0.0001)
        XCTAssertGreaterThan(audioAfterResume, time(9.99))

        clock.setPaused(true, at: time(120))
        clock.setPaused(false, at: time(122))
        XCTAssertFalse(clock.accepts(time(121.99)))
        XCTAssertEqual(clock.removedDuration.seconds, 5, accuracy: 0.0001)
        XCTAssertEqual((time(122.02) - videoOrigin - clock.removedDuration).seconds, 17.02, accuracy: 0.0001)
    }
}
