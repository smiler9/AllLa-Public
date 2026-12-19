import XCTest

@testable import AllLaPublic

final class AllLaPublicTests: XCTestCase {
  func testProjectBoundaryAllowsOnlyProjectAndDescendants() {
    XCTAssertTrue(CodexHistory.isWithinProject("/tmp/demo", project: "/tmp/demo"))
    XCTAssertTrue(CodexHistory.isWithinProject("/tmp/demo/child", project: "/tmp/demo"))
    XCTAssertFalse(CodexHistory.isWithinProject("/tmp/demonstration", project: "/tmp/demo"))
    XCTAssertFalse(CodexHistory.isWithinProject("/tmp/other", project: "/tmp/demo"))
  }
}
