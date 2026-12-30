import Foundation

@testable import LaneworkTransport

/// The held-send ledger kept in memory, standing in for the Store between "launches".
actor FakeHeldStore: HeldSendPersisting {
    private(set) var data: Data?
    private(set) var wipes = 0
    private(set) var saves = 0

    func seed(_ data: Data?) { self.data = data }
    func load() -> Data? { data }

    func save(_ payload: Data) {
        data = payload
        saves += 1
    }

    func wipe() {
        data = nil
        wipes += 1
    }
}
