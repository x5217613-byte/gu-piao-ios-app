import XCTest

final class TransactionInteractionTests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_LEDGER_CONTROLS"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_SESSION"] = UUID().uuidString
        app.launch(); return app
    }
    private func reveal(_ element: XCUIElement, _ app: XCUIApplication) {
        for _ in 0..<8 { if element.isHittable { return }; app.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }
    private func scrollBack(to element: XCUIElement, in app: XCUIApplication) {
        // Stop as soon as the target is reachable. Repeated app-wide swipes at
        // the top dismiss a production sheet instead of scrolling its content.
        for _ in 0..<8 {
            if element.isHittable { return }
            app.scrollViews.firstMatch.swipeDown()
        }
        XCTAssertTrue(element.isHittable)
    }
    private func enable(_ control: XCUIElement, _ app: XCUIApplication) {
        reveal(control, app)
        if control.value as? String != "1" { control.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        XCTAssertEqual(control.value as? String, "1")
    }
    private func number(_ app: XCUIApplication, _ id: String) -> Int {
        Int(app.staticTexts[id].label.filter(\.isNumber)) ?? -1
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot(), attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        guard let directory = ProcessInfo.processInfo.environment["GUPIAO_RENDER_DIR"] else { XCTFail("Missing evidence directory"); return }
        do { try shot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")) }
        catch { XCTFail("Evidence write: \(error)") }
    }
    private func importPreview(_ app: XCUIApplication) {
        app.tabBars.buttons["模拟"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "测试夹具账户")).firstMatch.tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "导入持仓校准")).firstMatch
        reveal(entry, app); entry.tap()
        let manual = app.buttons["手工填写或查看CSV"]; reveal(manual, app); manual.tap()
        let csv = app.textViews["持仓CSV文本"]; csv.tap(); csv.typeText("510300,100,9")
        app.buttons["完成输入"].tap()
        let next = app.buttons["下一步：逐只核对"]; reveal(next, app); next.tap()
        enable(app.switches["已核对市场、代码、股数、成本和处理方式"], app)
        let cash = app.buttons["adjustment-cash-choice"]; reveal(cash, app); cash.tap()
        app.buttons["保留现有现金"].tap()
        let preview = app.buttons["下一步：确认预览"]; reveal(preview, app)
        XCTAssertTrue(preview.isEnabled); preview.tap()
        XCTAssertTrue(app.buttons["确认导入到模拟账户"].waitForExistence(timeout: 5))
    }
    private func restorePreview(_ app: XCUIApplication) {
        app.tabBars.buttons["更多"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "备份与恢复")).firstMatch.tap()
        let restore = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "恢复导入前的数据")).firstMatch
        reveal(restore, app); restore.tap()
        XCTAssertTrue(app.buttons["覆盖"].waitForExistence(timeout: 5))
    }

    func testImportFinalCommitWriteFailureRetryReplayAndRestart() {
        let app = launch()
        let revision = number(app, "test-ledger-revision"), requests = number(app, "test-request-count")
        let disk = app.staticTexts["test-disk-hash"].label
        importPreview(app)
        let failWrite = app.buttons["confirm-fail-next-write"]
        scrollBack(to: failWrite, in: app); failWrite.tap()
        let confirm = app.buttons["确认导入到模拟账户"]; reveal(confirm, app); confirm.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "未写入，账目已保留")).firstMatch.waitForExistence(timeout: 5))
        scrollBack(to: failWrite, in: app)
        XCTAssertEqual(app.staticTexts["confirm-disk-hash"].label, disk, "Injected writer failure must leave original file byte-for-byte unchanged")
        XCTAssertEqual(app.staticTexts["confirm-position-state"].label, "positions=")
        XCTAssertEqual(number(app, "confirm-request-count"), requests)
        capture(app, "23-import--ui-write-failure-unchanged")
        reveal(confirm, app); XCTAssertTrue(confirm.isEnabled); confirm.doubleTap()
        XCTAssertTrue(app.staticTexts["校准已保存，不生成成交"].waitForExistence(timeout: 5))
        app.buttons["取消导入"].tap()
        XCTAssertEqual(number(app, "test-ledger-revision"), revision + 1)
        XCTAssertEqual(number(app, "test-request-count"), requests + 1)
        XCTAssertEqual(app.staticTexts["test-position-state"].label, "positions=510300:100:9.0")
        XCTAssertEqual(app.staticTexts["test-account-state"].label, "cash=40000.0|principal=100000.0|trades=0|paused=0")
        let committed = app.staticTexts["test-disk-hash"].label
        app.buttons["test-replay-request"].tap()
        XCTAssertEqual(app.staticTexts["test-control-result"].label, "同请求已处理")
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, committed)
        XCTAssertEqual(number(app, "test-ledger-revision"), revision + 1)
        capture(app, "23-import--ui-committed-replayed")
        app.terminate(); app.launch()
        XCTAssertEqual(app.staticTexts["test-position-state"].label, "positions=510300:100:9.0")
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, committed)
        XCTAssertEqual(number(app, "test-request-count"), requests + 1)
        capture(app, "17-import--ui-restarted")
    }

    func testRestoreReplaceActuallyCommitsAndSurvivesRestart() {
        let app = launch()
        importPreview(app)
        let importConfirm = app.buttons["确认导入到模拟账户"]; reveal(importConfirm, app); importConfirm.tap()
        XCTAssertTrue(app.staticTexts["校准已保存，不生成成交"].waitForExistence(timeout: 5))
        app.buttons["取消导入"].tap()
        let revision = number(app, "test-ledger-revision"), requests = number(app, "test-request-count")
        restorePreview(app)
        let confirm = app.buttons["确认按所选方式恢复"]; reveal(confirm, app)
        XCTAssertFalse(confirm.isEnabled)
        enable(app.switches.firstMatch, app); XCTAssertTrue(confirm.isEnabled)
        let beforeRestore = app.staticTexts["confirm-disk-hash"].label
        let failWrite = app.buttons["confirm-fail-next-write"]
        scrollBack(to: failWrite, in: app); failWrite.tap()
        reveal(confirm, app); confirm.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "未写入，账目已保留")).firstMatch.waitForExistence(timeout: 5))
        scrollBack(to: failWrite, in: app)
        XCTAssertEqual(app.staticTexts["confirm-disk-hash"].label, beforeRestore, "Failed replace must preserve the original file bytes")
        XCTAssertEqual(app.staticTexts["confirm-position-state"].label, "positions=510300:100:9.0")
        XCTAssertEqual(number(app, "confirm-request-count"), requests)
        capture(app, "41-restore--ui-write-failure-unchanged")
        reveal(confirm, app); XCTAssertTrue(confirm.isEnabled)
        confirm.doubleTap()
        XCTAssertTrue(app.staticTexts["恢复完成；安全暂停保留，不补过去成交"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["test-position-state"].label, "positions=")
        XCTAssertEqual(app.staticTexts["test-account-state"].label, "cash=40000.0|principal=100000.0|trades=0|paused=1")
        XCTAssertEqual(number(app, "test-ledger-revision"), revision + 1)
        XCTAssertEqual(number(app, "test-request-count"), requests + 1)
        let disk = app.staticTexts["test-disk-hash"].label
        app.buttons["test-replay-request"].tap()
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, disk)
        capture(app, "41-restore--ui-replace-committed")
        app.terminate(); app.launch()
        XCTAssertEqual(app.staticTexts["test-position-state"].label, "positions=")
        XCTAssertEqual(number(app, "test-ledger-revision"), revision + 1)
        XCTAssertEqual(app.staticTexts["test-account-state"].label, "cash=40000.0|principal=100000.0|trades=0|paused=1", "Process restart must preserve the restore safety pause")
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, disk)
        capture(app, "40-restore--ui-restarted")
    }

    func testRestoreFinalConfirmationRejectsExternalRevisionWithoutOverwritingIt() {
        let app = launch()
        let revision = number(app, "test-ledger-revision")
        restorePreview(app)
        let externalCommit = app.buttons["confirm-external-commit"]
        scrollBack(to: externalCommit, in: app); externalCommit.tap()
        XCTAssertEqual(app.staticTexts["confirm-control-result"].label, "独立会话已提交")
        let externalDisk = app.staticTexts["confirm-disk-hash"].label
        let confirm = app.buttons["确认按所选方式恢复"]; reveal(confirm, app)
        enable(app.switches.firstMatch, app)
        XCTAssertTrue(confirm.isEnabled, "The stale view must reach the production CAS boundary")
        confirm.tap()
        scrollBack(to: externalCommit, in: app)
        XCTAssertEqual(app.staticTexts["confirm-disk-hash"].label, externalDisk, "Rejected restore must preserve the external commit exactly")
        capture(app, "41-restore--ui-cas-rejected")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "原账已有变化")).firstMatch.exists)
        let repreview = app.buttons["restore-refresh-preview"]; reveal(repreview, app); repreview.tap()
        reveal(confirm, app); XCTAssertFalse(confirm.isEnabled, "New preview requires a fresh overwrite acknowledgement")
        XCTAssertEqual(app.staticTexts["confirm-disk-hash"].label, externalDisk, "Generating a new preview must not write")
        capture(app, "41-restore--ui-cas-repreview")
        app.terminate(); app.launch()
        XCTAssertEqual(number(app, "test-ledger-revision"), revision + 1)
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, externalDisk)
    }
}
