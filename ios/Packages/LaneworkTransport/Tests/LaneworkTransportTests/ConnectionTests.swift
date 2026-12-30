import CryptoKit
import Foundation
import LaneworkPairing
import LaneworkProtocol
import LaneworkStore
import Testing

@testable import LaneworkTransport

// MARK: - Connecting

@Suite("Connecting")
struct ConnectingTests {
    @Test func triesTheNameFirstAndSendsTheTicketOnlyAsASubprotocol() async {
        let harness = Harness()
        harness.connector.script(.socket(FakeSocket()))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }

        let attempt = harness.connector.attempts[0]
        #expect(attempt.endpoint == nameEndpoint)
        #expect(attempt.subprotocols == ["lw.v1", "ticket.tkt-1"])
        #expect(nameEndpoint.url(path: TransportPaths.socket)?.absoluteString.contains("tkt") == false)
        #expect(harness.tickets.authorizations == ["Lanework-Proof test"])
        await harness.client.stop()
    }

    @Test func triesThePortOnEveryHostBeforeTheFallbackPort() async {
        let harness = Harness()
        harness.connector.script(.fail(.network), .fail(.network), .fail(.network), .socket(FakeSocket()))
        await harness.client.start()
        await until("connected") {
            await harness.client.currentState == .connected(Endpoint(host: "100.64.0.7", port: 38852))
        }
        #expect(
            harness.connector.attempts.map(\.endpoint) == [
                Endpoint(host: "mac.tail1234.ts.net", port: 38842),
                Endpoint(host: "100.64.0.7", port: 38842),
                Endpoint(host: "mac.tail1234.ts.net", port: 38852),
                Endpoint(host: "100.64.0.7", port: 38852),
            ])
        await harness.client.stop()
    }

    @Test func wrongPinStopsHardWithoutRetry() async {
        let harness = Harness()
        harness.connector.script(.fail(.pinMismatch))
        await harness.client.start()
        await until("stopped") { await harness.client.currentState == .stopped(.pinMismatch) }

        harness.clock.advance(by: .seconds(3600))
        await quiesce()
        #expect(harness.connector.attempts.count == 1)
        #expect(await harness.client.currentState == .stopped(.pinMismatch))
    }

    @Test func wrongPinAtTheTicketCallAlsoStopsHard() async {
        let harness = Harness()
        harness.tickets.failNext(.pinMismatch)
        await harness.client.start()
        await until("stopped") { await harness.client.currentState == .stopped(.pinMismatch) }
        #expect(harness.connector.attempts.isEmpty)
    }

    @Test func aRefusedTicketMeansRevokedAndABadProofRetries() async {
        let revoked = Harness()
        revoked.tickets.failNext(.ticketRefused(status: 403))
        await revoked.client.start()
        await until("revoked") { await revoked.client.currentState == .stopped(.revoked) }

        let skewed = Harness()
        skewed.tickets.failNext(.ticketRefused(status: 401))
        await skewed.client.start()
        await until("waiting") {
            await skewed.client.currentState == .waiting(attempt: 1, delay: .seconds(1))
        }
        await skewed.client.stop()
    }
}

// MARK: - Reconnect, close codes

@Suite("Reconnect and close codes")
struct ReconnectTests {
    private func connected() async -> (Harness, FakeSocket) {
        let harness = Harness()
        let socket = FakeSocket()
        harness.connector.script(.socket(socket))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        return (harness, socket)
    }

    @Test func goingAwayReconnectsWithBackoffAndANewTicket() async {
        let (harness, first) = await connected()
        let second = FakeSocket()
        harness.connector.script(.socket(second))

        await first.serverClose(code: 1001)
        await until("waiting") {
            await harness.client.currentState == .waiting(attempt: 1, delay: .seconds(1))
        }
        #expect(harness.connector.attempts.count == 1)

        await harness.advanceOnceSleeping(by: .seconds(1))
        await until("reconnected") { await harness.client.currentState == .connected(nameEndpoint) }
        #expect(harness.tickets.minted == 2)
        #expect(harness.connector.attempts[1].subprotocols == ["lw.v1", "ticket.tkt-2"])
        await harness.client.stop()
    }

    @Test func repeatedFailuresBackOffLonger() async {
        let harness = Harness()
        // Four endpoints fail per round, so two rounds fail before the socket opens.
        for _ in 0..<8 { harness.connector.script(.fail(.network)) }
        harness.connector.script(.socket(FakeSocket()))
        await harness.client.start()
        await until("first wait") {
            await harness.client.currentState == .waiting(attempt: 1, delay: .seconds(1))
        }
        await harness.advanceOnceSleeping(by: .seconds(1))
        await until("second wait") {
            await harness.client.currentState == .waiting(attempt: 2, delay: .seconds(2))
        }
        await harness.advanceOnceSleeping(by: .seconds(2))
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        await harness.client.stop()
    }

    @Test func reauthMintsANewTicketAtOnceWithoutWaiting() async {
        let (harness, first) = await connected()
        let second = FakeSocket()
        harness.connector.script(.socket(second))

        await first.serverClose(code: 4401)
        await until("reconnected") { harness.connector.attempts.count == 2 }
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        #expect(harness.tickets.minted == 2)
        await harness.client.stop()
    }

