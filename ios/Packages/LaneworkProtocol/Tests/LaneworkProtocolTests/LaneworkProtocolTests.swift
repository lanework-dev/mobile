import Testing

@testable import LaneworkProtocol

@Test func moduleNameIsStable() {
    #expect(LaneworkProtocol.name == "LaneworkProtocol")
}
