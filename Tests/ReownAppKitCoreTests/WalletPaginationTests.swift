import XCTest
@testable import ReownAppKit

final class WalletPaginationTests: XCTestCase {
    private enum FetchError: Error {
        case unavailable
    }

    @MainActor
    func testFirstPageFailureCanRetrySamePage() async throws {
        let store = Store()
        var requestedPages: [Int] = []
        let interactor = W3MAPIInteractor(
            store: store,
            getWallets: { page, _, _ in
                requestedPages.append(page)
                if requestedPages.count == 1 { throw FetchError.unavailable }
                return GetWalletsResponse(count: 1, data: [Self.wallet("first")])
            },
            recommendedWalletIds: { [] }
        )

        await assertFetchFails(interactor)
        XCTAssertFalse(interactor.isLoading)
        XCTAssertTrue(interactor.walletPageFetchFailed)
        XCTAssertEqual(store.currentPage, 0)
        XCTAssertTrue(store.wallets.isEmpty)

        try await interactor.fetchWallets(page: 1)
        XCTAssertEqual(requestedPages, [1])

        try await interactor.fetchWallets(retryingPage: true)

        XCTAssertEqual(requestedPages, [1, 1])
        XCTAssertEqual(store.currentPage, 1)
        XCTAssertEqual(store.totalPages, 1)
        XCTAssertEqual(store.wallets.map(\.id), ["first"])
        XCTAssertFalse(interactor.isLoading)
        XCTAssertFalse(interactor.walletPageFetchFailed)
    }

    @MainActor
    func testLastPageFailureKeepsLoadedWalletsAndRetriesSamePage() async throws {
        let store = Store()
        var requestedPages: [Int] = []
        let interactor = W3MAPIInteractor(
            store: store,
            getWallets: { page, _, _ in
                requestedPages.append(page)
                if requestedPages.count == 2 { throw FetchError.unavailable }
                return GetWalletsResponse(count: 41, data: [Self.wallet("page-\(page)")])
            },
            recommendedWalletIds: { [] }
        )
        try await interactor.fetchWallets()
        XCTAssertEqual(store.totalPages, 2)

        await assertFetchFails(interactor)
        XCTAssertFalse(interactor.isLoading)
        XCTAssertTrue(interactor.walletPageFetchFailed)
        XCTAssertEqual(store.currentPage, 1)
        XCTAssertEqual(store.wallets.map(\.id), ["page-1"])

        try await interactor.fetchWallets(retryingPage: true)
        try await interactor.fetchWallets()

        XCTAssertEqual(requestedPages, [1, 2, 2])
        XCTAssertEqual(store.currentPage, 2)
        XCTAssertEqual(Set(store.wallets.map(\.id)), ["page-1", "page-2"])
        XCTAssertFalse(interactor.walletPageFetchFailed)
    }

    @MainActor
    func testDuplicatePageRequestDoesNotFetchNextPage() async throws {
        let store = Store()
        let firstRequestStarted = expectation(description: "Page 1 request started")
        let duplicateRequestStarted = expectation(description: "Duplicate request started while page 1 is pending")
        var requestedPages: [Int] = []
        var finishFirstRequest: CheckedContinuation<Void, Never>?
        let interactor = W3MAPIInteractor(
            store: store,
            getWallets: { page, _, _ in
                requestedPages.append(page)
                if requestedPages.count == 1 {
                    await withCheckedContinuation { continuation in
                        finishFirstRequest = continuation
                        firstRequestStarted.fulfill()
                    }
                }
                return GetWalletsResponse(count: 41, data: [Self.wallet("page-\(page)")])
            },
            recommendedWalletIds: { [] }
        )

        let firstRequest = Task { try await interactor.fetchWallets() }
        await fulfillment(of: [firstRequestStarted], timeout: 5)
        guard let finishFirstRequest else {
            firstRequest.cancel()
            return XCTFail("Expected page 1 to reach the loader")
        }

        let duplicateRequest = Task { @MainActor in
            duplicateRequestStarted.fulfill()
            try await interactor.fetchWallets()
        }
        await fulfillment(of: [duplicateRequestStarted], timeout: 5)
        finishFirstRequest.resume()
        try await firstRequest.value
        try await duplicateRequest.value

        // A loading cell from the earlier render can also appear after page 1 has loaded.
        try await interactor.fetchWallets(page: 1)
        XCTAssertEqual(requestedPages, [1])
        XCTAssertEqual(store.currentPage, 1)

        try await interactor.fetchWallets(page: 2)
        XCTAssertEqual(requestedPages, [1, 2])
        XCTAssertEqual(store.currentPage, 2)
    }

    @MainActor
    func testSearchFailureDoesNotBlockNextWalletPage() async throws {
        let store = Store()
        var requests: [String] = []
        let interactor = W3MAPIInteractor(
            store: store,
            getWallets: { page, entries, search in
                requests.append("\(page):\(entries):\(search)")
                if search == "offline" { throw FetchError.unavailable }
                return GetWalletsResponse(count: 41, data: [Self.wallet(search.isEmpty ? "page-\(page)" : search)])
            },
            recommendedWalletIds: { [] }
        )
        try await interactor.fetchWallets()
        await assertFetchFails(interactor, search: "offline")
        XCTAssertFalse(interactor.isLoading)
        XCTAssertFalse(interactor.walletPageFetchFailed)
        XCTAssertEqual(store.currentPage, 1)

        try await interactor.fetchWallets(search: "wallet")
        XCTAssertEqual(store.searchedWallets.map(\.id), ["wallet"])
        XCTAssertEqual(store.wallets.map(\.id), ["page-1"])
        XCTAssertEqual(store.currentPage, 1)

        try await interactor.fetchWallets()

        XCTAssertEqual(requests, ["1:40:", "1:100:offline", "1:100:wallet", "2:40:"])
        XCTAssertEqual(store.currentPage, 2)
        XCTAssertEqual(Set(store.wallets.map(\.id)), ["page-1", "page-2"])
    }

    @MainActor
    private func assertFetchFails(
        _ interactor: W3MAPIInteractor,
        search: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            try await interactor.fetchWallets(search: search)
            XCTFail("Expected the request to fail", file: file, line: line)
        } catch FetchError.unavailable {
        } catch {
            XCTFail("Unexpected error: \(error)", file: file, line: line)
        }
    }

    private static func wallet(_ id: String) -> Wallet {
        Wallet(id: id, name: id, homepage: "https://example.test", order: 1, mobileLink: nil, linkMode: nil)
    }
}