    @Test func revokedOrDisabledStopsAndDoesNotRetry() async {
        let (harness, socket) = await connected()
        await socket.serverClose(code: 4403)
        await until("stopped") { await harness.client.currentState == .stopped(.revokedOrDisabled) }

        harness.clock.advance(by: .seconds(3600))
        await quiesce()
        #expect(harness.connector.attempts.count == 1)
    }

    @Test func theClosingReasonTellsRevokedFromKillSwitch() async {
        let (harness, socket) = await connected()
        await socket.serverEvent("closing", data: .object(["reason": .string("kill_switch")]))
        await socket.serverClose(code: 4403)
        await until("disabled") { await harness.client.currentState == .stopped(.disabled) }

        let (other, otherSocket) = await connected()
        await otherSocket.serverEvent("closing", data: .object(["reason": .string("revoked")]))
        await otherSocket.serverClose(code: 4403)
        await until("revoked") { await other.client.currentState == .stopped(.revoked) }
    }

    @Test func replacedStaysQuiet() async {
        let (harness, socket) = await connected()
        await socket.serverClose(code: 4409)
        await until("stopped") { await harness.client.currentState == .stopped(.replaced) }

        harness.clock.advance(by: .seconds(3600))
        await harness.client.appDidBecomeActive()
        await quiesce()
        #expect(harness.connector.attempts.count == 1)
    }

    @Test func resumeStartsAgainAfterAStop() async {
        let (harness, socket) = await connected()
        await socket.serverClose(code: 4409)
        await until("stopped") { await harness.client.currentState == .stopped(.replaced) }

        harness.connector.script(.socket(FakeSocket()))
        await harness.client.resume()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        await harness.client.stop()
    }

    @Test func theTwelveHourCapReconnectsBeforeTheDesktopCloses() async {
        let (harness, first) = await connected()
        let second = FakeSocket()
        harness.connector.script(.socket(second))

        await harness.advanceOnceSleeping(by: .seconds(12 * 3600 - 60))
        await until("reconnected") { harness.connector.attempts.count == 2 }
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        #expect(await first.closed)
        #expect(harness.tickets.minted == 2)
        await harness.client.stop()
    }

    @Test func endpointChangedMovesThePortAndTellsTheCaller() async {
        let (harness, first) = await connected()
        let notices = await harness.client.notices()
        harness.connector.script(.socket(FakeSocket()))

        await first.serverEvent("endpoint_changed", data: .object(["port": .int(38852)]))
        await first.serverClose(code: 1001)
        var iterator = notices.makeAsyncIterator()
        #expect(await iterator.next() == .endpointChanged(port: 38852))

        await until("waiting") {
            if case .waiting = await harness.client.currentState { true } else { false }
        }
        await harness.advanceOnceSleeping(by: .seconds(1))
        await until("reconnected") { harness.connector.attempts.count == 2 }
        #expect(harness.connector.attempts[1].endpoint == Endpoint(host: "mac.tail1234.ts.net", port: 38852))
        await harness.client.stop()
    }

    @Test func eventsReachTheEventStreamTypedAndResponsesDoNot() async {
        let (harness, socket) = await connected()
        let events = await harness.client.events()
        await socket.serverEvent("needs", data: .object(["count": .int(3)]))
        var iterator = events.makeAsyncIterator()
        guard case .needs(let needs)? = await iterator.next() else {
            Issue.record("expected a needs event")
            return
        }
        #expect(needs.count == 3)
        await harness.client.stop()
    }
}

// MARK: - Streams end on stop

@Suite("Streams end on stop")
struct StreamFinishTests {
    @Test func stopEndsEveryStream() async {
        let harness = Harness()
        harness.connector.script(.socket(FakeSocket()))
        let states = await harness.client.states()
        let events = await harness.client.events()
        let notices = await harness.client.notices()
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }

        await harness.client.stop()

        for await _ in states {}
        for await _ in events {}
        for await _ in notices {}
    }

    @Test func resumeKeepsTheStreamsOpen() async {
        let harness = Harness()
        harness.connector.script(.socket(FakeSocket()), .socket(FakeSocket()))
        let states = await harness.client.states()
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }

        await harness.client.resume()
        await until("connected again") { await harness.client.currentState == .connected(nameEndpoint) }

        var iterator = states.makeAsyncIterator()
        var last: ConnectionState?
        while let next = await iterator.next() {
            last = next
            if next == .connected(nameEndpoint), harness.connector.attempts.count == 2 { break }
        }
        #expect(last == .connected(nameEndpoint))
        await harness.client.stop()
    }

    @Test func aStreamMadeAfterStopStillWorksOnRestart() async {
        let harness = Harness()
        harness.connector.script(.socket(FakeSocket()), .socket(FakeSocket()))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        await harness.client.stop()

        let states = await harness.client.states()
        await harness.client.start()
        var iterator = states.makeAsyncIterator()
        while let next = await iterator.next() {
            if next == .connected(nameEndpoint) { break }
        }
        #expect(await harness.client.currentState == .connected(nameEndpoint))
        await harness.client.stop()
    }
}
