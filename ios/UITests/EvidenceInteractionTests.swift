import XCTest

final class EvidenceInteractionTests: XCTestCase {
    func test08ReadOnlyReportSourcesOriginalResultAndMissingEvidence() {
        for missing in [false, true] {
            let app = XCUIApplication()
            app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
            app.launchEnvironment["GUPIAO_UI_TEST_SESSION"] = UUID().uuidString
            app.launchEnvironment["GUPIAO_UI_TEST_LEDGER_CONTROLS"] = "1"
            app.launchEnvironment["GUPIAO_UI_TEST_RESEARCH_FIXTURE"] = "1"
            app.launchEnvironment[missing ? "GUPIAO_UI_TEST_REPORT_MISSING" : "GUPIAO_UI_TEST_EVIDENCE_REPORT"] = "1"
            app.launch()
            let hash = app.staticTexts["test-disk-hash"].label
            XCTAssertFalse(hash.isEmpty)
            app.tabBars.buttons["自选"].tap(); containing("演示AH配对A股", app).tap()
            let research = app.buttons["研究"]; reveal(research, app); research.tap()
            let report = app.buttons["查看报告"]; reveal(report, app); XCTAssertTrue(report.isEnabled); report.tap()
            XCTAssertTrue(app.navigationBars["综合证据报告"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["研究快照只保留本次会话；重启清空，不是持久研究日志。"].exists)
            let summary = app.staticTexts["research-evidence-summary"]
            XCTAssertTrue(summary.label.contains(missing ? "暂时没有可用证据" : "已有部分证据"))
            capture(app, missing ? "08-report--ui-missing" : "08-report--ui-summary")
            if !missing {
                let cash = app.staticTexts["research-evidence-cash"]; reveal(cash, app)
                XCTAssertTrue(cash.label.contains("1319.76")); XCTAssertTrue(cash.label.contains("CNY"))
                capture(app, "08-report--ui-cash")
                let sources = app.buttons["展开来源与时刻"]; reveal(sources, app); sources.tap()
                let historicalSource = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "体检历史来源：演示确定性历史")).firstMatch
                reveal(historicalSource, app); XCTAssertTrue(historicalSource.label.contains("2023-03-21"))
                capture(app, "08-report--ui-sources")
                let original = app.buttons["查看原现金回测结果"]; reveal(original, app); original.tap()
                XCTAssertTrue(app.navigationBars["现金整手回测报告"].waitForExistence(timeout: 5))
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "1319.76")).firstMatch.exists)
                capture(app, "08-report--ui-original-result")
                app.navigationBars.buttons.element(boundBy: 0).tap()
                let validation = app.buttons["查看原现金样本外结果"]; reveal(validation, app); validation.tap()
                XCTAssertTrue(app.navigationBars["现金整手样本外验证"].waitForExistence(timeout: 5))
                XCTAssertFalse(app.navigationBars["滚动样本外验证"].exists)
                capture(app, "08-report--ui-original-cash-validation")
                app.navigationBars.buttons.element(boundBy: 0).tap()
            } else {
                XCTAssertFalse(app.staticTexts["research-evidence-price"].exists)
                XCTAssertFalse(app.staticTexts["research-evidence-cash"].exists)
                let configure = app.buttons["配置并运行此标的回测"]; reveal(configure, app); XCTAssertTrue(configure.isEnabled)
                configure.tap()
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "演示AH配对A股")).firstMatch.exists || app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "演示AH配对A股")).firstMatch.exists)
                capture(app, "08-report--ui-context-configuration")
                app.navigationBars.buttons.element(boundBy: 0).tap()
            }
            XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
            app.terminate()
        }
    }
    func test38TriggeredCompletedAndExpiredFiltersCannotReviveRules() {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_SESSION"] = UUID().uuidString
        app.launchEnvironment["GUPIAO_UI_TEST_ALERT_STATES"] = "1"
        app.launch(); app.tabBars.buttons["更多"].tap(); containing("价格提醒", app).tap()
        let filter = app.buttons["alert-state-filter"]; reveal(filter, app); filter.tap(); app.buttons["已触发"].tap()
        XCTAssertTrue(app.staticTexts["已触发演示规则"].exists)
        reveal(filter, app); filter.tap(); app.buttons["已结束"].tap()
        XCTAssertTrue(app.staticTexts["已结束演示规则"].exists)
        let completed = app.switches["启用已结束演示规则提醒"]; reveal(completed, app); XCTAssertFalse(completed.isEnabled)
        let expired = app.switches["启用已到期演示规则提醒"]; reveal(expired, app); XCTAssertFalse(expired.isEnabled)
        XCTAssertTrue(app.staticTexts["一次提醒已完成，不能再次开启；如需下一次提醒，请新建规则。"].exists)
        XCTAssertTrue(app.staticTexts["规则已到期，不能再次开启；如仍需提醒，请新建规则。"].exists)
        XCTAssertFalse(app.staticTexts["开启后才检查行情"].exists)
        capture(app, "38-price-alerts--ui-completed-expired-disabled")
        let next = app.buttons["新建下一条提醒"].firstMatch; reveal(next, app); next.tap()
        XCTAssertTrue(app.navigationBars["创建价格提醒"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertFalse(completed.isEnabled); XCTAssertFalse(expired.isEnabled)
    }
    func test16CreateDuplicateCurrencyAndDeleteCancelConfirmation() {
        let app = launch(); app.tabBars.buttons["模拟"].tap()
        let create = app.buttons["新建模拟账户"]; reveal(create, app); create.tap()
        let name = app.textFields["账户名称"]; name.tap(); name.typeText("独立测试港币户\n")
        let confirm = app.buttons["确认创建"]; reveal(confirm, app); confirm.tap()
        let entry = containing("独立测试港币户", app); reveal(entry, app); entry.tap()
        let review = app.buttons["市场币种与安全核对"]; reveal(review, app); review.tap()
        app.buttons["account-market-picker"].tap(); app.buttons["港股 · HKD"].tap()
        let currency = app.buttons["确认市场币种（不解除数据异常）"]; reveal(currency, app); currency.tap()
        let confirmedHash = app.staticTexts["test-disk-hash"].label
        app.buttons["account-market-picker"].tap(); app.buttons["A股 · CNY"].tap(); reveal(currency, app); currency.tap()
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, confirmedHash, "Confirmed currency cannot be silently changed")
        capture(app, "16-accounts--ui-hkd-confirmed")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let remove = app.buttons["删除此模拟账户"]; reveal(remove, app)
        let hash = app.staticTexts["test-disk-hash"].label
        remove.tap(); app.alerts.buttons["取消"].tap()
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        reveal(create, app); create.tap(); name.tap(); name.typeText("独立测试港币户\n"); reveal(confirm, app); confirm.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "未创建：名称为空、重名")).firstMatch.exists)
        app.buttons["取消新建"].tap()
        reveal(entry, app); entry.tap(); reveal(remove, app); remove.tap(); app.alerts.buttons["确认删除账户"].tap()
        XCTAssertTrue(app.staticTexts["账户已不存在"].waitForExistence(timeout: 5))
        capture(app, "16-accounts--ui-deleted")
    }
    func test38PauseFilterResumeDeleteCancelAndRestart() {
        let app = launch(); app.tabBars.buttons["更多"].tap(); containing("价格提醒", app).tap()
        let toggle = app.switches.firstMatch; reveal(toggle, app); toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        let filter = app.buttons["alert-state-filter"]; reveal(filter, app); filter.tap(); app.buttons["暂停"].tap()
        reveal(toggle, app); XCTAssertEqual(toggle.value as? String, "0")
        toggle.tap(); reveal(filter, app); filter.tap(); app.buttons["全部"].tap()
        let remove = app.buttons["删除"].firstMatch; reveal(remove, app)
        let hash = app.staticTexts["test-disk-hash"].label
        remove.tap(); app.alerts.buttons["取消"].tap()
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
        app.terminate(); app.launch(); app.tabBars.buttons["更多"].tap(); containing("价格提醒", app).tap()
        print("ALERT_RESTART_HIERARCHY \(app.debugDescription)")
        let stored = app.staticTexts["test-alert-state"].label.split(separator: ";")
        XCTAssertEqual(stored.count, 1, "Exactly one persisted rule after restart")
        XCTAssertEqual(Set(stored.map { $0.split(separator: "|")[0] }).count, 1)
        let parents = app.switches.matching(NSPredicate(format: "label == %@", "启用测试夹具ETF提醒"))
        XCTAssertEqual(parents.count, 1)
        let parent = parents.firstMatch
        XCTAssertTrue(parent.isHittable)
        for node in app.switches.allElementsBoundByIndex {
            XCTAssertEqual(node.value as? String, "1")
            XCTAssertEqual(node.frame.minX, parent.frame.minX, accuracy: 0.5)
            XCTAssertEqual(node.frame.minY, parent.frame.minY, accuracy: 0.5)
            XCTAssertEqual(node.frame.height, parent.frame.height, accuracy: 0.5)
            XCTAssertLessThanOrEqual(abs(node.frame.width - parent.frame.width), 2.5)
            if node.label.isEmpty {
                XCTAssertTrue(parent.descendants(matching: .switch).allElementsBoundByIndex.contains { $0.frame == node.frame })
            } else { XCTAssertEqual(node.label, parent.label) }
        }
        XCTAssertGreaterThan(app.switches.count, 0)
        capture(app, "38-price-alerts--ui-pause-resumed-restarted-unique")
        reveal(remove, app); remove.tap(); app.alerts.buttons["确认删除提醒"].tap()
        XCTAssertTrue(app.staticTexts["还没有价格提醒"].waitForExistence(timeout: 5))
        capture(app, "38-price-alerts--ui-deleted-confirmed")
    }
    func test12UserLotConfirmModifyRevokeCancelAndRestart() {
        let app = launch(research: true)
        func openLot() {
            app.tabBars.buttons["自选"].tap(); app.buttons["港股"].tap()
            containing("演示AH配对H股", app).tap()
            let lot = app.buttons["每手确认"]; reveal(lot, app); lot.tap()
        }
        openLot()
        XCTAssertTrue(app.staticTexts["每手尚未确认，相关模拟暂停"].exists)
        let field = app.textFields["每手股数（股）"]; reveal(field, app); field.tap(); field.typeText("200"); app.buttons["完成输入"].tap()
        let confirm = app.buttons["确认每手股数"]; reveal(confirm, app); confirm.tap()
        XCTAssertTrue(app.staticTexts["用户确认，不等于官方核实"].exists)
        field.tap(); field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "500"); app.buttons["完成输入"].tap(); confirm.tap()
        let revoke = app.buttons["撤销已有确认"]; reveal(revoke, app)
        let hash = app.staticTexts["test-disk-hash"].label
        revoke.tap(); app.alerts.buttons["取消"].tap(); XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
        app.terminate(); app.launch(); openLot()
        XCTAssertTrue(app.staticTexts["已确认每手500股"].exists)
        reveal(revoke, app); revoke.tap(); app.alerts.buttons["确认撤销"].tap()
        app.terminate(); app.launch(); openLot()
        XCTAssertTrue(app.staticTexts["每手尚未确认，相关模拟暂停"].exists)
        capture(app, "12-board-lot--ui-revoked-restarted")
    }
    override func setUp() { super.setUp(); continueAfterFailure = false }
    private func launch(research: Bool = false, riskHolding: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_SESSION"] = UUID().uuidString
        app.launchEnvironment["GUPIAO_UI_TEST_LEDGER_CONTROLS"] = "1"
        app.launchEnvironment[research ? "GUPIAO_UI_TEST_RESEARCH_FIXTURE" : "GUPIAO_UI_TEST_SHARE_FIXTURE"] = "1"
        if riskHolding { app.launchEnvironment["GUPIAO_UI_TEST_RISK_HOLDING"] = "1" }
        app.launch(); return app
    }
    private func reveal(_ element: XCUIElement, _ app: XCUIApplication) {
        for _ in 0..<16 {
            let scroll = app.scrollViews.firstMatch.exists ? app.scrollViews.firstMatch : app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.tables.firstMatch
            XCTAssertTrue(scroll.exists, app.debugDescription)
            let bottom = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : scroll.frame.maxY
            let top = app.navigationBars.firstMatch.frame.maxY
            if !element.exists { scroll.swipeUp(); continue }
            let row = element.frame
            if element.isHittable && row.minY >= top && row.maxY <= bottom { return }
            let middle = (top + bottom) / 2
            let delta = max(-(bottom - top) * 0.25, min((bottom - top) * 0.25, middle - row.midY))
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: scroll.frame.midX, dy: middle)).press(forDuration: 0.05,
                thenDragTo: origin.withOffset(CGVector(dx: scroll.frame.midX, dy: middle + delta)))
        }
        XCTAssertTrue(element.exists, app.debugDescription)
        XCTAssertTrue(element.isHittable)
        if app.tabBars.firstMatch.exists { XCTAssertLessThanOrEqual(element.frame.maxY, app.tabBars.firstMatch.frame.minY) }
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot(), attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        guard let path = ProcessInfo.processInfo.environment["GUPIAO_RENDER_DIR"] else { XCTFail("Missing evidence directory"); return }
        do { try shot.pngRepresentation.write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png")) }
        catch { XCTFail("Evidence write failed: \(error)") }
    }
    private func containing(_ text: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
    private func openAccount(_ app: XCUIApplication, page: String) {
        app.tabBars.buttons["模拟"].tap(); containing("测试夹具账户", app).tap()
        let entry = containing(page, app); reveal(entry, app); entry.tap()
    }
    private func shareAndCancel(_ title: String, page: String, app: XCUIApplication) {
        let revision = app.staticTexts["test-ledger-revision"].label
        let hash = app.staticTexts["test-disk-hash"].label
        let share = app.buttons[title]; reveal(share, app); XCTAssertTrue(share.isEnabled); share.tap()
        let actions = ["Copy", "拷贝", "复制", "Save to Files", "存储到文件", "存储到“文件”"] as NSArray
        let available = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", actions)).firstMatch
        // ShareLink's remote activity view loads asynchronously on its first presentation.
        // Observe the actual system container and actionable controls, not a fixed delay.
        let sheet = app.otherElements["ActivityListView"].firstMatch
        let close = sheet.buttons["header.closeButton"].firstMatch
        let ready = NSPredicate { _, _ in
            sheet.exists && close.exists && close.isHittable && available.exists && available.isEnabled
        }
        let readiness = XCTNSPredicateExpectation(predicate: ready, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [readiness], timeout: 15), .completed, app.debugDescription)
        capture(app, "\(page)-share--ui-system-open")
        XCTAssertTrue(available.waitForExistence(timeout: 5), "System sheet must expose an available action; none is executed")
        XCTAssertTrue(available.isEnabled)
        let actual = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", actions)).allElementsBoundByIndex
        print("SYSTEM_SHARE_AVAILABLE \(page): \(actual.filter { $0.isEnabled }.map(\.label))")
        close.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(share.waitForExistence(timeout: 5)); XCTAssertTrue(share.isHittable)
        XCTAssertEqual(app.staticTexts["test-ledger-revision"].label, revision)
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash, "Opening and cancelling export must not change account bytes")
        capture(app, "\(page)-share--ui-cancel-return")
    }
    func test19LedgerSystemShareAndCancelWithActualDemonstrationTrade() {
        let app = launch(); openAccount(app, page: "交易流水")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "演示流水ETF")).firstMatch.exists)
        shareAndCancel("导出模拟流水", page: "19", app: app)
    }
    func test40LocalHistoryCreatePreviewCancelAndConfirmedClearNeverChangeLedger() {
        let app = launch(), hash = app.staticTexts["test-disk-hash"].label
        app.tabBars.buttons["更多"].tap(); containing("备份与恢复", app).tap()
        let export = app.buttons["导出备份"]; reveal(export, app); export.tap()
        let preview = app.buttons["预览恢复此备份"].firstMatch; reveal(preview, app)
        capture(app, "40-backup--ui-generated-history")
        let mode = app.buttons["backup-restore-mode"]
        // A generated snapshot is identical to the current ledger; replace still requires its safety acknowledgement.
        reveal(mode, app); mode.tap(); app.buttons["覆盖（保留安全边界）"].tap()
        reveal(preview, app); preview.tap()
        XCTAssertTrue(app.navigationBars["恢复预览"].waitForExistence(timeout: 5))
        let cancel = app.buttons["取消，保留当前数据"]; reveal(cancel, app); cancel.tap()
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
        let clear = app.buttons["清除本机备份记录"]; reveal(clear, app); clear.tap()
        app.alerts.buttons["取消"].tap()
        XCTAssertTrue(preview.exists)
        clear.tap(); app.alerts.buttons["确认清除副本"].tap()
        XCTAssertTrue(app.staticTexts["本机生成副本已清除，当前账本和账户未改变。"].waitForExistence(timeout: 5))
        XCTAssertFalse(preview.exists)
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
        capture(app, "40-backup--ui-history-cleared-ledger-unchanged")
    }
    func test42ThemePreviewCancelSaveAndProcessRestart() {
        let app = launch(), hash = app.staticTexts["test-disk-hash"].label
        func openTheme() { app.tabBars.buttons["更多"].tap(); containing("主题与换色", app).tap() }
        openTheme()
        let purple = app.buttons["紫色"]; reveal(purple, app); purple.tap()
        XCTAssertTrue(app.staticTexts["theme-draft"].label.contains("紫色"))
        XCTAssertTrue(app.staticTexts["theme-saved"].label.contains("蓝色"))
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
        capture(app, "42-theme--ui-unsaved-preview")
        let cancel = app.buttons["取消预览，保留已保存主题"]; reveal(cancel, app); cancel.tap()
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
        XCTAssertTrue(app.staticTexts["theme-draft"].label.contains("蓝色"))
        reveal(purple, app); purple.tap()
        let save = app.buttons["保存设置"]; reveal(save, app); save.tap()
        XCTAssertTrue(app.staticTexts["主题设置已保存"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["theme-saved"].label.contains("紫色"))
        app.terminate(); app.launch(); openTheme()
        let saved = app.staticTexts["theme-saved"]; reveal(saved, app)
        XCTAssertTrue(saved.label.contains("紫色"))
        capture(app, "42-theme--ui-saved-restarted")
    }
    func test30CalendarDirectEntriesKeepUnknownDatesHonest() {
        let app = launch()
        app.tabBars.buttons["更多"].tap(); containing("消息面", app).tap()
        let calendar = app.buttons["news-calendar"]; reveal(calendar, app); calendar.tap()
        let entries = ["财报", "分红", "休市"].map { app.buttons["calendar-entry-" + $0] }
        for entry in entries {
            XCTAssertTrue(entry.isHittable)
            XCTAssertGreaterThanOrEqual(entry.frame.width, 44)
            XCTAssertGreaterThanOrEqual(entry.frame.height, 44)
            XCTAssertEqual(entry.frame.minY, entries[0].frame.minY, accuracy: 1)
        }
        XCTAssertLessThan(entries[0].frame.maxX, entries[1].frame.minX)
        XCTAssertLessThan(entries[1].frame.maxX, entries[2].frame.minX)
        capture(app, "30-calendar--ui-direct-entries")
        for title in ["财报披露", "权益分派", "市场休市"] {
            let entry = app.buttons[title]; reveal(entry, app); entry.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["尚未取得此类事件，不补造示例排期。"].exists)
            if title == "市场休市" { XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "官方休市日历尚未核实")).firstMatch.exists) }
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }
    func test30LargeCalendarEntriesFillWidthAndRemainReachable() {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_SESSION"] = UUID().uuidString
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"]
        app.launch(); app.tabBars.buttons["更多"].tap(); containing("消息面", app).tap()
        let calendar = app.buttons["news-calendar"]; reveal(calendar, app); calendar.tap()
        for kind in ["财报", "分红", "休市"] {
            let entry = app.buttons["calendar-entry-" + kind]; reveal(entry, app)
            XCTAssertGreaterThanOrEqual(entry.frame.height, 44)
            XCTAssertGreaterThan(entry.frame.width, app.frame.width * 0.7)
            capture(app, "30-calendar--ui-large-" + kind)
        }
    }
    func test43EmptyWatchlistStarAndActualAddEntry() {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_SESSION"] = UUID().uuidString
        app.launchEnvironment["GUPIAO_UI_TEST_EMPTY_WATCH"] = "1"
        app.launch(); app.tabBars.buttons["自选"].tap()
        XCTAssertFalse(app.buttons["搜索名称或代码"].exists)
        XCTAssertFalse(app.buttons["添加自选"].exists)
        XCTAssertFalse(app.buttons["添加顺序"].exists)
        XCTAssertFalse(app.buttons["刷新行情"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "添加第一只自选").count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "截图导入").count, 1)
        let add = app.buttons["添加第一只自选"]; reveal(add, app)
        capture(app, "43-empty--ui-star-add-entry")
        add.tap()
        XCTAssertTrue(app.navigationBars["搜索加自选"].waitForExistence(timeout: 5))
    }
    func test20ReviewSystemShareAndCancelWithActualDemonstrationTrade() {
        let app = launch(); openAccount(app, page: "交易复盘")
        XCTAssertTrue(app.staticTexts["筛选内共1笔实际模拟流水"].exists)
        shareAndCancel("导出复盘报告", page: "20", app: app)
    }
    func test34WeeklySystemShareAndCancelWithoutSending() {
        let app = launch(); app.tabBars.buttons["更多"].tap(); containing("消息面", app).tap()
        let weekly = app.buttons["news-weekly"]; reveal(weekly, app); weekly.tap()
        let choose = app.buttons["weekly-account-picker"]; reveal(choose, app); choose.tap()
        app.buttons["测试夹具账户"].tap()
        shareAndCancel("导出周报", page: "34", app: app)
    }
    func test40BackupFileGenerationSystemShareAndCancel() {
        let app = launch(); let hash = app.staticTexts["test-disk-hash"].label
        app.tabBars.buttons["更多"].tap(); containing("备份与恢复", app).tap()
        let export = app.buttons["导出备份"]; reveal(export, app); export.tap()
        XCTAssertTrue(app.buttons["分享/保存备份文件"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash, "Generating a local backup must not mutate its source ledger")
        shareAndCancel("分享/保存备份文件", page: "40", app: app)
    }
    func test37ProductionAHPairFXTimeAndCurrencyComparison() {
        let app = launch(research: true), revision = app.staticTexts["test-ledger-revision"].label
        app.tabBars.buttons["更多"].tap()
        let ah = containing("AH溢价", app); reveal(ah, app); ah.tap()
        containing("601318", app).tap()
        let premium = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "贵 25.0%")).firstMatch
        XCTAssertTrue(premium.waitForExistence(timeout: 5))
        let basis = app.staticTexts["ah-currency-basis"]; reveal(basis, app)
        XCTAssertTrue(basis.label.contains("CNY / H股 HKD")); XCTAssertTrue(basis.label.contains("8.000"))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "演示汇率，非真实汇率 · 来源时刻")).firstMatch.exists)
        capture(app, "37-ah--ui-valid-pair-fx-currencies")
        let formula = app.buttons["展开计算公式"]; reveal(formula, app); formula.tap()
        let calculation = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "CNY/HKD）− 1 = 25.00%")).firstMatch
        reveal(calculation, app); capture(app, "37-ah--ui-formula-expanded")
        let library = app.buttons["ah-pair-library"]; reveal(library, app); library.tap()
        XCTAssertTrue(app.navigationBars["已有AH配对库"].waitForExistence(timeout: 5))
        capture(app, "37-ah--ui-existing-pair-library")
        XCTAssertEqual(app.staticTexts["test-ledger-revision"].label, revision)
    }
    func test36RiskDetailsAndScenarioBasisUseProductionNavigation() {
        // The share fixture deliberately lacks a valid holding quote. Cash-only valuation is complete.
        let app = launch(research: true), hash = app.staticTexts["test-disk-hash"].label
        openAccount(app, page: "查看报告")
        let details = app.buttons["查看持仓明细"]; reveal(details, app); details.tap()
        XCTAssertTrue(app.navigationBars["同币持仓明细"].waitForExistence(timeout: 5))
        capture(app, "36-portfolio-risk--ui-holding-details")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let basis = app.buttons["查看情景依据"]; reveal(basis, app); basis.tap()
        XCTAssertTrue(app.navigationBars["情景依据"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "不合并CNY与HKD")).firstMatch.exists)
        capture(app, "36-portfolio-risk--ui-scenario-basis")
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
    }
    func test36NonzeroHoldingValuationAndMissingQuoteGuard() {
        let app = launch(riskHolding: true)
        let hash = app.staticTexts["test-disk-hash"].label
        openAccount(app, page: "查看报告")
        func text(_ value: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
        }
        XCTAssertTrue(text("60.0%").exists)
        XCTAssertTrue(text("100,000").exists)
        reveal(text("40.0%"), app)
        XCTAssertTrue(text("40,000").exists)
        reveal(text("3,000"), app); XCTAssertTrue(text("3,000").exists)
        reveal(text("6,000"), app); XCTAssertTrue(text("6,000").exists)
        capture(app, "36-risk--ui-nonzero-cash-and-losses")
        let details = app.buttons["查看持仓明细"]; reveal(details, app); details.tap()
        XCTAssertTrue(app.navigationBars["同币持仓明细"].waitForExistence(timeout: 5))
        XCTAssertTrue(text("6000股").exists)
        capture(app, "36-risk--ui-nonzero-holding-details")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let basis = app.buttons["查看情景依据"]; reveal(basis, app); basis.tap()
        XCTAssertTrue(app.navigationBars["情景依据"].waitForExistence(timeout: 5))
        XCTAssertTrue(text("3,000").exists); XCTAssertTrue(text("6,000").exists)
        capture(app, "36-risk--ui-nonzero-scenario-basis")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
        app.terminate()

        let missing = launch()
        let missingHash = missing.staticTexts["test-disk-hash"].label
        openAccount(missing, page: "查看报告")
        XCTAssertTrue(missing.staticTexts["总资产待完整有效估值"].exists)
        XCTAssertTrue(missing.staticTexts["不拿成本或旧报价补缺价，不计算精确集中度。"].exists)
        XCTAssertFalse(missing.buttons["查看持仓明细"].exists)
        XCTAssertFalse(missing.buttons["查看情景依据"].exists)
        capture(missing, "36-risk--ui-missing-quote-blocked")
        XCTAssertEqual(missing.staticTexts["test-disk-hash"].label, missingHash)
    }
    func test06And07And26OriginalAnnouncementAndBodyParseFailure() {
        let app = launch(research: true), hash = app.staticTexts["test-disk-hash"].label
        app.tabBars.buttons["自选"].tap(); containing("演示AH配对A股", app).tap()
        let announcements = app.buttons["公告"]; reveal(announcements, app); announcements.tap()
        let success = containing("演示公告：关于回购计划", app)
        XCTAssertTrue(success.waitForExistence(timeout: 5)); reveal(success, app)
        capture(app, "06-announcements--ui-demo-success-and-failure")
        success.tap()
        let original = app.buttons["查看已取得原文"]; reveal(original, app); original.tap()
        let body = app.staticTexts["announcement-original-body"]; reveal(body, app)
        XCTAssertTrue(body.label.contains("金额不超过2亿元")); XCTAssertTrue(body.label.contains("非真实公司公告"))
        capture(app, "07-announcement--ui-original-body")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let failure = containing("演示公告：正文解析失败", app); reveal(failure, app); failure.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "尚未取得或解析公告正文")).firstMatch.exists)
        XCTAssertFalse(app.buttons["查看已取得原文"].exists)
        capture(app, "07-announcement--ui-body-parse-failure")
        app.tabBars.buttons["更多"].tap(); containing("消息面", app).tap(); app.buttons["news-announcements"].tap()
        XCTAssertTrue(containing("演示公告：关于回购计划", app).waitForExistence(timeout: 5))
        XCTAssertTrue(containing("演示公告：正文解析失败", app).exists)
        capture(app, "26-announcements--ui-original-fixtures")
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
    }
    func test04RealPhotoPickerCancelDoesNotChangeWatchlistOrLedger() {
        let app = launch(), hash = app.staticTexts["test-disk-hash"].label
        let watch = app.staticTexts["test-watchlist-state"].label
        app.tabBars.buttons["自选"].tap(); app.buttons["截图导入"].tap()
        let photos = containing("选截图（最多5张）", app); reveal(photos, app); photos.tap()
        let englishCancel = app.buttons["Cancel"]
        let cancel = englishCancel.waitForExistence(timeout: 5) ? englishCancel : app.buttons["取消"].firstMatch
        XCTAssertTrue(cancel.exists); capture(app, "04-ocr--ui-system-photo-picker")
        cancel.tap()
        XCTAssertTrue(photos.waitForExistence(timeout: 5))
        app.navigationBars.buttons["取消"].tap()
        XCTAssertEqual(app.staticTexts["test-watchlist-state"].label, watch)
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
        capture(app, "04-ocr--ui-photo-cancel-unchanged")
    }
}
