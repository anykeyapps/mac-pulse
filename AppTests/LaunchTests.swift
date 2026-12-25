import XCTest

@testable import MacPulse

final class LaunchTests: XCTestCase {
    func testBundle() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "LSUIElement") as? Bool, true)
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.anykey.MacPulse")
        XCTAssertEqual(Bundle(for: LaunchTests.self).bundleIdentifier, "com.anykey.MacPulse.Tests")
    }
}
