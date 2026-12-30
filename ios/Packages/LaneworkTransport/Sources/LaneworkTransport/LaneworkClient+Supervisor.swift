import Foundation
import LaneworkProtocol
import LaneworkStore

// The reconnect supervisor: one loop owns every connection attempt.
extension LaneworkClient {
    // MARK: Supervisor

    func run() async {
        var attempt = 0
        await restoreOutbox()
        await restoreHeld()
        while !Task.isCancelled {
            setState(.connecting)
            let outcome = await connectAndServe()
            if Task.isCancelled { return }
            switch outcome {
            case .stop(let reason):
                setState(.stopped(reason))
                return
            case .finished:
                setState(.idle)
                return
            case .immediate:
                attempt = 0
            case .retry(let connected):
                attempt = connected ? 1 : attempt + 1
                let delay = configuration.backoff.delay(attempt: attempt)
                setState(.waiting(attempt: attempt, delay: delay))
                await sleepOrWake(delay)
            }
        }
    }

    func sleepOrWake(_ delay: Duration) async {
        let clock = self.clock
        let task = Task<Void, Never> { _ = try? await clock.sleep(for: delay) }
        sleepTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        sleepTask = nil
    }

    /// The last endpoint that worked first. Then the port from the link on every host (the name, then
    /// the address), and only after that the fallback port on every host: a name that does not answer
    /// must not cost two attempts before the address is tried.
    func candidateEndpoints() -> [Endpoint] {
        var ports = [port]
        if port <= UInt16.max - TransportConfiguration.portFallbackOffset {
            ports.append(port + TransportConfiguration.portFallbackOffset)
        }
        var list: [Endpoint] = []
        if let lastGood { list.append(lastGood) }
        for candidatePort in ports {
            for host in configuration.hosts {
                let endpoint = Endpoint(host: host, port: candidatePort)
                if !list.contains(endpoint) { list.append(endpoint) }
            }
        }
        return list
    }

    enum OpenResult {
        case opened(any TransportSocket, Endpoint)
        case failed(Outcome)
    }

    /// HTTP status of a gateway that does not know the host it was reached by (an older desktop asked
    /// by a name): the address may still work.
    static let misdirectedStatus = 421

    /// A fresh ticket proof for one address. Signing never prompts for Face ID.
    private func authorize() async -> Authorization {
        do {
            return .header(try await authorizer())
        } catch TransportError.authenticationCancelled {
            // The user said no. Asking again on a timer would be a prompt storm.
            return .end(.stop(.authenticationCancelled))
        } catch {
            return .end(.retry(connected: false))
        }
    }

    private enum Authorization {
        case header(String)
        case end(Outcome)
    }

    /// What one failed attempt means for the round.
    private enum Refusal {
        /// The round is over, with this outcome.
        case end(Outcome)
        /// Go on to the next address.
        case tryNext
        /// The gateway does not know the host it was reached by: skip that host's other port too.
        case skipHost
    }

    private static func afterRefusal(_ error: any Error) -> Refusal {
        switch error {
        case TransportError.pinMismatch: .end(.stop(.pinMismatch))
        case TransportError.ticketRefused(let status) where status == 403: .end(.stop(.revoked))
        case TransportError.ticketRefused(let status) where status == misdirectedStatus: .skipHost
        // 401: a bad proof or a clock that is off. Another address gives the same answer.
        case TransportError.ticketRefused: .end(.retry(connected: false))
        case is CancellationError: .end(.retry(connected: false))
        default: .tryNext
        }
    }

    func openSocket() async -> OpenResult {
        // Hosts that answered "not by that name" this round: their other port is skipped too.
        var misdirected: Set<String> = []
        for endpoint in candidateEndpoints() {
            if Task.isCancelled { return .failed(.retry(connected: false)) }
            if misdirected.contains(endpoint.host) { continue }
            let authorization: String
            switch await authorize() {
            case .header(let header): authorization = header
            case .end(let outcome): return .failed(outcome)
            }
            do {
                let ticket = try await tickets.mintTicket(endpoint: endpoint, authorization: authorization)
                let opened = try await connector.open(
                    endpoint: endpoint, subprotocols: TransportSubprotocol.offered(ticket: ticket))
                return .opened(opened, endpoint)
            } catch {
                switch Self.afterRefusal(error) {
                case .end(let outcome): return .failed(outcome)
                case .tryNext: continue
                case .skipHost: misdirected.insert(endpoint.host)
                }
            }
        }
        return .failed(.retry(connected: false))
    }

