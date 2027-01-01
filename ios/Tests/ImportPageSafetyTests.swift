import XCTest
@testable import GuPiao

@MainActor
final class ImportPageSafetyTests: XCTestCase {
    func testUntrustedOCRNumbersNeverTrapOrLoseNegativeSign() {
        XCTAssertNil(HoldingImport.labeledShares(in: ["股数 -100"]))
        XCTAssertNil(HoldingImport.labeledShares(in: ["-100股"]))
        XCTAssertNil(HoldingImport.labeledNumber(in: ["成本价 -12.3"], labels: ["成本价"]))
        XCTAssertNil(HoldingImport.labeledShares(in: ["股数 99999999999999999999999999999999999999999"]))
        XCTAssertNil(HoldingImport.firstNumber(in: String(repeating: "9", count: 500)))
        XCTAssertEqual(HoldingImport.labeledShares(in: ["股数 1,000"]), "1000")
    }
    func testUTF8BOMAndLeadingZeroCodesPreserveMarket() throws {
        let rows = try HoldingImportParser.parse("\u{FEFF}code,shares,cost\r\n00700,100,300.5\r\n", market: .hk)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].position.code, "00700")
        XCTAssertEqual(rows[0].position.market, .hk)
        XCTAssertFalse(rows[0].reviewed, "识别或解析成功不等于用户确认")
    }
    func testDuplicateOrMalformedRowsRejectWholeInputWithoutWritingLedger() throws {
        let vm = isolatedViewModel()
        let before = vm.ledger?.state.revision
        for text in ["510300,100,10\n510300,200,12", "510300,100,10\n600000,1.5,8", "510300,100,nan", "00700,100,30", "code,shares,cost"] {
            XCTAssertThrowsError(try HoldingImportParser.parse(text, market: .a))
        }
        XCTAssertEqual(vm.ledger?.state.revision, before)
    }
    func testConfirmationAndCashChoiceAreBothRequiredBeforePreview() throws {
        var rows = try HoldingImportParser.parse("510300,100,10", market: .a)
        XCTAssertFalse(HoldingImportParser.canPreview(rows, market: .a, cashChoice: "keep", cash: ""))
        rows[0].reviewed = true
        XCTAssertFalse(HoldingImportParser.canPreview(rows, market: nil, cashChoice: "keep", cash: ""))
        XCTAssertFalse(HoldingImportParser.canPreview(rows, market: .a, cashChoice: "", cash: ""))
        for cash in ["", "-1", "nan", "inf"] {
            XCTAssertFalse(HoldingImportParser.canPreview(rows, market: .a, cashChoice: "set", cash: cash))
        }
        XCTAssertTrue(HoldingImportParser.canPreview(rows, market: .a, cashChoice: "set", cash: "0"))
        XCTAssertTrue(HoldingImportParser.canPreview(rows, market: .a, cashChoice: "keep", cash: ""))
        rows.append(rows[0])
        XCTAssertFalse(HoldingImportParser.canPreview(rows, market: .a, cashChoice: "keep", cash: ""))
    }
    func testSnapshotKeepsItsOriginalStockStrategyAndBenchmark() throws {
        var stock = StockRef(code: "510300", name: "fixture", market: .a)
        var benchmark = [1.0, 1.1, 0.9]
        let result = try XCTUnwrap(Backtester.run(closes: (0..<100).map { 10 + Double($0) / 100 }, strategy: .dualMA))
        let snapshot = BacktestPageSnapshot(stock: stock, strategy: .dualMA, result: result, rolling: nil,
            fetchedAt: Date(timeIntervalSince1970: 100), benchmarkEquity: benchmark)
        stock = StockRef(code: "00700", name: "changed", market: .hk)
        benchmark[0] = 50
        XCTAssertEqual(snapshot.stock.code, "510300")
        XCTAssertEqual(snapshot.strategy, .dualMA)
        XCTAssertEqual(snapshot.benchmarkEquity.first, 1)
        XCTAssertEqual(snapshot.fetchedAt.timeIntervalSince1970, 100)
    }
}
