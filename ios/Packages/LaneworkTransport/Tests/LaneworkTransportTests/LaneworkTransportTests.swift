import Testing

@testable import LaneworkTransport

@Test func moduleNameIsStable() {
    #expect(LaneworkTransport.name == "LaneworkTransport")
}
