import XCTest
@testable import GuPiao

/// 双源必改边界用例（2026-12-31）：价差容忍 max(0.01元, 两源较低价×0.1%) 同空间、不用均价，
/// 第三源只诊断冲突仍暂停、单源全校验、缓存不算一源、时间/停牌/过期统一；
/// 新鲜度分开：交易时段可展示滞后≤15分钟、可触发滞后≤3分钟，同组边界见文末。
/// 日期锚点：2026-12-31 周四（交易日近似）、2027-01-02 周六。
final class QuoteValidationBoundaryTests: XCTestCase {
    private let stock = StockRef(code: "510300", name: "沪深300ETF")

    private func bj(_ text: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.date(from: text)!
    }

    private func quote(price: Double, prevClose: Double? = nil, volume: Double? = 1000,
                       time: String? = "2026-12-31 10:00:00", source: String = "腾讯",
                       code: String = "510300", name: String = "沪深300ETF",
                       changePct: Double? = nil, fromCache: Bool = false) -> Quote {
        let prev = prevClose ?? price
        var q = Quote(code: code, name: name, price: price,
                      changePct: changePct ?? (prev > 0 ? (price - prev) / prev * 100 : 0),
                      prevClose: prevClose ?? price, volume: volume,
                      quoteTime: time.map { bj($0) }, fetchedAt: bj("2026-12-31 10:00:00"),
                      source: source)
        q.open = price; q.high = price; q.low = price
        q.fromCache = fromCache
        return q
    }

    private var now10: Date { bj("2026-12-31 10:00:00") }

    // MARK: 价差容忍 max(0.01元, 两源较低价×0.1%) 临界（不用均价）

    func testToleranceLowPriceFloor() {
        // 低价股 0.1% 不足1分，容忍取 0.01 元下限；等于容忍算一致
        XCTAssertTrue(QuoteValidation.pricesAgree(4.039, 4.049))
        XCTAssertFalse(QuoteValidation.pricesAgree(4.039, 4.050))
    }

    func testToleranceCrossoverAtTenYuan() {
        // 10元附近两项交界：较低价10元的0.1%恰为0.01元，容忍取0.01元
        XCTAssertEqual(QuoteValidation.tolerance(10.00, 10.01), 0.01, accuracy: 1e-12)
        XCTAssertTrue(QuoteValidation.pricesAgree(10.00, 10.01))
        XCTAssertFalse(QuoteValidation.pricesAgree(10.00, 10.011))
    }

    func testToleranceUsesLowerPriceNotAverage() {
        // 基准是较低价、不用均价：异常高价不放宽容忍（与空间用例同数）
        XCTAssertEqual(QuoteValidation.tolerance(100, 100.11), 0.1, accuracy: 1e-12)
        XCTAssertEqual(QuoteValidation.tolerance(100.11, 100), 0.1, accuracy: 1e-12)
        XCTAssertTrue(QuoteValidation.pricesAgree(100, 100.1))     // 价差0.1 = 容忍0.1
        XCTAssertFalse(QuoteValidation.pricesAgree(100, 100.11))   // 价差0.11 > 容忍0.1
        // 均价口径下容忍会是1.0而误判一致；较低价999.5的容忍只有0.9995，须判冲突
        XCTAssertEqual(QuoteValidation.tolerance(999.5, 1000.5), 0.9995, accuracy: 1e-12)
        XCTAssertFalse(QuoteValidation.pricesAgree(999.5, 1000.5))
    }

    func testToleranceHighPricePercent() {
        XCTAssertTrue(QuoteValidation.pricesAgree(999.5, 1000.499))  // 价差0.999 < 容忍0.9995
        XCTAssertFalse(QuoteValidation.pricesAgree(999.49, 1000.51)) // 价差1.02 > 容忍0.99949
        XCTAssertTrue(QuoteValidation.pricesAgree(1000, 1001))       // 价差1 = 容忍1.0
        XCTAssertFalse(QuoteValidation.pricesAgree(1000, 1001.01))
    }

