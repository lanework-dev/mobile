import Foundation
import Network

/// Asks iOS for local network access before the first connection to a LAN address.
public protocol LocalNetworkAuthorizing: Sendable {
    /// Returns once the prompt was answered, or after a short wait. Never throws:
    /// the connection attempt that follows shows the real outcome.
    func prepare(host: String, port: UInt16) async
}

public enum LocalAddress {
    /// Whether reaching `host` needs the local network permission. Tailscale
    /// addresses (100.64.0.0/10) and MagicDNS names do not.
    public static func needsLocalNetwork(_ host: String) -> Bool {
        let lower = host.lowercased()
        if lower.hasSuffix(".local") { return true }
        if lower.contains(":") {
            return lower.hasPrefix("fe80:") || lower.hasPrefix("fc") || lower.hasPrefix("fd")
        }
        let parts = lower.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else { return false }
        switch (parts[0], parts[1]) {
        case (10, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        default: return false
        }
    }
}

/// Opens a short TCP connection to the LAN address, which makes iOS show its
/// local network prompt, and waits until it is answered.
public struct SystemLocalNetworkAuthorizer: LocalNetworkAuthorizing {
    private let patience: Duration

    public init(patience: Duration = .seconds(20)) { self.patience = patience }

    public func prepare(host: String, port: UInt16) async {
        guard LocalAddress.needsLocalNetwork(host), let port = NWEndpoint.Port(rawValue: port) else { return }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        let gate = Gate()
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: gate.open()
            default: break
            }
        }
        connection.start(queue: .global(qos: .userInitiated))
        let timeout = Task { [patience] in
            try? await Task.sleep(for: patience)
            gate.open()
        }
        await gate.wait()
        timeout.cancel()
        connection.cancel()
    }
}

/// Opens once; waiters resume when it does.
private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func open() {
        lock.lock()
        isOpen = true
        let pending = waiters
        waiters = []
        lock.unlock()
        pending.forEach { $0.resume() }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if isOpen {
                lock.unlock()
                continuation.resume()
            } else {
                waiters.append(continuation)
                lock.unlock()
            }
        }
    }
}
