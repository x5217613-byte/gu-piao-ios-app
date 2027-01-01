import XCTest
@testable import GuPiao

final class CashBacktestTests: XCTestCase {
    func testHoldingBenchmarkUsesSameCashLotsCostsRangeAndNoFuture() throws {
        let history = lines([10, 10, 12, 15])
        let parameters = config(history)
        let result = try CashBacktester.run(lines: history, parameters: parameters, strategy: .dualMA)
        let benchmark = try XCTUnwrap(result.benchmark)
        XCTAssertEqual(benchmark.days.map(\.date), result.days.map(\.date))
        XCTAssertEqual(benchmark.initialCash, 1000)
        XCTAssertEqual(benchmark.trades.count, 1)
        XCTAssertEqual(benchmark.trades[0].shares, 90)
        XCTAssertEqual(benchmark.trades[0].fee, 9.9, accuracy: 1e-9)
        XCTAssertEqual(benchmark.finalEquity, 1350.1, accuracy: 1e-9)
        var shorter = parameters; shorter.endDate = history[2].date
        let truncated = try CashBacktester.run(lines: history, parameters: shorter, strategy: .dualMA)
        let prefix = try CashBacktester.run(lines: Array(history.prefix(3)), parameters: shorter, strategy: .dualMA)
        XCTAssertEqual(truncated.benchmark?.days, prefix.benchmark?.days)
        var selected = parameters; selected.startDate = history[2].date
        let ranged = try CashBacktester.run(lines: history, parameters: selected, strategy: .dualMA)
        XCTAssertEqual(ranged.benchmark?.trades.first?.date, history[2].date)
        XCTAssertEqual(ranged.benchmark?.days.count, 2)
        let poor = try CashBacktester.run(lines: lines([10, 10, 1, 1]), parameters: config(history, cash: 50), strategy: .dualMA)
        XCTAssertTrue(try XCTUnwrap(poor.benchmark).trades.isEmpty, "Fixed benchmark must not time a later cheap entry after an unaffordable first attempt")
    }
    func testValidationBenchmarkHasExactIndependentValidationCostsAndDates() throws {
        let history = lines((0..<200).map { 10 + Double($0) / 10 })
        let parameters = config(history)
        let windows = try CashWalkForward.run(lines: history, parameters: parameters)
        let window = try XCTUnwrap(windows.first)
        let benchmark = try XCTUnwrap(window.validation.benchmark)
        let direct = try CashBacktester.run(lines: history, parameters: window.validation.parameters, strategy: .dualMA, movingAverage: window.chosen)
        let directBenchmark = try XCTUnwrap(direct.benchmark)
        XCTAssertEqual(benchmark.days, directBenchmark.days)
        XCTAssertEqual(benchmark.initialCash, parameters.initialCash)
        XCTAssertEqual(benchmark.days.first?.date, window.validation.parameters.startDate)
        XCTAssertEqual(benchmark.days.last?.date, window.validation.parameters.endDate)
        XCTAssertEqual(benchmark.trades.first?.executionPrice ?? 0, 22 * 1.1, accuracy: 1e-9)
        XCTAssertEqual(window.validation.parameters.feeRate, window.training.parameters.feeRate)
        XCTAssertEqual(window.validation.parameters.slippageRate, window.training.parameters.slippageRate)
    }
    private func lines(_ prices: [Double]) -> [KLine] {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let first = calendar.date(from: DateComponents(year: 2023, month: 1, day: 1))!
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = calendar.timeZone; format.dateFormat = "yyyy-MM-dd"
        return prices.enumerated().map { i, value in
            KLine(date: format.string(from: calendar.date(byAdding: .day, value: i, to: first)!), close: value)
        }
    }
    private func config(_ history: [KLine], cash: Double = 1000, fee: Double = 0.01, slip: Double = 0.1, lot: Int? = 10) -> CashBacktestParameters {
        CashBacktestParameters(startDate: history.first!.date, endDate: history.last!.date, initialCash: cash,
            feeRate: fee, slippageRate: slip, lotSize: lot, lotConfirmation: "明确演示的已确认研究单位")
    }
    func testKnownRoundTripAccountsForEveryShareFeeAndSlippage() throws {
        let history = lines([10, 10, 10]), parameters = config(history)
        let result = try CashBacktester.execute(lines: history, signals: [true, false, true], parameters: parameters, strategy: .dualMA)
        XCTAssertEqual(result.trades.count, 2)
        let buy = result.trades[0], sell = result.trades[1]
        XCTAssertEqual(buy.shares, 90); XCTAssertEqual(buy.executionPrice, 11, accuracy: 1e-10)
        XCTAssertEqual(buy.gross, 990); XCTAssertEqual(buy.fee, 9.9, accuracy: 1e-10)
        XCTAssertEqual(buy.cashAfter, 0.1, accuracy: 1e-10)
        XCTAssertEqual(sell.shares, 90); XCTAssertEqual(sell.executionPrice, 9, accuracy: 1e-10)
        XCTAssertEqual(sell.gross, 810); XCTAssertEqual(sell.fee, 8.1, accuracy: 1e-10)
        XCTAssertEqual(result.finalEquity, 802, accuracy: 1e-9)
        XCTAssertEqual(result.fees, 18, accuracy: 1e-9); XCTAssertEqual(result.slippageCost, 180, accuracy: 1e-9)
        XCTAssertEqual(result.days.last?.shares, 0)
        XCTAssertTrue(result.trades.allSatisfy { $0.signalDate < $0.date && $0.shares % 10 == 0 && $0.cashAfter >= 0 })
    }
    func testInsufficientCashDoesNotBorrowOrCreateFractionalLots() throws {
        let history = lines([10, 10, 10])
        let result = try CashBacktester.execute(lines: history, signals: [true, true, true], parameters: config(history, lot: 100), strategy: .dualMA)
        XCTAssertTrue(result.trades.isEmpty); XCTAssertEqual(result.finalEquity, 1000)
        XCTAssertTrue(result.days.allSatisfy { $0.cash == 1000 && $0.shares == 0 })
        XCTAssertTrue(result.days[1].note.contains("不足一手"))
    }
    func testCentRoundingReducesOrderRatherThanOverdrawing() throws {
        let history = lines([10.003, 10.003, 10.003])
        let result = try CashBacktester.execute(lines: history, signals: [true, true, true],
            parameters: config(history, cash: 30.04, fee: 0.001, slip: 0, lot: 1), strategy: .dualMA)
        let buy = try XCTUnwrap(result.trades.first)
        XCTAssertEqual(buy.shares, 2, "Three shares would cost 30.05 after cent-rounded fees, above the available 30.04")
        XCTAssertEqual(buy.gross, 20.01, accuracy: 1e-10)
        XCTAssertEqual(buy.fee, 0.03, accuracy: 1e-10)
        XCTAssertEqual(buy.cashAfter, 10, accuracy: 1e-10)
    }
    func testSignalOnlyExecutesAtNextCloseWithoutCapturingEarlierPriceJump() throws {
        let history = lines([10, 20, 20])
        let result = try CashBacktester.execute(lines: history, signals: [true, true, false], parameters: config(history, fee: 0, slip: 0), strategy: .dualMA)
        XCTAssertEqual(result.trades.first?.date, history[1].date)
        XCTAssertEqual(result.trades.first?.executionPrice, 20)
        XCTAssertEqual(result.days[1].equity, 1000, "No profit from the 10-to-20 jump before the order executed")
        XCTAssertEqual(result.days.last?.shares, 50, "Last-day signal cannot execute after available history ends")
    }
    func testRangeUsesOnlySelectedDaysAndPriorHistoryAsWarmup() throws {
        let history = lines((0..<100).map { 10 + Double($0) / 10 })
        var parameters = config(history, fee: 0, slip: 0)
        parameters.startDate = history[40].date; parameters.endDate = history[60].date
        let result = try CashBacktester.run(lines: history, parameters: parameters, strategy: .dualMA)
        XCTAssertEqual(result.days.count, 21)
        XCTAssertEqual(result.days.first?.date, history[40].date); XCTAssertEqual(result.days.last?.date, history[60].date)
        XCTAssertEqual(result.trades.first?.signalDate, history[39].date)
        XCTAssertEqual(result.trades.first?.date, history[40].date)
        XCTAssertEqual(result.trades.first?.cashAfter, 20)
    }
    func testInvalidParametersUnknownLotsAndUnsupportedStrategiesReject() throws {
        let history = lines([10, 10, 10]), original = config(history)
        var invalid: [CashBacktestParameters] = []
        var value = original; value.initialCash = .nan; invalid.append(value)
        value = original; value.initialCash = -1; invalid.append(value)
        value = original; value.initialCash = 1.001; invalid.append(value)
        value = original; value.feeRate = -0.01; invalid.append(value)
        value = original; value.slippageRate = 1; invalid.append(value)
        value = original; value.slippageRate = .infinity; invalid.append(value)
        value = original; value.lotSize = nil; invalid.append(value)
        value = original; value.lotSize = 0; invalid.append(value)
        value = original; value.lotConfirmation = ""; invalid.append(value)
        value = original; value.startDate = "2023-02-30"; invalid.append(value)
        value = original; value.startDate = "2024-01-01"; invalid.append(value)
        for bad in invalid { XCTAssertThrowsError(try CashBacktester.run(lines: history, parameters: bad, strategy: .dualMA)) }
        for strategy in [Strategy.grid, .dca] { XCTAssertThrowsError(try CashBacktester.run(lines: history, parameters: original, strategy: strategy)) }
        XCTAssertThrowsError(try CashBacktester.run(lines: [history[1], history[0]], parameters: original, strategy: .dualMA))
        XCTAssertThrowsError(try CashBacktester.run(lines: [history[0], history[0]], parameters: original, strategy: .dualMA))
        var malformed = history; malformed[1].close = .nan
        XCTAssertThrowsError(try CashBacktester.run(lines: malformed, parameters: original, strategy: .dualMA))
    }
    func testAllSupportedSignalsAndAccountPrefixesIgnoreFutureValues() throws {
        let history = lines((0..<210).map { 20 + sin(Double($0) / 5) + Double($0) / 100 })
        var changed = history
        for i in 150..<changed.count { changed[i].close = 1000 + Double(i) }
        for strategy in Strategy.allCases where strategy != .grid && strategy != .dca {
            let full = try CashBacktester.run(lines: history, parameters: config(history), strategy: strategy)
            let altered = try CashBacktester.run(lines: changed, parameters: config(changed), strategy: strategy)
            let shortHistory = Array(history.prefix(150))
            let short = try CashBacktester.run(lines: shortHistory, parameters: config(shortHistory), strategy: strategy)
            XCTAssertEqual(Array(full.days.prefix(150)), short.days, strategy.rawValue)
            XCTAssertEqual(Array(altered.days.prefix(150)), short.days, strategy.rawValue)
            XCTAssertEqual(full.trades.filter { $0.date <= shortHistory.last!.date }, short.trades)
        }
    }
    func testWalkForwardUsesIdenticalCashLotAndCostModelAndTrainingNeverSeesValidation() throws {
        let prices: [Double] = (0..<230).map { index -> Double in
            let day = Double(index)
            let oscillation = sin(day / 7.0) * 2.0
            return 20.0 + oscillation + day / 100.0
        }
        let history: [KLine] = lines(prices)
        let parameters = config(history, cash: 10000, fee: 0.003, slip: 0.002, lot: 20)
        let windows: [CashValidationWindow] = try CashWalkForward.run(lines: history, parameters: parameters, trainDays: 70, testDays: 40)
        XCTAssertFalse(windows.isEmpty)
        for window in windows {
            let actual = window.validation
            XCTAssertEqual(actual.parameters.initialCash, parameters.initialCash)
            XCTAssertEqual(actual.parameters.feeRate, parameters.feeRate)
            XCTAssertEqual(actual.parameters.slippageRate, parameters.slippageRate)
            XCTAssertEqual(actual.parameters.lotSize, parameters.lotSize)
            XCTAssertEqual(window.training.parameters.feeRate, actual.parameters.feeRate)
            XCTAssertEqual(window.training.parameters.slippageRate, actual.parameters.slippageRate)
            XCTAssertEqual(window.training.parameters.initialCash, actual.parameters.initialCash)
            XCTAssertEqual(window.training.parameters.lotSize, actual.parameters.lotSize)
            let replay = try CashBacktester.run(lines: history, parameters: actual.parameters, strategy: .dualMA, movingAverage: window.chosen)
            XCTAssertEqual(actual.days, replay.days); XCTAssertEqual(actual.trades, replay.trades)
        }
        XCTAssertTrue(windows.flatMap { $0.validation.trades }.contains { $0.fee > 0 && $0.slippageCost > 0 })
        let first: CashValidationWindow = try XCTUnwrap(windows.first)
        var altered = history
        for i in 70..<altered.count { altered[i].close = 1000 + Double(i) }
        let changed = try CashWalkForward.run(lines: altered, parameters: parameters, trainDays: 70, testDays: 40)
        XCTAssertEqual(changed.first?.chosen, first.chosen)
        XCTAssertEqual(changed.first?.training.days, first.training.days)
        let truncated = try CashWalkForward.run(lines: Array(history.prefix(110)), parameters: parameters, trainDays: 70, testDays: 40)
        XCTAssertEqual(truncated.first?.validation.days, first.validation.days)
        XCTAssertEqual(truncated.count, 1)
    }
    func testProductionDemoExpectedCashSharesAndReportTotals() throws {
        let history = lines((0..<80).map { 10 + Double($0) / 10 })
        let result = try CashBacktester.run(lines: history, parameters: config(history), strategy: .dualMA)
        XCTAssertEqual(result.trades.count, 1)
        XCTAssertEqual(result.trades[0].date, "2023-01-21")
        XCTAssertEqual(result.trades[0].shares, 70)
        XCTAssertEqual(result.days.last?.cash ?? -1, 66.76, accuracy: 1e-9)
        XCTAssertEqual(result.fees, 9.24, accuracy: 1e-9)
        XCTAssertEqual(result.finalEquity, 1319.76, accuracy: 1e-8)
    }
}