    func testToleranceRejectsInvalidPrices() {
        XCTAssertFalse(QuoteValidation.pricesAgree(0, 0))
        XCTAssertFalse(QuoteValidation.pricesAgree(-1, 10))
        XCTAssertFalse(QuoteValidation.pricesAgree(.nan, 10))
        XCTAssertFalse(QuoteValidation.pricesAgree(.infinity, 10))
    }

    // MARK: 双源合并与第三源只诊断

    func testDualAgreeTrustedUsesTencentPriceAndOlderTime() {
        let t = quote(price: 4.040, time: "2026-12-31 10:00:00", source: "腾讯")
        let s = quote(price: 4.039, time: "2026-12-31 09:59:30", source: "新浪")
        let q = QuoteValidation.merge(stock: stock, tencent: t, sina: s,
                                      eastmoneyDiagnostic: nil, now: now10)!
        XCTAssertTrue(q.trusted)
        XCTAssertEqual(q.price, 4.040)
        XCTAssertEqual(q.quoteTime, bj("2026-12-31 09:59:30"))
        XCTAssertTrue(QuoteValidation.canTrigger(q, now: now10))
        XCTAssertFalse(QuoteValidation.needsDiagnostic(tencent: t, sina: s, stock: stock, now: now10))
    }

    func testConflictThirdSourceMatchingEitherSideStillPauses() {
        let t = quote(price: 10.00, source: "腾讯")
        let s = quote(price: 10.05, source: "新浪")
        for emPrice in [10.00, 10.05, 10.02] {   // 与腾讯一致/与新浪一致/三者都不一致
            let em = quote(price: emPrice, source: "东财")
            let q = QuoteValidation.merge(stock: stock, tencent: t, sina: s,
                                          eastmoneyDiagnostic: em, now: now10)!
            XCTAssertFalse(q.trusted, "东财=\(emPrice) 时冲突仍须暂停")
            XCTAssertFalse(QuoteValidation.canTrigger(q, now: now10))
            XCTAssertTrue(q.crossNote.contains("仅诊断"))
            XCTAssertTrue(q.crossNote.contains("仍暂停"))
        }
        XCTAssertTrue(QuoteValidation.needsDiagnostic(tencent: t, sina: s, stock: stock, now: now10))
    }

    func testConflictWithoutThirdSourcePauses() {
        let q = QuoteValidation.merge(stock: stock,
                                      tencent: quote(price: 10.00, source: "腾讯"),
                                      sina: quote(price: 10.05, source: "新浪"),
                                      eastmoneyDiagnostic: nil, now: now10)!
        XCTAssertFalse(q.trusted)
        XCTAssertFalse(QuoteValidation.canTrigger(q, now: now10))
    }

    func testNoTimeGapEscapeHatch() {
        // 两源都在展示窗内（滞后14分钟/0分钟）但时间差14分钟、价差0.5%：旧版2%逃逸口已取消，仍判冲突
        let t = quote(price: 10.00, time: "2026-12-31 10:00:00", source: "腾讯")
        let s = quote(price: 10.05, time: "2026-12-31 10:14:00", source: "新浪")
        let q = QuoteValidation.merge(stock: stock, tencent: t, sina: s,
                                      eastmoneyDiagnostic: nil,
                                      now: bj("2026-12-31 10:14:00"))!
        XCTAssertFalse(q.trusted)
    }

    func testBothUnusableThirdSourceDoesNotFillIn() {
        let em = quote(price: 4.039, source: "东财")
        // 双源都缺失
        var q = QuoteValidation.merge(stock: stock, tencent: nil, sina: nil,
                                      eastmoneyDiagnostic: em, now: now10)!
        XCTAssertFalse(q.trusted)
        XCTAssertTrue(q.source.contains("仅诊断"))
        XCTAssertFalse(QuoteValidation.canTrigger(q, now: now10))
        // 双源都过期
        let staleT = quote(price: 4.039, time: "2026-12-31 09:40:00", source: "腾讯")
        let staleS = quote(price: 4.039, time: "2026-12-31 09:40:00", source: "新浪")
        q = QuoteValidation.merge(stock: stock, tencent: staleT, sina: staleS,
                                  eastmoneyDiagnostic: em, now: now10)!
        XCTAssertFalse(q.trusted)
        XCTAssertFalse(QuoteValidation.canTrigger(q, now: now10))
        // 三源全缺失才返回 nil（界面留缓存并标缓存）
        XCTAssertNil(QuoteValidation.merge(stock: stock, tencent: nil, sina: nil,
                                           eastmoneyDiagnostic: nil, now: now10))
    }

