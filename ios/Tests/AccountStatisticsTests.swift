import XCTest
@testable import GuPiao

final class AccountStatisticsTests: XCTestCase {
    func testRiskCashDenominatorAndAHNonfiniteInputs() throws {
        let holding = StatisticHolding(code: "510300", shares: 6000, currency: "CNY", currentPrice: 10)
        let value = try XCTUnwrap(AccountStatistics.calculate(cash: 40000, currency: "CNY", positions: [holding]))
        XCTAssertEqual(value.equity, 100000)
        XCTAssertEqual(value.positionWeightPct, 60)
        XCTAssertEqual(value.scenarioDrop5, 3000)
        XCTAssertEqual(value.scenarioDrop5Pct, 3)
        XCTAssertNil(AccountStatistics.calculate(cash: 40000, currency: "HKD", positions: [holding]))
        XCTAssertNil(AHPremium.premiumPct(aPriceCNY: .infinity, hkPriceHKD: 10, hkdToCny: 0.8))
        XCTAssertNil(AHPremium.premiumPct(aPriceCNY: 10, hkPriceHKD: .nan, hkdToCny: 0.8))
        XCTAssertEqual(try XCTUnwrap(AHPremium.premiumPct(aPriceCNY: 10, hkPriceHKD: 10, hkdToCny: 0.8)), 25, accuracy: 1e-10)
    }
    func testSharedStatisticsFixtures() throws {
        struct Fixture: Decodable {
            var id: String; var cash: Double; var shares: [Int]; var prices: [Double?]; var references: [Double?]
            var equity: Double?; var coverage: Double; var weight: Double?; var drop5Pct: Double?
        }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("account-statistics-fixtures.json")
        for f in try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url)) {
            let positions = f.shares.enumerated().map { i, shares in StatisticHolding(code: "fixture\(i)", shares: shares,
                currency: "CNY", currentPrice: f.prices[i], referencePrice: f.references[i]) }
            let result = try XCTUnwrap(AccountStatistics.calculate(cash: f.cash, currency: "CNY", positions: positions))
            XCTAssertEqual(result.equity, f.equity, f.id)
            XCTAssertEqual(result.coverageByCountPct, f.coverage, f.id)
            XCTAssertEqual(result.positionWeightPct, f.weight, f.id)
            XCTAssertEqual(result.scenarioDrop5Pct, f.drop5Pct, f.id)
            print("ACCOUNT_STATISTICS_FIXTURE \(f.id) coverage=\(result.coverageByCountPct) equity=\(result.equity.map { String($0) } ?? "unknown")")
        }
    }
    func testMixedCurrencyAndOldReferenceCannotCreateCurrentValue() throws {
        let position = StatisticHolding(code: "00700", shares: 100, currency: "HKD", currentPrice: nil, referencePrice: 400)
        XCTAssertNil(AccountStatistics.calculate(cash: 40000, currency: "CNY", positions: [position]))
        let value = try XCTUnwrap(AccountStatistics.calculate(cash: 40000, currency: "HKD", positions: [position]))
        XCTAssertNil(value.equity)
        XCTAssertEqual(value.knownMarketValue, 0)
    }
    func testSharedAHObservationFixtures() throws {
        struct Fixture: Decodable { var id: String; var offsets: [Double?]; var available: Bool }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ah-observation-fixtures.json")
        let now = Date(timeIntervalSince1970: 1000000)
        for f in try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url)) {
            let times = f.offsets.map { offset in offset.map { now.addingTimeInterval($0) } }
            XCTAssertEqual(AHPremium.synchronized(times: times, now: now), f.available, f.id)
            print("AH_OBSERVATION_FIXTURE \(f.id) available=\(f.available)")
        }
    }
    func testFXSourceTimeNeverBorrowsFetchDate() throws {
        XCTAssertNil(AHPremium.observationDate("14:00:00"))
        XCTAssertNotNil(AHPremium.observationDate("2026-12-31 14:00:00"))
        let fx = QuoteService.parseHkdToCny("var hq_str_fx_shkdcny=\"14:00:00,0.9200\";", fetchedAt: Date())
        XCTAssertEqual(fx?.observationTimes.count, 0)
        XCTAssertFalse(AHPremium.synchronized(times: [Date(), Date()]))
    }
}
