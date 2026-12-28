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
        let model = testModel()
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

    /// The picture is one layer that moves between views, so it must still be there after another tab was open.
    func testPictureReturnsAfterAnotherTab() throws {
        do {
            let model = testModel()
            let host = NSHostingView(rootView: AnyView(Screen(tab: "record").environment(model)))
            let window = show(host, CGSize(width: 1040, height: 700))
            defer { window.close() }
            let layer = model.pipeline.preview.layer
            func hasPicture() -> Bool {
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                func find(_ view: NSView) -> Bool {
                    if view.layer === layer { return true }
                    for child in view.subviews where find(child) { return true }
                    return false
                }
                return find(host) && layer.superlayer != nil
            }
            XCTAssertTrue(hasPicture())
            for tab in ["library", "schedule"] {
                host.rootView = AnyView(Screen(tab: tab).environment(model))
                XCTAssertFalse(hasPicture(), tab)
                host.rootView = AnyView(Screen(tab: "record").environment(model))
                XCTAssertTrue(hasPicture(), "after \(tab)")
            }
        }
    }

    /// Draws screens that the smoke test can't open, in light and dark. The build keeps the pictures.
    func testDrawsInLightAndDark() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["Marcellus-Regular", "JosefinSans-SemiBold"] {
            CTFontManagerRegisterFontsForURL(project.appendingPathComponent("Resources/Fonts/\(name).ttf") as CFURL, .process, nil)
            XCTAssertNotNil(NSFont(name: name, size: 20), "the font \(name) has the name that the app uses")
        }
        let folder = project.appendingPathComponent("build/screenshots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let model = testModel()
            var recording = Recording(startedAt: Date(), serviceName: "Sunday Service", details: SermonDetails(), folderPath: folder.path, baseName: "None")
            recording.details.title = "The Good Shepherd"
            recording.details.speaker = "Guest Speaker"
            recording.duration = 3600
            model.schedule.weekly = [WeeklyService(name: "Sunday Service", weekday: 1, start: TimeOfDay(9), end: TimeOfDay(10, 30))]
            defer { model.schedule.weekly = [] }
            let screens: [(String, CGSize, AnyView)] = [
                ("window", CGSize(width: 1040, height: 760), AnyView(ContentView())),
                ("schedule", CGSize(width: 1040, height: 680), AnyView(Screen(tab: "schedule").branded())),
                ("settings", CGSize(width: 600, height: 620), AnyView(SettingsView())),
                ("trim", CGSize(width: 900, height: 660), AnyView(TrimView(recording: recording))),
                ("details", CGSize(width: 440, height: 260), AnyView(DetailsEditor(recording: recording))),
                ("integrations", CGSize(width: 600, height: 560), AnyView(IntegrationsSettings().branded())),
            ]
            for (name, size, view) in screens {
                var brightness: [CGFloat] = []
                for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                    let host = NSHostingView(rootView: view.environment(model))
                    let window = show(host, size, appearance)
                    defer { window.close() }
                    let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: image)
                    try image.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name)-\(appearance == .aqua ? "light" : "dark").png"))
                    // The page's own color, near the bottom left corner.
                    brightness.append(try XCTUnwrap(image.colorAt(x: 6, y: image.pixelsHigh - 6)?.usingColorSpace(.sRGB)).brightnessComponent)
                }
                XCTAssertGreaterThan(brightness[0], 0.8, "\(name) in light")
                XCTAssertLessThan(brightness[1], 0.3, "\(name) in dark")
            }
        }
    }

    private func show(_ host: NSView, _ size: CGSize, _ appearance: NSAppearance.Name = .aqua) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        host.layoutSubtreeIfNeeded()
        return window
    }

    /// One folder for all tests, because the shared model reads its place only once.
    nonisolated private static let data = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override class func tearDown() {
        try? FileManager.default.removeItem(at: data)
        super.tearDown()
    }

    private func testModel() -> AppModel {
        setenv("SERMONRECORD_DATA", Self.data.path, 1)
        _ = NSApplication.shared
        let model = AppModel.shared
        XCTAssertTrue(FileManager.default.fileExists(atPath: Self.data.path), "doesn't touch the real settings")
        return model
    }
}
