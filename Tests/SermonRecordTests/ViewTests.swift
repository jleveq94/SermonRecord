import SermonCore
import SwiftUI
import XCTest
@testable import SermonRecord

final class ViewTests: XCTestCase {
    /// A button that grows with its text would make the picture beside it smaller.
    @MainActor func testSoundLevelButtonKeepsItsSize() {
        func size(_ level: Int, _ isMuted: Bool = false) -> CGSize {
            NSHostingView(rootView: Button {} label: { SoundLevelLabel(level: level, isMuted: isMuted) }.controlSize(.small)).fittingSize
        }
        let usual = size(0)
        XCTAssertGreaterThan(usual.width, 20)
        for level in AudioGain.range { XCTAssertEqual(size(level), usual, "at \(level) dB") }
        XCTAssertEqual(size(0, true), usual, "muted")
    }
}
