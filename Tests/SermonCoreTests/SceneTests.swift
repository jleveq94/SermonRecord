import XCTest
import PixelOps
@testable import SermonCore

final class SceneTests: XCTestCase {
    let a = UUID(), b = UUID(), c = UUID()
    let hd = PixelSize(1920, 1080), uhd = PixelSize(3840, 2160)

    func testPictureInPictureStaysInsideForEveryChoice() {
        for canvas in [hd, uhd, PixelSize(1280, 720), PixelSize(720, 486)] {
            for inset in [hd, uhd, PixelSize(1080, 1920), PixelSize(1024, 768), PixelSize(1366, 767)] {
                for corner in InsetCorner.allCases { for size in InsetSize.allCases { for mode in LayoutMode.allCases {
                    var s = SceneLayout(); s.mode = mode; s.corner = corner; s.size = size
                    let r = s.arrange(canvas: canvas, main: hd, inset: inset)
                    for p in [r.main, r.inset].compactMap({ $0 }) {
                        XCTAssertGreaterThanOrEqual(min(p.x, p.y), 0)
                        XCTAssertLessThanOrEqual(p.x + p.width, canvas.width); XCTAssertLessThanOrEqual(p.y + p.height, canvas.height)
                        XCTAssertEqual([p.x % 2, p.y % 2, p.width % 2, p.height % 2], [0, 0, 0, 0])
                    }
                } } }
            }
        }
        var s = SceneLayout(); s.mode = .pictureInPicture; s.corner = .bottomRight
        let r = s.arrange(canvas: hd, main: hd, inset: uhd)
        XCTAssertEqual(r.main, PixelRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertGreaterThan(r.inset!.x, 960); XCTAssertGreaterThan(r.inset!.y, 540)
        XCTAssertEqual(Double(r.inset!.width) / Double(r.inset!.height), 16 / 9, accuracy: 0.02)
        s.mode = .sideBySide
        let side = s.arrange(canvas: hd, main: hd, inset: hd)
        XCTAssertEqual(side.main, PixelRect(x: 0, y: 270, width: 960, height: 540))
        XCTAssertEqual(side.inset, PixelRect(x: 960, y: 270, width: 960, height: 540))
    }

    func testChoosingSources() {
        var s = SceneLayout()
        s.normalize(sources: [a, b, c])
        XCTAssertEqual([s.main, s.inset], [a, b])
        s.mode = .pictureInPicture
        s.setMain(b); XCTAssertEqual([s.main, s.inset], [b, a])
        s.setMain(c); XCTAssertEqual([s.main, s.inset], [c, a])
        s.setInset(c); XCTAssertEqual([s.main, s.inset], [a, c])
        s.swap(); XCTAssertEqual([s.main, s.inset], [c, a])
        s.normalize(sources: [a]); XCTAssertEqual(s.main, a); XCTAssertNil(s.inset); XCTAssertEqual(s.mode, .single)
        s.normalize(sources: []); XCTAssertNil(s.main)
    }

    func testPlacingPixels() {
        var image = [UInt8](repeating: 0, count: 8 * 4) // 4 x 4 pixels, UYVY
        sr_fill_uyvy(&image, 8, 0, 0, 4, 4, 16)
        XCTAssertEqual(image[0...3], [128, 16, 128, 16])
        sr_place_uyvy(&image, 8, 2, 1, [1, 2, 3, 4, 9, 9, 5, 6, 7, 8, 9, 9], 6, 2, 2)
        XCTAssertEqual(Array(image[12..<16]), [1, 2, 3, 4]); XCTAssertEqual(Array(image[20..<24]), [5, 6, 7, 8])
        XCTAssertEqual(Array(image[8..<12]), [128, 16, 128, 16]); XCTAssertEqual(Array(image[24..<32]), [128, 16, 128, 16, 128, 16, 128, 16])
    }

    func testCommands() throws {
        func parse(_ s: String) throws -> RemoteCommand { try RemoteCommand.parse(Data(s.utf8)) }
        XCTAssertEqual(try parse(#"{"cmd":"layout","value":"pip"}"#), .setLayout(.pictureInPicture))
        XCTAssertEqual(try parse(#"{"cmd":"main_source","source":2}"#), .setMainSource(2))
        XCTAssertEqual(try parse(#"{"cmd":"inset_corner","value":"top_left"}"#), .setCorner(.topLeft))
        XCTAssertThrowsError(try parse(#"{"cmd":"layout","value":"spin"}"#))
        XCTAssertThrowsError(try parse(#"{"cmd":"main_source"}"#))
    }
}

final class EventLogTests: XCTestCase {
    func testWritesRotatesAndRedacts() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = EventLog(folder: folder, limit: 1000)
        for i in 0..<100 { log.write("test", "line \(i)\nsecond") }
        let text = log.contents()
        XCTAssertTrue(text.contains("[test] line 99 | second"))
        XCTAssertFalse(text.contains("line 0 "))
        XCTAssertLessThan(text.utf8.count, 2300)
        XCTAssertTrue(EventLog(folder: folder).contents().contains("line 99")) // survives a restart
        XCTAssertEqual(EventLog.redact("/Users/pat/Movies/a.mov", home: "/Users/pat"), "~/Movies/a.mov")
    }
}
