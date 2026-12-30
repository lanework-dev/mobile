import Foundation
import Synchronization
import Testing

@testable import LaneworkTransport

/// Connecting by the Mac's Tailscale name, with the address as the way round it.
@Suite("Connect by name")
struct ConnectByNameTests {
    private static let name = "mac.tail1234.ts.net"
    private static let address = "100.64.0.7"
    private let onName = Endpoint(host: name, port: 38842)
    private let onAddress = Endpoint(host: address, port: 38842)

    /// Counts how often the client asked for a ticket proof.
    private final class Asked: Sendable {
        private let count = Mutex(0)
        var value: Int { count.withLock { $0 } }
        func bump() { count.withLock { $0 += 1 } }
    }

    private func harness(asked: Asked = Asked()) -> Harness {
        Harness(authorizer: {
            asked.bump()
            return "Lanework-Proof test"
        })
    }

    @Test func aGatewayThatDoesNotKnowTheNameSendsThePhoneOnToTheAddress() async {
        let asked = Asked()
        let harness = harness(asked: asked)
        harness.tickets.fail(host: Self.name, .ticketRefused(status: 421))
        harness.connector.script(.socket(FakeSocket()))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(onAddress) }

        // Same round, no waiting between; the name's other port is not tried after a 421.
        #expect(harness.tickets.endpoints == [onName, onAddress])
        #expect(harness.connector.attempts.map(\.endpoint) == [onAddress])
        #expect(asked.value == 2, "one fresh proof per address asked, and no more")
        await harness.client.stop()
    }

    @Test func aNameThatDoesNotAnswerCostsOneAttemptBeforeTheAddress() async {
        let harness = harness()
        harness.tickets.fail(host: Self.name, .network)
        harness.connector.script(.socket(FakeSocket()))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(onAddress) }
        #expect(harness.tickets.endpoints == [onName, onAddress])
        await harness.client.stop()
    }

    @Test func afterTheAddressWorkedItGoesFirstAndWhenItDiesTheNameIsTried() async {
        let harness = harness()
        harness.tickets.fail(host: Self.name, .ticketRefused(status: 421))
        let first = FakeSocket()
        harness.connector.script(.socket(first))
        await harness.client.start()
        await until("on the address") { await harness.client.currentState == .connected(onAddress) }

        // The address dies; the name works now (the Mac was updated).
        harness.tickets.fail(host: Self.address, .network)
        harness.tickets.clear(host: Self.name)
        harness.connector.script(.socket(FakeSocket()))
        await first.serverClose(code: 1001)
        await until("waiting") {
            if case .waiting = await harness.client.currentState { true } else { false }
        }
        await harness.advanceOnceSleeping(by: .seconds(1))
        await until("on the name") { await harness.client.currentState == .connected(onName) }

        let endpoints = harness.tickets.endpoints
        #expect(endpoints.suffix(2) == [onAddress, onName], "the address that worked goes first")
        await harness.client.stop()
    }

    @Test func aPinMismatchOnTheNameStopsAndTheAddressIsNotTried() async {
        let harness = harness()
        harness.tickets.fail(host: Self.name, .pinMismatch)
        await harness.client.start()
        await until("stopped") { await harness.client.currentState == .stopped(.pinMismatch) }
        #expect(harness.tickets.endpoints == [onName])
        await harness.client.stop()
    }

    @Test func aRefusalOtherThan421StillEndsTheRound() async {
        let revoked = harness()
        revoked.tickets.fail(host: Self.name, .ticketRefused(status: 403))
        await revoked.client.start()
        await until("revoked") { await revoked.client.currentState == .stopped(.revoked) }
        #expect(revoked.tickets.endpoints == [onName])
        await revoked.client.stop()

        let skewed = harness()
        skewed.tickets.fail(host: Self.name, .ticketRefused(status: 401))
        await skewed.client.start()
        await until("waiting") {
            if case .waiting = await skewed.client.currentState { true } else { false }
        }
        #expect(skewed.tickets.endpoints == [onName], "401 is a bad proof: another address says the same")
        await skewed.client.stop()
    }

    @Test func aPhonePairedWithoutANameBehavesAsBefore() async {
        let harness = Harness(hosts: [Self.address])
        harness.connector.script(.fail(.network), .socket(FakeSocket()))
        await harness.client.start()
        await until("connected") {
            await harness.client.currentState == .connected(Endpoint(host: Self.address, port: 38852))
        }
        #expect(harness.tickets.endpoints == [onAddress, Endpoint(host: Self.address, port: 38852)])
        await harness.client.stop()
    }
}
