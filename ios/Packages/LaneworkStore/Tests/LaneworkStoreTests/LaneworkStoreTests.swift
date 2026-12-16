import Testing

@testable import LaneworkStore

@Test func moduleNameIsStable() {
    #expect(LaneworkStore.name == "LaneworkStore")
}
