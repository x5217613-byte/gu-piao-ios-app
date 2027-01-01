import XCTest

final class NavigationInteractionTests: XCTestCase {
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        guard let directory = ProcessInfo.processInfo.environment["GUPIAO_RENDER_DIR"] else { XCTFail("Missing isolated evidence directory"); return }
        do {
            try shot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
            print("UI_RENDER_EVIDENCE \(name).png")
        } catch { XCTFail("UI evidence write failed: \(error)") }
    }

    func testImportProductionThreeStepsReturnAndCancelNeverWrite() {
        let app = XCUIApplication(); app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"; app.launch()
        app.tabBars.buttons["模拟"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "测试夹具账户")).firstMatch.tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "导入持仓校准")).firstMatch
        reveal(entry, in: app); entry.tap()
        app.buttons["手工填写或查看CSV"].tap()
        let csv = app.textViews["持仓CSV文本"]
        csv.tap(); csv.typeText("510300,100,9")
        app.buttons["完成输入"].tap()
        let review = app.buttons["下一步：逐只核对"]; reveal(review, in: app); review.tap()
        let reviewed = app.switches["已核对市场、代码、股数、成本和处理方式"]
        reveal(reviewed, in: app); reviewed.tap()
        let cash = app.buttons["adjustment-cash-choice"]; reveal(cash, in: app); cash.tap()
        app.buttons["保留现有现金"].tap()
        let preview = app.buttons["下一步：确认预览"]; reveal(preview, in: app)
        XCTAssertTrue(preview.isEnabled); preview.tap()
        let cancel = app.buttons["返回修改/取消"]; reveal(cancel, in: app)
        capture(app, "23-import-confirm--ui-cancel")
        cancel.tap()
        XCTAssertTrue(app.buttons["下一步：确认预览"].waitForExistence(timeout: 3))
        app.navigationBars.buttons["导入来源"].firstMatch.tap()
        app.buttons["取消导入"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        app.swipeDown(); app.swipeDown()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "40,000")).firstMatch.exists)
    }

    func testRestoreProductionEntryModeConfirmationAndCancel() {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_EMPTY_ACCOUNTS"] = "1"
        app.launch(); app.tabBars.buttons["更多"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "备份与恢复")).firstMatch.tap()
        let restore = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "恢复导入前的数据")).firstMatch
        reveal(restore, in: app); restore.tap()
        XCTAssertTrue(app.buttons["合并"].waitForExistence(timeout: 3))
        app.buttons["合并"].tap(); app.buttons["覆盖"].tap()
        let confirm = app.buttons["确认按所选方式恢复"]; reveal(confirm, in: app)
        XCTAssertFalse(confirm.isEnabled)
        let acknowledgement = app.switches.firstMatch; reveal(acknowledgement, in: app); acknowledgement.tap()
        XCTAssertTrue(confirm.isEnabled)
        let cancel = app.buttons["取消，保留当前数据"]; reveal(cancel, in: app)
        capture(app, "41-restore-preview--ui-confirm-cancel")
        cancel.tap(); XCTAssertTrue(restore.waitForExistence(timeout: 3))
    }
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
        capture(app, "39-price-alert-edit--ui-keyboard")
        app.buttons["完成输入"].tap()
        app.swipeUp()
        let cancel = app.buttons["price-alert-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 3)); XCTAssertTrue(cancel.isHittable)
        XCTAssertLessThanOrEqual(cancel.frame.maxY, app.tabBars.firstMatch.frame.minY)
        cancel.tap()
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
