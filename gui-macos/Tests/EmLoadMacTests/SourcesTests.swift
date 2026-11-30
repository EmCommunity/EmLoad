import XCTest
@testable import EmLoadMac

final class SourcesTests: XCTestCase {
    func testRemovedBuiltInIDsRoundTrip() {
        let suiteName = "EmLoadSourcesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        XCTAssertTrue(AppSources.removedBuiltInIDs(defaults: defaults).isEmpty)

        AppSources.saveRemovedBuiltInIDs(["utm", "altstore"], defaults: defaults)
        XCTAssertEqual(AppSources.removedBuiltInIDs(defaults: defaults), ["utm", "altstore"])

        AppSources.saveRemovedBuiltInIDs([], defaults: defaults)
        XCTAssertTrue(AppSources.removedBuiltInIDs(defaults: defaults).isEmpty)
    }
}
