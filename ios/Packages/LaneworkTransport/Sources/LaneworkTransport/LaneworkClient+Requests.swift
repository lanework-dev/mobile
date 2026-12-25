import Foundation
import LaneworkProtocol
import LaneworkStore

// Reading, requests and the outbox.
extension LaneworkClient {
    // MARK: Reading

    func readLoop(_ sock: any TransportSocket) async -> SocketEnd {
        let end: SocketEnd
        while true {
            do {
                handle(try await sock.receive())
            } catch let closure as SocketClosure {
                end = .closed(code: closure.code)
                break
            } catch {
                end = .failed
                break
            }
        }
        failPending(TransportError.connectionLost)
        return end
    }

    func handle(_ text: String) {
        guard let envelope = try? JSONDecoder().decode(MobileEnvelope.self, from: Data(text.utf8)) else {
            return
        }
        switch envelope {
        case .response(let frame):
            if frame.id == revokeRequestId, case .success = frame.outcome { revokeAcknowledged = true }
            complete(frame.id, .success(frame))
        case .event(let frame):
            guard let event = try? MobileEvent(frame) else { return }
            note(event)
            eventStream.yield(event)
        case .request, .unknown:
            break
        }
    }

    /// What the client itself keeps from an event, before it goes on to the listeners.
    private func note(_ event: MobileEvent) {
        switch event {
        case .closing(let closing):
            closingReason = closing.reason
        case .sendState(let ended):
            if heldLedger.apply(ended, at: clock.now()) { heldChanged() }
        case .endpointChanged(let changed):
            if let newPort = UInt16(exactly: changed.port), newPort > 0 {
                port = newPort
                lastGood = nil
                noticeStream.yield(.endpointChanged(port: newPort))
            }
        default:
            break
        }
    }

    // MARK: Requests

    func encode(_ command: some MobileCommand) throws -> (params: JSONValue, clientId: String) {
        let params = try JSONValue(encoding: command)
        guard case .object(let fields) = params, case .string(let clientId)? = fields["clientId"] else {
            throw TransportError.missingClientId
        }
        return (params, clientId)
    }

