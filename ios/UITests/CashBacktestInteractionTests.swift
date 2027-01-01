import XCTest

final class CashBacktestInteractionTests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false }
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.exists)
        for _ in 0..<16 {
            if element.isHittable { return }
            let scroll = app.scrollViews.firstMatch
            let area = scroll.frame
            let delta = max(-area.height * 0.25, min(area.height * 0.25, area.midY - element.frame.midY))
            print("CASH_FIELD_POSITION \(element.identifier) frame=\(element.frame) viewport=\(area)")
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: area.midX, dy: area.midY)).press(forDuration: 0.05,
                thenDragTo: origin.withOffset(CGVector(dx: area.midX, dy: area.midY + delta)))
        }
        let hierarchy = XCTAttachment(string: app.debugDescription); hierarchy.name = "cash-unreachable-hierarchy"
        hierarchy.lifetime = .keepAlways; add(hierarchy)
        capture(app, "13-backtest-config--ui-unreachable-field")
        XCTAssertTrue(element.isHittable)
    }
    private func replace(_ field: XCUIElement, with value: String, in app: XCUIApplication) {
        reveal(field, in: app)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        let previous = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count) + value)
        app.buttons["完成输入"].tap()
        XCTAssertEqual(field.value as? String, value)
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot(), attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        guard let directory = ProcessInfo.processInfo.environment["GUPIAO_RENDER_DIR"] else { XCTFail("Missing isolated evidence directory"); return }
        do { try shot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")) }
        catch { XCTFail("Evidence write failed: \(error)") }
    }
    private func assertValue(_ id: String, contains expected: String, in app: XCUIApplication) {
        let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 5)); XCTAssertTrue(element.label.contains(expected), element.label)
    }
    func testProductionConfigurationCalculatesKnownCashLotsFeesSlippageAndReport() {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_SESSION"] = UUID().uuidString
        app.launchEnvironment["GUPIAO_UI_TEST_CASH_BACKTEST"] = "1"
        app.launch()
        let revision = app.staticTexts["test-ledger-revision"].label
        app.tabBars.buttons["回测"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "cash-start-date").firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "cash-end-date").firstMatch.exists)
        capture(app, "13-backtest-config--ui-cash-cards")
        replace(app.textFields["cash-initial-capital"], with: "1000", in: app)
        replace(app.textFields["cash-fee-percent"], with: "1", in: app)
        replace(app.textFields["cash-slip-percent"], with: "10", in: app)
        let run = app.buttons["cash-backtest-run"]; reveal(run, in: app); run.tap()
        let error = app.staticTexts["cash-backtest-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 3))
        XCTAssertTrue(error.label.contains("交易单位未确认"), "Unknown lots must never silently become 100")
        let advanced = app.buttons["高级参数与交易假设"]
        for _ in 0..<8 { if advanced.isHittable { break }; app.scrollViews.firstMatch.swipeDown() }
        XCTAssertTrue(advanced.isHittable); advanced.tap()
        replace(app.textFields["cash-lot-size"], with: "10", in: app)
        let acknowledgement = app.switches["cash-lot-acknowledgement"]
        reveal(acknowledgement, in: app)
        acknowledgement.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(acknowledgement.value as? String, "1")
        capture(app, "13-backtest-config--ui-cash-actual-parameters")
        reveal(run, in: app); run.tap()
        assertValue("cash-report-equity", contains: "1319.76", in: app)
        assertValue("cash-report-cash", contains: "66.76", in: app)
        assertValue("cash-report-shares", contains: "70股", in: app)
        XCTAssertTrue(app.staticTexts["cash-benchmark-summary"].label.contains("53.43%"))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "非真实行情")).firstMatch.exists)
        capture(app, "14-backtest-results--ui-cash-known-totals")
        let ledger = app.buttons["cash-report-ledger"]; reveal(ledger, in: app); ledger.tap()
        XCTAssertTrue(app.staticTexts["买入 70股 · 2023-01-21"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["信号可见日 2023-01-20 · 执行日 2023-01-21"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "手续费 9.24")).firstMatch.exists)
        capture(app, "14-backtest-ledger--ui-cash-known-fill")
        XCTAssertEqual(app.staticTexts["test-ledger-revision"].label, revision, "Research and demo results must never commit to the ledger")
    }

    func testCashValidationProductionParametersExpandAndSegmentLedger() {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_SESSION"] = UUID().uuidString
        app.launchEnvironment["GUPIAO_UI_TEST_CASH_BACKTEST"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_CASH_VALIDATION"] = "1"
        app.launch()
        let revision = app.staticTexts["test-ledger-revision"].label
        app.tabBars.buttons["回测"].tap()
        replace(app.textFields["cash-initial-capital"], with: "1000", in: app)
        let advanced = app.buttons["高级参数与交易假设"]; reveal(advanced, in: app); advanced.tap()
        replace(app.textFields["cash-lot-size"], with: "10", in: app)
        let acknowledgement = app.switches["cash-lot-acknowledgement"]; reveal(acknowledgement, in: app)
        acknowledgement.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let run = app.buttons["cash-backtest-run"]; reveal(run, in: app); run.tap()
        let validation = app.buttons["cash-validation-entry"]; reveal(validation, in: app); validation.tap()
        XCTAssertTrue(app.staticTexts["验证设置"].waitForExistence(timeout: 5))
        let parameters = app.buttons["实际参数与计算版本"]; reveal(parameters, in: app); parameters.tap()
        let actual = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "训练与验证各自初始现金 1000.00")).firstMatch
        reveal(actual, in: app); XCTAssertTrue(actual.label.contains("每手 10股"))
        capture(app, "15-walk-forward--ui-cash-parameters-expanded")
        let ledger = app.buttons["本验证段实际账目"].firstMatch; reveal(ledger, in: app); ledger.tap()
        XCTAssertTrue(app.navigationBars["回测逐笔账目"].waitForExistence(timeout: 5))
        capture(app, "15-walk-forward--ui-cash-segment-ledger")
        XCTAssertEqual(app.staticTexts["test-ledger-revision"].label, revision)
    }
}
