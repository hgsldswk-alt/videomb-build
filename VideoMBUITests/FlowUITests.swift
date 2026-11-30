
import XCTest

final class FlowUITests: XCTestCase {
    private let app = XCUIApplication()
    private let locales = ["en": "en_US", "zh-Hans": "zh_CN", "zh-Hant": "zh_TW", "ja": "ja_JP"]

    override func setUpWithError() throws {
        continueAfterFailure = false
        executionTimeAllowance = 900
    }

    private func launch(_ language: String = "en", shots: Bool = false, reset: Bool = true) {
        app.terminate()
        app.launchArguments = ["-seed", "-AppleLanguages", "(\(language))", "-AppleLocale", locales[language] ?? "en_US"]
            + (reset ? ["-reset"] : []) + (shots ? ["-store-shots"] : [])
        app.launch()
    }

    private func tap(_ id: String, timeout: TimeInterval = 20) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: timeout), id)
        for _ in 0..<5 where !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.isHittable, id)
        button.tap()
    }

    private func text(_ id: String, timeout: TimeInterval = 45) -> XCUIElement {
        let item = app.staticTexts[id].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: timeout), id)
        return item
    }

    private func fill(_ id: String, value: String, replacing: Bool = false) {
        let field = app.textFields[id].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), id)
        for _ in 0..<5 where !field.isHittable { app.swipeUp() }
        field.tap()
        if replacing, let previous = field.value as? String {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count))
        }
        field.typeText(value)
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testReviewDemo() {
        launch()
        tap("target.10")
        tap("home.pick")
        _ = text("screen.result.title")
        let declaredLimit = text("result.bytes").label.split(separator: "/").last?.filter(\.isNumber)
        XCTAssertEqual(declaredLimit, "10000000")
        tap("preview.original")
        tap("preview.product")
        tap("result.share")
        XCTAssertEqual(text("feedback.message").label, "Share file selected.")
        app.swipeDown()
        tap("nav.back")
        tap("home.record")
        _ = text("screen.result.title")
    }

    func testCustomCodeAndBatch() {
        launch()
        tap("target.custom")
        fill("custom.value", value: "9.99", replacing: true)
        tap("custom.done")
        XCTAssertTrue(text("home.currentLimit").label.contains("9.99"))
        tap("home.settings")
        fill("code.field", value: "MBVIDEO1:999000")
        tap("code.preview")
        _ = text("code.invalid")
        fill("code.field", value: "MBVIDEO1:9990000", replacing: true)
        tap("code.preview")
        XCTAssertTrue(text("code.pending").label.contains("9.99"))
        tap("code.apply")
        app.swipeDown()
        tap("nav.back")
        tap("home.batch")
        _ = text("screen.batch.title", timeout: 90)
        XCTAssertEqual(app.buttons.matching(identifier: "batch.item").count, 2)
        XCTAssertTrue(app.buttons["batch.save"].firstMatch.isEnabled)
        tap("batch.share")
        _ = text("feedback.message")
    }

    func testRecentOutputSurvivesRelaunch() {
        launch()
        tap("home.pick")
        _ = text("screen.result.title")
        launch(reset: false)
        tap("home.record")
        _ = text("screen.result.title")
        XCTAssertTrue(app.buttons["result.share"].firstMatch.exists)
        XCTAssertFalse(app.buttons["preview.original"].firstMatch.isEnabled)
    }

    func testStoreScreenshots() {
        for language in ["en", "zh-Hans", "zh-Hant", "ja"] {
            launch(language, shots: true)
            let prefix = "store-" + language
            _ = text("screen.home.title")
            shot(prefix + "-01-home")
            tap("home.pick")
            _ = text("screen.result.title")
            shot(prefix + "-02-result")
            tap("preview.original")
            _ = text("preview.facts")
            shot(prefix + "-03-preview")
            app.swipeDown()
            tap("nav.back")
            tap("home.batch")
            _ = text("screen.batch.title", timeout: 90)
            shot(prefix + "-04-batch")
            tap("nav.back")
            tap("home.settings")
            tap("settings.shareRule")
            _ = text("screen.rule.title")
            shot(prefix + "-05-rule-card")
        }
    }
}
