import JNCore

final class SmokeTests: XCTestCase {
    func testVersion() { XCTAssertEqual(JNVersion.appName, "JN-Router") }
}
