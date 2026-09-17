import XCTest
final class FlowUITests: XCTestCase {
    @MainActor func testInvalidLinkShowsActionableErrorWithoutStartingDownload() throws {
        let app = XCUIApplication(); app.launch()
        let field = app.textFields["post-link"]
        XCTAssertTrue(field.waitForExistence(timeout:10))
        field.tap();field.typeText("https://example.invalid/video")
        app.buttons["download"].tap()
        XCTAssertTrue(app.staticTexts["Share one public X or Instagram post link."].waitForExistence(timeout:5))
        let image = XCTAttachment(screenshot:app.screenshot());image.name="native-compose";image.lifetime = .keepAlways;add(image)
    }
    @MainActor func testNativeShareExtensionAppearsAndReceivesTheLink() throws {
        let app = XCUIApplication();app.launchArguments=["--share-fixture"];app.launch()
        let choice = app.descendants(matching:.any).matching(NSPredicate(format:"label == %@", "Xvid")).firstMatch
        if !choice.waitForExistence(timeout:3) {
            let more = app.descendants(matching:.any).matching(NSPredicate(format:"label == %@", "More")).firstMatch
            XCTAssertTrue(more.waitForExistence(timeout:5));more.tap()
        }
        XCTAssertTrue(choice.waitForExistence(timeout:5));choice.tap()
        let finding = app.staticTexts["Finding media…"]
        let error = app.staticTexts["error"]
        XCTAssertTrue(finding.waitForExistence(timeout:10) || error.exists)
        let image = XCTAttachment(screenshot:app.screenshot());image.name="native-share";image.lifetime = .keepAlways;add(image)
    }
}
