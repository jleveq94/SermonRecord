import AppKit
import SermonCore
import SwiftUI
import XCTest
@testable import SermonRecord

@MainActor final class ViewTests: XCTestCase {
    /// A button that grows with its text would make the picture beside it smaller.
    func testSoundLevelButtonKeepsItsSize() {
        func size(_ level: Int, _ isMuted: Bool = false) -> CGSize {
            NSHostingView(rootView: Button {} label: { SoundLevelLabel(level: level, isMuted: isMuted) }.controlSize(.small)).fittingSize
        }
        let usual = size(0)
        XCTAssertGreaterThan(usual.width, 20)
        for level in AudioGain.range { XCTAssertEqual(size(level), usual, "at \(level) dB") }
        XCTAssertEqual(size(0, true), usual, "muted")
    }

    /// Lays out the real Record tab, and measures the picture while things change around it.
    func testPictureKeepsItsSize() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        setenv("SERMONRECORD_DATA", folder.path, 1)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = NSApplication.shared
        let model = AppModel.shared
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "doesn't touch the real settings")
        for size in [CGSize(width: 860, height: 620), CGSize(width: 1040, height: 760)] {
            let host = NSHostingView(rootView: RecordView().environment(model))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            func picture() throws -> CGRect {
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                host.layoutSubtreeIfNeeded()
                func find(_ view: NSView) -> NSView? {
                    if view.layer === model.pipeline.preview.layer { return view }
                    for child in view.subviews { if let found = find(child) { return found } }
                    return nil
                }
                let view = try XCTUnwrap(find(host))
                return view.convert(view.bounds, to: host)
            }
            let usual = try picture()
            XCTAssertGreaterThan(usual.width, 600)
            XCTAssertGreaterThan(usual.height, 200)

            model.issues = [
                HealthIssue(id: "audio", severity: .critical, title: "No sound", advice: String(repeating: "A long explanation of what to do. ", count: 8)),
                HealthIssue(id: "disk", severity: .warning, title: "Disk space is low", advice: "There is room for about 1.0 more hours of recording."),
                HealthIssue(id: "backup", severity: .warning, title: "Backup is waiting", advice: "The drive isn't connected."),
            ]
            XCTAssertEqual(try picture(), usual, "with warnings")
            model.issues = []
            XCTAssertEqual(try picture(), usual, "without warnings")
            model.settings.soundLevel = 24
            XCTAssertEqual(try picture(), usual, "louder")
            model.setMuted(true)
            XCTAssertEqual(try picture(), usual, "muted")
            model.setMuted(false)
            model.settings.soundLevel = 0

            model.settings.sources.append(SourceConfig(name: "Slides"))
            let withSources = try picture()
            XCTAssertLessThan(withSources.height, usual.height, "measures the picture as it is on screen")
            for mode in LayoutMode.allCases {
                model.settings.scene.mode = mode
                XCTAssertEqual(try picture(), withSources, "layout \(mode)")
            }
            model.settings.sources.removeLast()
            window.close()
        }
    }
}