    // MARK: 单源全校验

    func testSingleSourcePassingFullValidationTriggers() {
        let t = quote(price: 4.039, source: "腾讯")
        var q = QuoteValidation.merge(stock: stock, tencent: t, sina: nil,
                                      eastmoneyDiagnostic: nil, now: now10)!
        XCTAssertTrue(q.trusted)
        XCTAssertTrue(q.crossNote.contains("全校验"))
        XCTAssertFalse(QuoteValidation.needsDiagnostic(tencent: t, sina: nil, stock: stock, now: now10))
        // 另一源过期时单源照常，但说明里写清原因
        let staleS = quote(price: 4.039, time: "2026-12-31 09:40:00", source: "新浪")
        q = QuoteValidation.merge(stock: stock, tencent: t, sina: staleS,
                                  eastmoneyDiagnostic: nil, now: now10)!
        XCTAssertTrue(q.trusted)
        XCTAssertTrue(q.crossNote.contains("新浪校验未过"))
    }

    func testSingleSourceFullValidationFailures() {
        let bad: [(String, Quote)] = [
            ("停牌量0", quote(price: 4.039, volume: 0)),
            ("成交量缺失", quote(price: 4.039, volume: nil)),
            ("昨收缺失", quote(price: 4.039, prevClose: 0)),
            ("名称缺失", quote(price: 4.039, name: " ")),
            ("代码对不上", quote(price: 4.039, code: "600519")),
            ("涨跌幅对不上", quote(price: 4.100, prevClose: 4.000, changePct: 0)),
            ("时间未知", quote(price: 4.039, time: nil)),
            ("现价异常", quote(price: 0, prevClose: 4.039)),
        ]
        for (label, badQuote) in bad {
            let q = QuoteValidation.merge(stock: stock, tencent: badQuote, sina: nil,
                                          eastmoneyDiagnostic: quote(price: 4.039, source: "东财"),
                                          now: now10)!
            XCTAssertFalse(q.trusted, "\(label)：单源全校验未过不得触发，第三源也不补位")
            XCTAssertFalse(QuoteValidation.canTrigger(q, now: now10), label)
        }
    }

    // MARK: 缓存不算一源

    func testCacheNeverCountsAsSourceOrTrigger() {
        let cached = quote(price: 4.039, fromCache: true)
        XCTAssertNotNil(QuoteValidation.problem(cached, now: now10, expectedCode: stock.code))
        var trustedCache = cached
        trustedCache.trusted = true   // 上次刷新时可信，留存后也不得触发
        XCTAssertFalse(QuoteValidation.canTrigger(trustedCache, now: now10))
        XCTAssertFalse(QuoteValidation.canDisplay(trustedCache, now: now10)) // 缓存只可进入独立参考区
        // 缓存腾讯 + 新浪缺失：不算单源
        let q = QuoteValidation.merge(stock: stock, tencent: cached, sina: nil,
                                      eastmoneyDiagnostic: nil, now: now10)!
        XCTAssertFalse(q.trusted)
        XCTAssertTrue(QuoteValidation.needsDiagnostic(tencent: cached, sina: nil,
                                                      stock: stock, now: now10))
        // 缓存腾讯 + 新鲜新浪：只算新浪单源，缓存不参与双源一致
        let freshSina = quote(price: 4.050, source: "新浪")
        let q2 = QuoteValidation.merge(stock: stock, tencent: cached, sina: freshSina,
                                       eastmoneyDiagnostic: nil, now: now10)!
        XCTAssertTrue(q2.trusted)
        XCTAssertEqual(q2.source, "新浪")
        XCTAssertEqual(q2.price, 4.050)
    }

    // MARK: 时间/停牌/过期统一临界

