import Combine
import Foundation

class PairingStateProvider {
    private let pairingStorage: WCPairingStorage
    private var pairingStatePublisherSubject = PassthroughSubject<Bool, Never>()
    private let checkTimer = DispatchSource.makeTimerSource(queue: .main)
    private var lastPairingState: Bool?

    public var pairingStatePublisher: AnyPublisher<Bool, Never> {
        pairingStatePublisherSubject.eraseToAnyPublisher()
    }

    public init(pairingStorage: WCPairingStorage) {
        self.pairingStorage = pairingStorage
        checkTimer.schedule(deadline: .now() + 1, repeating: 1)
        checkTimer.setEventHandler { [weak self] in
            self?.checkPairingState()
        }
        checkTimer.resume()
    }

    deinit {
        checkTimer.cancel()
    }

    private func checkPairingState() {
        let pairingStateActive = !pairingStorage.getAll().allSatisfy { $0.requestReceived }

        if lastPairingState != pairingStateActive {
            pairingStatePublisherSubject.send(pairingStateActive)
            lastPairingState = pairingStateActive
        }
    }
}
