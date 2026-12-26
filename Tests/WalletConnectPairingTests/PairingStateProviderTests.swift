import Combine
import XCTest
@testable import TestingUtils
@testable import WalletConnectPairing

final class PairingStateProviderTests: XCTestCase {
    @MainActor
    func testProviderCreatedOffMainThreadPublishesStateChangesOnMainThread() async {
        let storage = WCPairingStorageMock()
        var pairing = WCPairing.stub()
        storage.setPairing(pairing)

        let provider = await Task.detached {
            PairingStateProvider(pairingStorage: storage)
        }.value

        let changes = expectation(description: "Pending pairing followed by a received request")
        changes.expectedFulfillmentCount = 2
        var states: [Bool] = []
        let subscription = provider.pairingStatePublisher.sink { active in
            XCTAssertTrue(Thread.isMainThread)
            states.append(active)
            if active {
                pairing.receivedRequest()
                storage.setPairing(pairing)
            }
            changes.fulfill()
        }
        defer { withExtendedLifetime((provider, subscription)) {} }

        await fulfillment(of: [changes], timeout: 5)
        XCTAssertEqual(states, [true, false])
    }

    func testTimerDoesNotRetainProvider() {
        weak var weakProvider: PairingStateProvider?
        autoreleasepool {
            let provider = PairingStateProvider(pairingStorage: WCPairingStorageMock())
            weakProvider = provider
        }
        XCTAssertNil(weakProvider)
    }
}
