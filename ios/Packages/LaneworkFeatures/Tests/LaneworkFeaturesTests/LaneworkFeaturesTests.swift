import Testing

@testable import LaneworkFeatures

@Test func moduleNameIsStable() {
    #expect(LaneworkFeatures.name == "LaneworkFeatures")
}
