import XCTest
@testable import GuPiao

extension XCTestCase {
    @MainActor
    func isolatedViewModel() -> AppViewModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "test.fixture.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        return AppViewModel(stateURL: directory.appendingPathComponent("state.json"), defaults: defaults)
    }

    @MainActor
    func persistReviewedFixture(_ vm: AppViewModel, market: StockMarket) {
        let accounts = vm.accounts
        XCTAssertTrue(vm.commitLedger { state in
            state.accounts = accounts
            state.safety = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, AccountSafetyState(baselineAt: Date())) })
        })
        for account in accounts { XCTAssertTrue(vm.confirmAccount(account.id, market: market)) }
    }
}