    func testTradingLagBoundaryDisplay15Trigger3() {
        // 展示：滞后恰好15分钟可展示，超过1秒不可展示
        XCTAssertNil(QuoteValidation.timeProblem(quoteTime: bj("2026-12-31 09:45:00"), now: now10, use: .display))
        XCTAssertNotNil(QuoteValidation.timeProblem(quoteTime: bj("2026-12-31 09:44:59"), now: now10, use: .display))
        // 触发：滞后恰好3分钟可触发，超过1秒只展示不可触发
        XCTAssertNil(QuoteValidation.timeProblem(quoteTime: bj("2026-12-31 09:57:00"), now: now10, use: .trigger))
        let triggerProblem = QuoteValidation.timeProblem(quoteTime: bj("2026-12-31 09:56:59"), now: now10, use: .trigger)
        XCTAssertNotNil(triggerProblem)
        XCTAssertTrue(triggerProblem?.contains("可展示、不可触发") ?? false)
        // 交易时段行情日期不是今天：展示与触发都不行
        XCTAssertNotNil(QuoteValidation.timeProblem(quoteTime: bj("2026-12-30 15:00:00"), now: now10, use: .display))
        XCTAssertNotNil(QuoteValidation.timeProblem(quoteTime: bj("2026-12-30 15:00:00"), now: now10, use: .trigger))
    }

    func testLunchAndEdgeOnlyCheckDate() {
        let lunch = bj("2026-12-31 12:00:00")
        XCTAssertEqual(QuoteValidation.phase(now: lunch), .lunch)
        XCTAssertNil(QuoteValidation.timeProblem(quoteTime: bj("2026-12-31 11:30:00"), now: lunch))
        XCTAssertNotNil(QuoteValidation.timeProblem(quoteTime: bj("2026-12-30 15:00:00"), now: lunch))
        let edge = bj("2026-12-31 09:27:00")
        XCTAssertEqual(QuoteValidation.phase(now: edge), .edge)
        XCTAssertNil(QuoteValidation.timeProblem(quoteTime: bj("2026-12-31 09:25:00"), now: edge))
        XCTAssertNotNil(QuoteValidation.timeProblem(quoteTime: bj("2026-12-30 15:00:00"), now: edge))
        XCTAssertEqual(QuoteValidation.phase(now: bj("2026-12-31 15:03:00")), .edge)
        XCTAssertEqual(QuoteValidation.phase(now: bj("2026-12-31 15:06:00")), .closed)
        XCTAssertEqual(QuoteValidation.phase(now: bj("2027-01-02 10:00:00")), .closed) // 周六
    }

    func testClosedKeepsLastCloseButRejectsUnknownFutureAncient() {
        let saturday = bj("2027-01-02 10:00:00")
        XCTAssertNil(QuoteValidation.timeProblem(quoteTime: bj("2026-12-31 15:00:00"), now: saturday))
        XCTAssertNotNil(QuoteValidation.timeProblem(quoteTime: nil, now: saturday))
        XCTAssertNotNil(QuoteValidation.timeProblem(quoteTime: bj("2026-12-20 15:00:00"), now: saturday))
        // 未来恰好2分钟不拦，超过1秒拦（任何时段）
        XCTAssertNil(QuoteValidation.timeProblem(quoteTime: bj("2027-01-02 10:02:00"), now: saturday))
        XCTAssertNotNil(QuoteValidation.timeProblem(quoteTime: bj("2027-01-02 10:02:01"), now: saturday))
    }

    func testSuspensionBlocksInEveryPhase() {
        for nowText in ["2026-12-31 10:00:00", "2026-12-31 12:00:00", "2026-12-31 20:00:00"] {
            let suspended = quote(price: 4.039, volume: 0, time: "2026-12-31 09:30:00")
            XCTAssertNotNil(QuoteValidation.problem(suspended, now: bj(nowText),
                                                    expectedCode: stock.code), nowText)
        }
        // 有成交量（哪怕很小）不算停牌
        let traded = quote(price: 4.039, volume: 1)
        XCTAssertNil(QuoteValidation.problem(traded, now: now10, expectedCode: stock.code))
    }

