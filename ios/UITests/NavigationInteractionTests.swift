import XCTest

final class NavigationInteractionTests: XCTestCase {
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 {
            if element.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable)
    }
    private func enable(_ control: XCUIElement, in app: XCUIApplication) {
        reveal(control, in: app)
        if control.value as? String != "1" {
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        XCTAssertEqual(control.value as? String, "1", "The actual switch must be on before preview or confirmation")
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
    private func assertAboveTab(_ element: XCUIElement, in app: XCUIApplication) {
        positionNewsRow(element, id: element.identifier, in: app)
        XCTAssertGreaterThanOrEqual(element.frame.minY, app.navigationBars.firstMatch.frame.maxY)
        XCTAssertLessThanOrEqual(element.frame.maxY, app.tabBars.firstMatch.frame.minY)
    }
    private func positionNewsRow(_ element: XCUIElement, id: String, in app: XCUIApplication) {
        XCTAssertTrue(element.exists)
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<12 {
            if element.isHittable && element.frame.minY >= app.navigationBars.firstMatch.frame.maxY && element.frame.maxY <= app.tabBars.firstMatch.frame.minY { return }
            let viewport = scroll.frame.intersection(CGRect(x: 0,
                y: app.navigationBars.firstMatch.frame.maxY, width: app.frame.width,
                height: app.tabBars.firstMatch.frame.minY - app.navigationBars.firstMatch.frame.maxY))
            XCTAssertGreaterThan(viewport.height, 0)
            let row = element.frame
            // A full fling can skip this large Dynamic Type row in BOTH directions.
            // Move toward its measured center, with each drag limited to 30% of the viewport.
            let distance = max(-viewport.height * 0.3, min(viewport.height * 0.3, viewport.midY - row.midY))
            print("NEWS_ROW_POSITION \(id) row=\(row) viewport=\(viewport) delta=\(distance)")
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let start = origin.withOffset(CGVector(dx: viewport.midX, dy: viewport.midY))
            let finish = origin.withOffset(CGVector(dx: viewport.midX, dy: viewport.midY + distance))
            start.press(forDuration: 0.05, thenDragTo: finish)
        }
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "news-unreachable-\(id)-hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
        capture(app, "25-news-hub--ui-unreachable-\(id)")
        XCTAssertTrue(element.isHittable, "Measured news row must be reachable before tapping")
    }

    func testLargeNewsBottomAndLastThreeDestinationsClearNavigationAndTabBar() {
        let app = XCUIApplication(); app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_SESSION"] = UUID().uuidString
        app.launchEnvironment["GUPIAO_UI_TEST_LEDGER_CONTROLS"] = "1"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"]
        app.launch(); app.tabBars.buttons["更多"].tap()
        let hash = app.staticTexts["test-disk-hash"].label
        let revision = app.staticTexts["test-ledger-revision"].label
        XCTAssertFalse(hash.isEmpty)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "消息面")).firstMatch.tap()
        let last = app.buttons["news-weekly"]; assertAboveTab(last, in: app)
        // This is the last menu card, not the end of the ScrollView: the CTA follows it.
        capture(app, "25-news-hub--ui-large-last-card")
        let latest = app.buttons["查看最新消息"]
        XCTAssertTrue(latest.exists)
        let scroll = app.scrollViews.firstMatch
        var stationary = 0
        for attempt in 0..<12 {
            let before = latest.frame
            let top = app.navigationBars.firstMatch.frame.maxY
            let bottom = app.tabBars.firstMatch.frame.minY
            let viewport = scroll.frame.intersection(CGRect(x: 0, y: top, width: app.frame.width, height: bottom - top))
            XCTAssertGreaterThan(viewport.height, 0)
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: viewport.midX, dy: viewport.maxY - 20)).press(forDuration: 0.05,
                thenDragTo: origin.withOffset(CGVector(dx: viewport.midX, dy: viewport.minY + 20)))
            let after = latest.frame
            print("NEWS_FINAL_CTA_SCROLL attempt=\(attempt) before=\(before) after=\(after) viewport=\(viewport)")
            stationary = abs(after.minY - before.minY) < 0.5 ? stationary + 1 : 0
            if stationary == 2 { break }
        }
        XCTAssertEqual(stationary, 2, "Two unchanged measured frames after upward drags must establish the actual scroll end")
        func assertFinalCTA() {
            XCTAssertTrue(latest.isHittable)
            XCTAssertGreaterThanOrEqual(latest.frame.height, 44)
            XCTAssertGreaterThanOrEqual(latest.frame.width, 44)
            XCTAssertGreaterThanOrEqual(latest.frame.minY, app.navigationBars.firstMatch.frame.maxY)
            XCTAssertLessThanOrEqual(latest.frame.maxY, app.tabBars.firstMatch.frame.minY)
            print("NEWS_FINAL_CTA_GEOMETRY frame=\(latest.frame) tab=\(app.tabBars.firstMatch.frame) scroll=\(scroll.frame)")
        }
        assertFinalCTA()
        capture(app, "25-news-hub--ui-large-bottom")
        latest.tap()
        XCTAssertTrue(app.navigationBars["财经快讯"].waitForExistence(timeout: 3))
        capture(app, "25-news-latest--ui-large-destination")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["消息面"].waitForExistence(timeout: 3))
        assertAboveTab(latest, in: app); assertFinalCTA()
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
        XCTAssertEqual(app.staticTexts["test-ledger-revision"].label, revision)
        capture(app, "25-news-latest--ui-large-return-unchanged")
        for (id, title) in [("flash", "财经快讯"), ("analysis", "分析结论"), ("weekly", "复盘周报")] {
            let link = app.buttons["news-\(id)"]
            positionNewsRow(link, id: id, in: app)
            XCTAssertTrue(link.isHittable); link.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 3))
            capture(app, "25-news-\(id)--ui-large-destination")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
            XCTAssertEqual(app.staticTexts["test-ledger-revision"].label, revision)
        }
    }

    func testProductionLoadingExpiredAndConflictBottomButtonsClearTabBar() {
        for state in ["loading", "expired", "conflict"] {
            let app = XCUIApplication(); app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
            app.launchEnvironment["GUPIAO_UI_TEST_QUOTE_STATE"] = state; app.launch()
            if state == "loading" {
                let refresh = app.buttons["刷新行情"]
                for _ in 0..<3 { app.swipeUp() }
                XCTAssertTrue(refresh.exists); XCTAssertFalse(refresh.isEnabled)
                XCTAssertLessThanOrEqual(refresh.frame.maxY, app.tabBars.firstMatch.frame.minY)
                capture(app, "44-loading--ui-bottom")
            } else {
                app.tabBars.buttons["自选"].tap()
                app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "测试夹具ETF")).firstMatch.tap()
                XCTAssertTrue(app.staticTexts["有效当前价不可用"].waitForExistence(timeout: 3))
                let action = app.buttons["设价格提醒"]; assertAboveTab(action, in: app)
                capture(app, state == "expired" ? "46-expired--ui-bottom" : "47-conflict--ui-bottom")
            }
            app.terminate()
        }
    }

    func testImportProductionThreeStepsReturnAndCancelNeverWrite() {
        let app = XCUIApplication(); app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"; app.launch()
        let revision = app.staticTexts["test-ledger-revision"].label
        app.tabBars.buttons["模拟"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "测试夹具账户")).firstMatch.tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "导入持仓校准")).firstMatch
        reveal(entry, in: app); entry.tap()
        let manual = app.buttons["手工填写或查看CSV"]
        XCTAssertTrue(manual.waitForExistence(timeout: 5)); reveal(manual, in: app); manual.tap()
        let csv = app.textViews["持仓CSV文本"]
        csv.tap(); csv.typeText("510300,100,9")
        app.buttons["完成输入"].tap()
        let review = app.buttons["下一步：逐只核对"]; reveal(review, in: app); review.tap()
        let reviewed = app.switches["已核对市场、代码、股数、成本和处理方式"]
        enable(reviewed, in: app)
        let cash = app.buttons["adjustment-cash-choice"]; reveal(cash, in: app); cash.tap()
        app.buttons["保留现有现金"].tap()
        let preview = app.buttons["下一步：确认预览"]; reveal(preview, in: app)
        XCTAssertTrue(preview.isEnabled)
        guard preview.isEnabled else { capture(app, "22-import-review--ui-blocked"); return }
        preview.tap()
        let cancel = app.buttons["返回修改/取消"]; reveal(cancel, in: app)
        capture(app, "23-import-confirm--ui-cancel")
        cancel.tap()
        XCTAssertTrue(app.buttons["下一步：确认预览"].waitForExistence(timeout: 3))
        app.navigationBars.buttons.matching(NSPredicate(format: "label CONTAINS %@", "选择资料")).firstMatch.tap()
        app.buttons["取消导入"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["test-ledger-revision"].label, revision, "All import previews and cancellation must perform zero commits")
        app.swipeDown(); app.swipeDown()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "40,000")).firstMatch.exists)
    }

    func testRestoreProductionEntryModeConfirmationAndCancel() {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launch(); app.tabBars.buttons["更多"].tap()
        let revision = app.staticTexts["test-ledger-revision"].label
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "备份与恢复")).firstMatch.tap()
        let restore = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "恢复导入前的数据")).firstMatch
        reveal(restore, in: app); restore.tap()
        XCTAssertTrue(app.buttons["合并"].waitForExistence(timeout: 3))
        app.buttons["合并"].tap()
        XCTAssertTrue(app.staticTexts["无法生成所选方式的预览，请取消后核对备份。"].exists, "Same account ID merge conflict must remain rejected")
        app.buttons["覆盖"].tap()
        let confirm = app.buttons["确认按所选方式恢复"]; reveal(confirm, in: app)
        XCTAssertFalse(confirm.isEnabled)
        let acknowledgement = app.switches.firstMatch; enable(acknowledgement, in: app)
        XCTAssertTrue(confirm.isEnabled)
        let cancel = app.buttons["取消，保留当前数据"]; reveal(cancel, in: app)
        capture(app, "41-restore-preview--ui-confirm-cancel")
        cancel.tap(); XCTAssertTrue(restore.waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["test-ledger-revision"].label, revision, "Restore mode changes and cancellation must perform zero commits")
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
            reveal(link, in: app)
            XCTAssertTrue(link.exists, "Missing production destination \(id)")
            guard link.exists else { continue }
            link.tap()
            let back = app.navigationBars.buttons.element(boundBy: 0)
            XCTAssertTrue(back.waitForExistence(timeout: 3)); back.tap()
            app.swipeDown(); app.swipeDown()
        }
    }

    func testChangedAlertSurvivesProcessRestartWithoutDuplicateRule() {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_SESSION"] = UUID().uuidString
        app.launch()
        let original = app.staticTexts["test-alert-state"].label
        let originalID = String(original.split(separator: "|")[0])
        XCTAssertEqual(original, "\(originalID)|v1|11.0|triggers=0")
        app.tabBars.buttons["更多"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "价格提醒")).firstMatch.tap()
        app.buttons["编辑"].firstMatch.tap()
        let field = app.textFields["price-alert-threshold"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "12.5")
        app.buttons["完成输入"].tap()
        let save = app.buttons["保存提醒"]; reveal(save, in: app); save.tap()
        XCTAssertTrue(app.buttons["编辑"].firstMatch.waitForExistence(timeout: 3))
        let expected = "\(originalID)|v2|12.5|triggers=0"
        XCTAssertEqual(app.staticTexts["test-alert-state"].label, expected)
        let revision = app.staticTexts["test-ledger-revision"].label
        capture(app, "38-price-alert--ui-changed-saved")
        app.terminate(); app.launch()
        XCTAssertEqual(app.staticTexts["test-alert-state"].label, expected, "Same ID and one rule must survive actual process restart")
        XCTAssertEqual(app.staticTexts["test-ledger-revision"].label, revision, "Restart must not seed or commit again")
        app.tabBars.buttons["更多"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "价格提醒")).firstMatch.tap()
        XCTAssertEqual(app.buttons.matching(identifier: "编辑").count, 1)
        app.buttons["编辑"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, "12.5")
        capture(app, "39-price-alert--ui-changed-restarted")
    }

    func testRollingParametersExpandAndCollapseThroughProductionPages() {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_SESSION"] = UUID().uuidString
        app.launchEnvironment["GUPIAO_UI_TEST_BACKTEST_FIXTURE"] = "1"
        app.launch()
        let revision = app.staticTexts["test-ledger-revision"].label
        app.tabBars.buttons["回测"].tap()
        let fixture = app.buttons["test-backtest-fixture"]; reveal(fixture, in: app); fixture.tap()
        let rolling = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "滚动样本外验证")).firstMatch
        reveal(rolling, in: app); rolling.tap()
        let disclosure = app.buttons["rolling-parameters"]
        reveal(disclosure, in: app)
        let version = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "计算版本：双均线滚动验证 v2")).firstMatch
        XCTAssertFalse(version.exists)
        disclosure.tap()
        XCTAssertTrue(version.waitForExistence(timeout: 3))
        reveal(version, in: app)
        let training = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "训练窗口 70日；验证窗口 40日")).firstMatch
        reveal(training, in: app); XCTAssertTrue(training.isHittable)
        let lastNote = app.staticTexts["参数仅由训练段选择，验证段不参与选参；历史不足时不生成结果。"]
        reveal(lastNote, in: app)
        XCTAssertTrue(lastNote.isHittable)
        XCTAssertLessThanOrEqual(lastNote.frame.maxY, app.tabBars.firstMatch.frame.minY)
        capture(app, "15-walk-forward--ui-parameters-expanded")
        for _ in 0..<8 {
            if disclosure.isHittable { break }
            let scroll = app.scrollViews.firstMatch
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
                .press(forDuration: 0.05, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        }
        XCTAssertTrue(disclosure.isHittable); disclosure.tap()
        XCTAssertFalse(version.exists)
        XCTAssertEqual(app.staticTexts["test-ledger-revision"].label, revision, "Demonstration backtest navigation must never commit ledger changes")
        capture(app, "15-walk-forward--ui-parameters-collapsed")
    }
}
