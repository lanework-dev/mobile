import Foundation
import Testing

@testable import LaneworkDesign

@Test func bannerHiddenWhenConnectedAndLive() {
    let state = ConnectionBannerState(transport: .connected, freshness: .live)
    #expect(!state.isVisible)
}

@Test func bannerShowsWhenEitherStateIsDegraded() {
    #expect(ConnectionBannerState(transport: .offline, freshness: .live).isVisible)
    #expect(ConnectionBannerState(transport: .connected, freshness: .cached(asOf: .now)).isVisible)
}

@Test func transportAndFreshnessAreIndependent() {
    // A healthy link can still show cached data, and an offline link can show live-stamped data.
    #expect(TransportHealth.connected.tone == .success)
    #expect(DataFreshness.cached(asOf: .now).tone == .warning)
    #expect(TransportHealth.offline.tone == .critical)
}

@Test func uiTextHasNoDotSeparator() {
    let titles = [
        TransportHealth.connected.title, TransportHealth.connecting.title,
        TransportHealth.reconnecting.title, TransportHealth.offline.title,
        DataFreshness.live.title, DataFreshness.cached(asOf: .now).title, DataFreshness.unavailable.title,
    ]
    #expect(titles.allSatisfy { !$0.contains(" · ") })
}
