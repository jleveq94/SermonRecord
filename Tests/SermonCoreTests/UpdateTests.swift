import XCTest
@testable import SermonCore

final class UpdateTests: XCTestCase {
    private func release(_ tag: String, name: String? = nil, files: [String] = ["SermonRecord.zip", "SermonRecord.dmg"], state: String = "uploaded",
                         draft: Bool = false, prerelease: Bool = false, site: String = "https://github.com/jleveq94/SermonRecord/releases") -> [String: Any] {
        ["tag_name": tag, "name": name ?? "\(tag): Something new", "html_url": "\(site)/tag/\(tag)", "draft": draft, "prerelease": prerelease, "body": "Notes",
         "assets": files.map { ["name": $0, "state": state, "browser_download_url": "\(site)/download/\(tag)/\($0)"] as [String: Any] }]
    }

    private func newest(_ releases: [[String: Any]]) throws -> AppUpdate? {
        try AppUpdate.newest(in: JSONSerialization.data(withJSONObject: releases))
    }

    func testComparesVersionsByNumber() throws {
        func version(_ text: String) throws -> AppVersion { try XCTUnwrap(AppVersion(text), text) }
        XCTAssertLessThan(try version("1.9.0"), try version("v1.10.0"))
        XCTAssertLessThan(try version("1.9.9"), try version("2.0"))
        XCTAssertLessThan(try version("0.0.0"), try version("1.1.1"))
        XCTAssertEqual(try version("V1.2"), try version("1.2.0"))
        XCTAssertEqual(try version("v1.10.0").description, "1.10.0")
        for text in ["", "v", "1", "1.2.3.4", "1..2", "next", "1.-2.0"] { XCTAssertNil(AppVersion(text), text) }
    }

    func testFindsTheNewestVersion() throws {
        let found = try XCTUnwrap(newest([release("v1.9.0"), release("v1.10.0", name: "v1.10.0: Updates in Settings"), release("v1.8.0")]))
        XCTAssertEqual(found.version, AppVersion("1.10.0"))
        XCTAssertEqual(found.title, "Updates in Settings")
        XCTAssertEqual(found.diskImage.absoluteString, "https://github.com/jleveq94/SermonRecord/releases/download/v1.10.0/SermonRecord.dmg")
        XCTAssertEqual(found.page.absoluteString, "https://github.com/jleveq94/SermonRecord/releases/tag/v1.10.0")
    }

    /// A release is public for a while before its build has attached the files.
    func testWaitsForTheDiskImage() throws {
        XCTAssertEqual(try newest([release("v1.11.0", name: "", files: []), release("v1.10.0")])?.version, AppVersion("1.10.0"))
        XCTAssertEqual(try newest([release("v1.11.0", files: ["SermonRecord.zip"]), release("v1.10.0")])?.version, AppVersion("1.10.0"))
        XCTAssertEqual(try newest([release("v1.11.0", state: "starter"), release("v1.10.0")])?.version, AppVersion("1.10.0"))
        XCTAssertNil(try newest([release("v1.11.0", files: [])]))
        XCTAssertNil(try newest([]))
    }

    func testLeavesOutWhatShouldNotBeInstalled() throws {
        let others = [release("v3.0.0", draft: true), release("v3.0.0", prerelease: true), release("test"), release("v3.0.0", site: "https://example.com/releases"),
                      release("v3.0.0", site: "https://github.com/someone/else/releases")]
        XCTAssertEqual(try newest(others + [release("v1.10.0")])?.version, AppVersion("1.10.0"))
        XCTAssertThrowsError(try AppUpdate.newest(in: Data(#"{"message": "API rate limit exceeded"}"#.utf8)))
    }
}
