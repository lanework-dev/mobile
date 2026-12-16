import Testing

@testable import LaneworkPairing

@Test func moduleNameIsStable() {
    #expect(LaneworkPairing.name == "LaneworkPairing")
}
