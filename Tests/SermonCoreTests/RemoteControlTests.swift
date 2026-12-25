import XCTest
@testable import SermonCore

final class RemoteControlTests: XCTestCase {
    func testParsing() throws {
        XCTAssertEqual(try RemoteCommand.parse(Data(#"{"cmd":"record_start"}"#.utf8)), .startRecording)
        XCTAssertEqual(try RemoteCommand.parse(Data(#"{"cmd":"hello","passcode":"12"}"#.utf8)), .hello(passcode: "12"))
        XCTAssertEqual(try RemoteCommand.parse(Data(#"{"cmd":"set_details","title":"Hope"}"#.utf8)), .setDetails(title: "Hope", speaker: nil, scripture: nil))
        XCTAssertThrowsError(try RemoteCommand.parse(Data(#"{"cmd":"format_disk"}"#.utf8)))
        XCTAssertThrowsError(try RemoteCommand.parse(Data("GET / HTTP/1.1".utf8)))
    }
    func testLines() {
        var b = LineBuffer()
        XCTAssertEqual(b.append(Data("ab".utf8)), [])
        XCTAssertEqual(b.append(Data("c\r\n\nde\nf".utf8)), [Data("abc".utf8), Data("de".utf8)])
        XCTAssertEqual(b.append(Data("\n".utf8)), [Data("f".utf8)])
        XCTAssertNil(b.append(Data(repeating: 65, count: 20_000)))
    }
    func testStateIsOneLine() throws {
        var s = RemoteState(); s.title = "a\nb"
        let line = RemoteReply.line(s)
        XCTAssertEqual(line.filter { $0 == 0x0A }.count, 1)
        XCTAssertEqual(try JSONDecoder().decode(RemoteState.self, from: line), s)
    }
}