    // MARK: 新鲜度分开同组边界证据（同股票/同价/同 now，只变滞后）

    func testFreshnessSplitSameGroupBoundariesDualSource() {
        // 同组：双源同价同时间，now=10:00，只变滞后秒数
        let cases: [(quoteTime: String, lagSeconds: Int, display: Bool, trigger: Bool)] = [
            ("2026-12-31 09:57:01", 179, true, true),
            ("2026-12-31 09:57:00", 180, true, true),    // 恰好3分钟：可展示+可触发
            ("2026-12-31 09:56:59", 181, true, false),   // 超3分钟1秒：只展示
            ("2026-12-31 09:45:00", 900, true, false),   // 恰好15分钟：只展示
            ("2026-12-31 09:44:59", 901, false, false),  // 超15分钟1秒：不可展示不可触发
        ]
        for c in cases {
            let q = QuoteValidation.merge(
                stock: stock,
                tencent: quote(price: 4.039, time: c.quoteTime, source: "腾讯"),
                sina: quote(price: 4.039, time: c.quoteTime, source: "新浪"),
                eastmoneyDiagnostic: nil, now: now10)!
            XCTAssertEqual(QuoteValidation.canDisplay(q, now: now10), c.display,
                           "滞后\(c.lagSeconds)秒 canDisplay")
            XCTAssertEqual(QuoteValidation.canTrigger(q, now: now10), c.trigger,
                           "滞后\(c.lagSeconds)秒 canTrigger")
            XCTAssertEqual(q.trusted, c.trigger, "滞后\(c.lagSeconds)秒 trusted 与可触发一致")
            if c.display && !c.trigger {
                XCTAssertTrue(q.crossNote.contains("可展示、不可触发"),
                              "滞后\(c.lagSeconds)秒说明须写清仅展示：\(q.crossNote)")
            }
        }
    }

    func testFreshnessSplitSameGroupBoundariesSingleSource() {
        // 同组单源：同一组滞后边界，结论与双源一致（单源不放宽新鲜度）
        let cases: [(quoteTime: String, display: Bool, trigger: Bool)] = [
            ("2026-12-31 09:57:00", true, true),
            ("2026-12-31 09:56:59", true, false),
            ("2026-12-31 09:45:00", true, false),
            ("2026-12-31 09:44:59", false, false),
        ]
        for c in cases {
            let q = QuoteValidation.merge(
                stock: stock,
                tencent: quote(price: 4.039, time: c.quoteTime, source: "腾讯"),
                sina: nil, eastmoneyDiagnostic: nil, now: now10)!
            XCTAssertEqual(QuoteValidation.canDisplay(q, now: now10), c.display, c.quoteTime)
            XCTAssertEqual(QuoteValidation.canTrigger(q, now: now10), c.trigger, c.quoteTime)
            XCTAssertEqual(q.trusted, c.trigger, c.quoteTime)
        }
    }

    func testFreshnessSplitMixedSourceAges() {
        // 一源新鲜、一源滞后10分钟（展示窗内）且一致：合并时间取较旧者，只展示
        var q = QuoteValidation.merge(
            stock: stock,
            tencent: quote(price: 4.039, time: "2026-12-31 10:00:00", source: "腾讯"),
            sina: quote(price: 4.039, time: "2026-12-31 09:50:00", source: "新浪"),
            eastmoneyDiagnostic: nil, now: now10)!
        XCTAssertTrue(QuoteValidation.canDisplay(q, now: now10))
        XCTAssertFalse(q.trusted)
        XCTAssertFalse(QuoteValidation.canTrigger(q, now: now10))
        XCTAssertFalse(QuoteValidation.needsDiagnostic(
            tencent: quote(price: 4.039, time: "2026-12-31 10:00:00", source: "腾讯"),
            sina: quote(price: 4.039, time: "2026-12-31 09:50:00", source: "新浪"),
            stock: stock, now: now10)) // 诊断也不能把滞后行情放行触发，不必请
        // 展示窗内的旧源仍参与冲突判定：价差超容忍仍判冲突，不降级成新鲜单源
        q = QuoteValidation.merge(
            stock: stock,
            tencent: quote(price: 4.039, time: "2026-12-31 10:00:00", source: "腾讯"),
            sina: quote(price: 4.100, time: "2026-12-31 09:50:00", source: "新浪"),
            eastmoneyDiagnostic: nil, now: now10)!
        XCTAssertFalse(q.trusted)
        XCTAssertTrue(q.crossNote.contains("双源冲突"))
        // 旧源超出展示窗（滞后>15分钟）：不参与，新鲜源按单源可触发
        q = QuoteValidation.merge(
            stock: stock,
            tencent: quote(price: 4.039, time: "2026-12-31 10:00:00", source: "腾讯"),
            sina: quote(price: 4.100, time: "2026-12-31 09:44:59", source: "新浪"),
            eastmoneyDiagnostic: nil, now: now10)!
        XCTAssertTrue(q.trusted)
        XCTAssertEqual(q.source, "腾讯")
        XCTAssertTrue(QuoteValidation.canTrigger(q, now: now10))
        XCTAssertTrue(q.crossNote.contains("新浪校验未过"))
    }

