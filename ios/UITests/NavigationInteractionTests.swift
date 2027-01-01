import XCTest

final class NavigationInteractionTests: XCTestCase {
    func testBackupEntryAndReturnThroughProductionNavigation() {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launch()
        app.tabBars.buttons["更多"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "备份与恢复")).firstMatch.tap()
        XCTAssertTrue(app.buttons["导出备份"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "选择备份恢复")).firstMatch.exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "消息面")).firstMatch.waitForExistence(timeout: 3))
    }
    func testProductionNavigationEditKeyboardCancelAndSave() {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launch()
        app.tabBars.buttons["更多"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "价格提醒")).firstMatch.tap()
        let edit = app.buttons["编辑"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5)); edit.tap()
        let field = app.textFields["price-alert-threshold"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "11.0")
        field.tap(); field.typeText("2")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        app.buttons["完成输入"].tap()
        app.swipeUp()
        let cancel = app.buttons["price-alert-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 3)); cancel.tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 3)); edit.tap()
        XCTAssertEqual(field.value as? String, "11.0", "Cancel must retain original threshold")
        app.swipeUp()
        app.buttons["保存提醒"].tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 3), "Save returns to actual rule list")
    }

    func testNewsNineProductionDestinationsAndBack() {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launch()
        app.tabBars.buttons["更多"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "消息面")).firstMatch.tap()
        for id in ["announcements", "sentiment", "sectors", "billboard", "calendar", "international", "flash", "analysis", "weekly"] {
            let link = app.buttons["news-\(id)"]
            for _ in 0..<5 where !link.isHittable { app.swipeUp() }
            XCTAssertTrue(link.exists, "Missing production destination \(id)")
            guard link.exists else { continue }
            link.tap()
            let back = app.navigationBars.buttons.element(boundBy: 0)
            XCTAssertTrue(back.waitForExistence(timeout: 3)); back.tap()
            app.swipeDown(); app.swipeDown()
        }
    }
}
