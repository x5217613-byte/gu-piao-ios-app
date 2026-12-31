import XCTest
@testable import GuPiao

final class AccountStatisticsTests: XCTestCase {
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
            print("ACCOUNT_STATISTICS_FIXTURE \(f.id) coverage=\(result.coverageByCountPct) equity=\(result.equity.map(String.init(describing:)) ?? "unknown")")
        }
    }
    func testMixedCurrencyAndOldReferenceCannotCreateCurrentValue() throws {
        let position = StatisticHolding(code: "00700", shares: 100, currency: "HKD", currentPrice: nil, referencePrice: 400)
        XCTAssertNil(AccountStatistics.calculate(cash: 40000, currency: "CNY", positions: [position]))
        let value = try XCTUnwrap(AccountStatistics.calculate(cash: 40000, currency: "HKD", positions: [position]))
        XCTAssertNil(value.equity)
        XCTAssertEqual(value.knownMarketValue, 0)
    }
}