    func testTriggerRechecksAgingBetweenRefreshes() {
        // 刷新时新鲜可触发；同一条行情随时间变旧：3分钟后只展示，15分钟后不可展示
        let q = QuoteValidation.merge(stock: stock,
                                      tencent: quote(price: 4.039, source: "腾讯"),
                                      sina: quote(price: 4.039, source: "新浪"),
                                      eastmoneyDiagnostic: nil, now: now10)!
        XCTAssertTrue(QuoteValidation.canTrigger(q, now: bj("2026-12-31 10:03:00")))
        XCTAssertFalse(QuoteValidation.canTrigger(q, now: bj("2026-12-31 10:03:01")))
        XCTAssertTrue(QuoteValidation.canDisplay(q, now: bj("2026-12-31 10:03:01")))
        XCTAssertTrue(QuoteValidation.triggerProblem(q, now: bj("2026-12-31 10:03:01"))?
            .contains("超过3分钟") ?? false)
        XCTAssertTrue(QuoteValidation.canDisplay(q, now: bj("2026-12-31 10:15:00")))
        XCTAssertFalse(QuoteValidation.canDisplay(q, now: bj("2026-12-31 10:15:01")))
        XCTAssertFalse(QuoteValidation.canTrigger(q, now: bj("2026-12-31 10:15:01")))
    }

    func testPostcloseSameThresholdsAndClosedYesterdayCannotTrigger() {
        // 收盘后5分钟与空间 postclose 同口径：15:03 时 15:00 行情滞后180秒可触发，15:03:01 只展示
        let q = QuoteValidation.merge(
            stock: stock,
            tencent: quote(price: 4.039, time: "2026-12-31 15:00:00", source: "腾讯"),
            sina: quote(price: 4.039, time: "2026-12-31 15:00:00", source: "新浪"),
            eastmoneyDiagnostic: nil, now: bj("2026-12-31 15:03:00"))!
        XCTAssertTrue(QuoteValidation.canTrigger(q, now: bj("2026-12-31 15:03:00")))
        XCTAssertFalse(QuoteValidation.canTrigger(q, now: bj("2026-12-31 15:03:01")))
        XCTAssertTrue(QuoteValidation.canDisplay(q, now: bj("2026-12-31 15:03:01")))
        // 周六最近收盘可展示、不可触发（触发只认今日行情，同空间）
        let saturday = bj("2027-01-02 10:00:00")
        let friday = QuoteValidation.merge(
            stock: stock,
            tencent: quote(price: 4.039, time: "2027-01-01 15:00:00", source: "腾讯"),
            sina: quote(price: 4.039, time: "2027-01-01 15:00:00", source: "新浪"),
            eastmoneyDiagnostic: nil, now: saturday)!
        XCTAssertTrue(QuoteValidation.canDisplay(friday, now: saturday))
        XCTAssertFalse(friday.trusted)
        XCTAssertFalse(QuoteValidation.canTrigger(friday, now: saturday))
    }
}