    func perform(
        method: MobileMethod, params: JSONValue, clientId: String?, timeout: Duration
    ) async throws -> ResponseFrame {
        guard socket != nil else { throw TransportError.notConnected }
        var proof: String?
        if method.requiresProof {
            guard let signer, let clientId else { throw TransportError.proofFailed }
            do {
                proof = try await signer(method, clientId, params)
            } catch TransportError.authenticationCancelled {
                // Not sent, not queued: the caller shows that the user cancelled.
                throw TransportError.authenticationCancelled
            } catch {
                throw TransportError.proofFailed
            }
        }
        guard let sock = socket else { throw TransportError.notConnected }
        requestCounter += 1
        let id = "r\(requestCounter)"
        if method == .deviceRevoke { revokeRequestId = id }
        let frame = RequestFrame(id: id, method: method.wire, params: params, proof: proof)
        let data = try JSONEncoder().encode(MobileEnvelope.request(frame))
        let text = String(bytes: data, encoding: .utf8) ?? ""
        let clock = self.clock
        // A cancelled caller leaves at once: its timer and pending entry go, and nothing is left
        // waiting for a response nobody reads.
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timer = Task {
                    do {
                        try await clock.sleep(for: timeout)
                        self.complete(id, .failure(TransportError.timeout))
                    } catch {}
                }
                pending[id] = Pending(continuation: continuation, timer: timer)
                // Cancelled before the entry existed: the handler below found nothing to complete.
                if Task.isCancelled {
                    complete(id, .failure(CancellationError()))
                    return
                }
                Task {
                    do {
                        try await sock.send(text)
                    } catch {
                        self.complete(id, .failure(TransportError.network))
                    }
                }
            }
        } onCancel: {
            Task { await self.complete(id, .failure(CancellationError())) }
        }
    }

    func complete(_ id: String, _ result: Result<ResponseFrame, any Error>) {
        guard let entry = pending.removeValue(forKey: id) else { return }
        entry.timer.cancel()
        entry.continuation.resume(with: result)
    }

    func failPending(_ error: any Error) {
        for id in Array(pending.keys) { complete(id, .failure(error)) }
    }

    // MARK: Outbox

    /// Queues a prompt or a stop for sending, and returns its `clientId`. It is stored first
    /// (so it survives an app kill), then sent when a socket is up, and sent again with the
    /// same `clientId` after a reconnect or a relaunch until the desktop answers, so the
    /// desktop applies it once. Only `sessions.send` and `sessions.stop` may wait here: a
    /// permission answer throws ``TransportError/notQueueable(method:)`` and is never stored.
    @discardableResult
    public func enqueue<C: MobileCommand>(_ command: C) async throws -> String {
        guard OutboxPolicy.queueableMethods.contains(C.method.wire) else {
            throw TransportError.notQueueable(method: C.method.wire)
        }
        let (params, clientId) = try encode(command)
        await restoreOutbox()
        if !outbox.contains(where: { $0.clientId == clientId }) {
            if let persistence {
                let payload = try JSONEncoder().encode(params)
                try await persistence.add(
                    OutboxEntry(
                        clientId: clientId, method: C.method.wire, payload: payload, createdAt: clock.now()))
            }
            // The store call suspended: another caller may have queued the same id meanwhile.
            if !outbox.contains(where: { $0.clientId == clientId }) {
                outbox.append(OutboxItem(clientId: clientId, method: C.method, params: params))
            }
        }
        startDrain()
        return clientId
    }

    /// Loads the queue saved by an earlier launch, once. The supervisor does this before its
    /// first attempt; call it earlier to show pending messages before the socket is up.
    public func restoreOutbox() async {
        guard let persistence else { return }
        if restoreTask == nil {
            restoreTask = Task { await self.loadOutbox(persistence) }
        }
        await restoreTask?.value
    }

    private func loadOutbox(_ persistence: any OutboxPersisting) async {
        let saved = (try? await persistence.list()) ?? []
        var restored: [OutboxItem] = []
        for entry in saved {
            guard OutboxPolicy.queueableMethods.contains(entry.method),
                let params = try? JSONDecoder().decode(JSONValue.self, from: entry.payload)
            else {
                // Damaged or not something that may wait: drop it.
                try? await persistence.remove(clientId: entry.clientId)
                continue
            }
            restored.append(
                OutboxItem(clientId: entry.clientId, method: MobileMethod(wire: entry.method), params: params)
            )
        }
        let current = outbox
        outbox = restored.filter { item in !current.contains { $0.clientId == item.clientId } } + current
    }

    /// Forgets every queued command, here and on disk. Call it when the phone is unpaired.
    public func clearOutbox() async {
        outbox = []
        restoreTask = Task {}
        try? await persistence?.wipe()
        await clearHeld()
    }

    func finish(_ item: OutboxItem) async {
        outbox.removeAll { $0.clientId == item.clientId }
        try? await persistence?.remove(clientId: item.clientId)
    }

    /// Keeps the last 50: a phone does not queue more than a few prompts.
    private func settle(_ item: OutboxItem, _ outcome: SettledOutboxItem.Outcome) {
        settled.removeAll { $0.clientId == item.clientId }
        settled.append(
            SettledOutboxItem(
                clientId: item.clientId, method: item.method, params: item.params, outcome: outcome))
        if settled.count > 50 { settled.removeFirst(settled.count - 50) }
    }

    func startDrain() {
        guard drainTask == nil, socket != nil, case .connected = state, !outbox.isEmpty else { return }
        drainTask = Task { await self.drainLoop() }
    }

    /// Sends queued commands one at a time, oldest first, each until the desktop answers.
    func drainLoop() async {
        drain: while socket != nil, !Task.isCancelled, let item = outbox.first {
            do {
                let response = try await perform(
                    method: item.method, params: item.params, clientId: item.clientId,
                    timeout: configuration.requestTimeout)
                switch response.outcome {
                case .success(let result):
                    await finish(item)
                    var held = false
                    if case .object(let fields) = result, case .bool(true)? = fields["held"] { held = true }
                    if held { settle(item, .held) }
                    if held, case .object(let fields) = result, case .string(let sendId)? = fields["sendId"],
                        let params = try? item.params.decoded(as: SessionsSendParams.self) {
                        await recordHeld(sendId: sendId, params: params)
                    }
                    noticeStream.yield(.outboxDelivered(clientId: item.clientId, held: held))
                case .failure(let error):
                    // A retryable error keeps the item and waits for the next socket.
                    if error.retryable { break drain }
                    await finish(item)
                    settle(item, .rejected(code: error.code.wire))
                    noticeStream.yield(.outboxRejected(clientId: item.clientId, code: error.code.wire))
                }
            } catch TransportError.authenticationCancelled {
                // The user refused to sign: the command is dropped, not kept to ask again.
                await finish(item)
                settle(item, .rejected(code: "cancelled"))
                noticeStream.yield(.outboxRejected(clientId: item.clientId, code: "cancelled"))
            } catch {
                break drain
            }
        }
        drainTask = nil
    }

    func setState(_ new: ConnectionState) {
        guard new != state else { return }
        state = new
        stateStream.yield(new)
    }
}