    func connectAndServe() async -> Outcome {
        let sock: any TransportSocket
        let endpoint: Endpoint
        switch await openSocket() {
        case .failed(let outcome): return outcome
        case .opened(let opened, let address): (sock, endpoint) = (opened, address)
        }
        socket = sock
        socketToken += 1
        lastGood = endpoint
        closingReason = nil
        revokeAcknowledged = false
        revokeRequestId = nil
        forceReconnect = false
        let reader = Task { await self.readLoop(sock) }

        do {
            try await sayHello()
        } catch let error as ErrorBody where error.code == .revoked {
            await closeAndWait(sock, reader)
            return .stop(.revoked)
        } catch {
            let end = await closeAndWait(sock, reader)
            return decide(end, connected: false)
        }
        setState(.connected(endpoint))
        startDrain()

        // The 12 hour cap: when the timer fires it closes our end, and the reader ends.
        let timer = startLifetimeTimer(sock)
        let end = await reader.value
        timer.cancel()
        await cleanUpSocket()
        return forceReconnect ? .immediate : decide(end, connected: true)
    }

    /// Closes the socket and asks for an immediate reconnect once the socket's lifetime is up.
    func startLifetimeTimer(_ sock: any TransportSocket) -> Task<Void, Never> {
        let clock = self.clock
        let lifetime = configuration.socketLifetime
        return Task {
            do {
                try await clock.sleep(for: lifetime)
                forceReconnect = true
                await sock.close(code: 1000)
            } catch {}
        }
    }

    /// Closes our end, waits for the reader to finish, and drops the socket state.
    @discardableResult
    func closeAndWait(_ sock: any TransportSocket, _ reader: Task<SocketEnd, Never>) async -> SocketEnd {
        await sock.close(code: 1000)
        let end = await reader.value
        await cleanUpSocket()
        return end
    }

    /// What a close code means (`CloseCode`): 1001 backoff, 4401 reauth now, 4403 stop, 4409 stay quiet.
    func decide(_ end: SocketEnd, connected: Bool) -> Outcome {
        guard case .closed(let code?) = end else { return .retry(connected: connected) }
        switch CloseCode(code: code) {
        case .goingAway: return .retry(connected: connected)
        case .reauth: return .immediate
        case .disabledOrRevoked:
            // We asked for this and the desktop answered: not a removal to explain.
            if revokeAcknowledged { return .finished }
            switch closingReason {
            case .some(.killSwitch): return .stop(.disabled)
            case .some(.revoked): return .stop(.revoked)
            default: return .stop(.revokedOrDisabled)
            }
        case .replaced: return .stop(.replaced)
        case .unknown: return .retry(connected: connected)
        }
    }

    func cleanUpSocket() async {
        socket = nil
        failPending(TransportError.connectionLost)
        let task = drainTask
        task?.cancel()
        await task?.value
        drainTask = nil
    }

    func sayHello() async throws {
        let hello = Hello(client: configuration.client, capabilities: configuration.capabilities)
        let (params, clientId) = try encode(hello)
        let response = try await perform(
            method: .hello, params: params, clientId: clientId, timeout: configuration.requestTimeout)
        let result = try response.result(for: Hello.self)
        desktopCapabilities = result.capabilities
        await restoreHeld()
        if heldLedger.observe(epoch: result.epoch) { heldChanged() } else { scheduleHeldSave() }
        let change: EpochChange?
        do {
            change = try await epochs.observeEpoch(
                desktopId: configuration.desktopId, epoch: result.epoch, observedAt: clock.now())
        } catch {
            change = nil
        }
        // A new epoch drops the cursors in the Store; the caller takes snapshots.
        // If the Store could not say, assume the worst.
        switch change {
        case .some(.changed), .none: noticeStream.yield(.snapshotRequired)
        default: break
        }
    }
}
