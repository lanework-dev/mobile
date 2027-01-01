import Testing

@testable import LaneworkFeatures

@Suite(.timeLimit(.minutes(3))) struct ReloadTests {
    @Test func reloadIsOfferedOnlyWhenThereIsNothingElseToLookAt() {
        #expect(ScreenPhase.empty.offersReload)
        #expect(ScreenPhase.failed("No link").offersReload)
        #expect(!ScreenPhase.loading.offersReload)
        #expect(!ScreenPhase.content.offersReload)
    }

    @Test func aFailureOrAnEmptyListResolvesToAPhaseThatOffersReload() {
        let failed = ScreenPhase.resolve(hasContent: false, isLoading: false, failure: "Offline")
        let empty = ScreenPhase.resolve(hasContent: false, isLoading: false, failure: nil)
        let busy = ScreenPhase.resolve(hasContent: false, isLoading: true, failure: "Offline")
        #expect(failed.offersReload)
        #expect(empty.offersReload)
        #expect(!busy.offersReload)
    }
}
