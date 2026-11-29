import XCTest
@testable import Sero

/// The free update check (ReleaseCheck.swift): GitHub's latest tag against
/// this version, and the notice it shows. No network.
final class ReleaseCheckTests: XCTestCase {
    func testTagsCompareAsVersionsNotText() {
        XCTAssertTrue(ReleaseVersion.isNewer("v1.2.0", than: "1.1.0"))
        XCTAssertTrue(ReleaseVersion.isNewer("v1.10.0", than: "1.9.2"), "10 is more than 9, though \"1\" sorts first")
        XCTAssertTrue(ReleaseVersion.isNewer("2.0", than: "1.99.99"))
        XCTAssertTrue(ReleaseVersion.isNewer("V1.2.1", than: "1.2"))
        XCTAssertFalse(ReleaseVersion.isNewer("v1.2.0", than: "1.2.0"))
        XCTAssertFalse(ReleaseVersion.isNewer("v1.2", than: "1.2.0"), "missing parts count as 0")
        XCTAssertFalse(ReleaseVersion.isNewer("v1.1.9", than: "1.2.0"))
        XCTAssertFalse(ReleaseVersion.isNewer("v1.3.0", than: "dev"), "a build without a version is never told to update")
        XCTAssertFalse(ReleaseVersion.isNewer("nightly", than: "1.2.0"))
        XCTAssertEqual(ReleaseVersion.parts("v1.3.0-beta.1"), [1, 3, 0])
        XCTAssertNil(ReleaseVersion.parts("v1..2"))
    }

    func testGitHubsAnswerIsReadAndItsPageKeptOnGitHub() {
        let answer = #"{"tag_name": "v1.3.0", "html_url": "https://github.com/surajbagal/sero/releases/tag/v1.3.0", "draft": false}"#
        let found = ReleaseCheck.parse(Data(answer.utf8))
        XCTAssertEqual(found?.version, "1.3.0")
        XCTAssertEqual(found?.tag, "v1.3.0")
        XCTAssertEqual(found?.page.absoluteString, "https://github.com/surajbagal/sero/releases/tag/v1.3.0")

        let elsewhere = #"{"tag_name": "v1.3.0", "html_url": "https://example.com/sero.dmg"}"#
        XCTAssertEqual(ReleaseCheck.parse(Data(elsewhere.utf8))?.page, ReleaseCheck.releases, "a tab only ever opens on GitHub")
        XCTAssertNil(ReleaseCheck.parse(Data(#"{"message": "Not Found"}"#.utf8)))
        XCTAssertNil(ReleaseCheck.parse(Data("rate limited".utf8)))
    }

    func testNoticeShowsANewerReleaseUntilPutAway() {
        let found = ReleaseCheck.Found(version: "1.3.0", tag: "v1.3.0", page: ReleaseCheck.releases)
        XCTAssertEqual(UpdateNotice.shown(released: found, on: true, hiddenTag: "")?.kind, .released)
        XCTAssertNil(UpdateNotice.shown(released: found, on: false, hiddenTag: ""), "switched off")
        XCTAssertNil(UpdateNotice.shown(released: found, on: true, hiddenTag: "v1.3.0"), "put away")
        XCTAssertNotNil(UpdateNotice.shown(released: found, on: true, hiddenTag: "v1.2.0"), "a later one shows again")
        XCTAssertNil(UpdateNotice.shown(released: nil, on: true, hiddenTag: ""))
        XCTAssertEqual(UpdateNotice.button(.released), "Download")
    }
}
