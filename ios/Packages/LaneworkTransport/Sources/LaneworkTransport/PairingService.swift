import Foundation
import LaneworkPairing
import LaneworkProtocol

/// `GET /v1/hello`: what any caller may see before pairing (contracts `PublicHello`).
public struct PublicHello: Codable, Equatable, Sendable {
    public let `protocol`: Int
    public let capabilities: [String]
    public let desktopId: String
    public let pairingOpen: Bool
    /// 32 random bytes, base64url, valid 60 seconds and once. A pair request signs it.
    public let nonce: String
}

/// `POST /v1/pair`'s body (contracts `PairRequest`). It holds the pairing secret: never log it.
public struct PairRequest: Codable, Sendable {
    public let clientId: String
    public let codeId: String
    public let secret: String
    public let deviceName: String
    public let devicePublicKey: DevicePublicKey.JWK
    public let nonce: String
    public let signature: String

    public init(
        clientId: String, codeId: String, secret: String, deviceName: String,
        devicePublicKey: DevicePublicKey.JWK, nonce: String, signature: String
    ) {
        self.clientId = clientId
        self.codeId = codeId
        self.secret = secret
        self.deviceName = deviceName
        self.devicePublicKey = devicePublicKey
        self.nonce = nonce
        self.signature = signature
    }
}

extension PairRequest: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "PairRequest(redacted)" }
    public var debugDescription: String { description }
}

/// `POST /v1/pair`'s answer, sent once the person clicked Allow on the Mac.
public struct PairResult: Codable, Equatable, Sendable {
    public let device: DeviceView
    public let desktop: DesktopInfo
    public let capabilities: [String]
    public let serverTime: String

    public init(device: DeviceView, desktop: DesktopInfo, capabilities: [String], serverTime: String) {
        self.device = device
        self.desktop = desktop
        self.capabilities = capabilities
        self.serverTime = serverTime
    }
}

/// Why a pairing call failed. None of them carries a secret.
public enum PairingHTTPError: Error, Equatable, Sendable {
    /// The server key is not the pinned one: this is not your Mac.
    case pinMismatch
    /// No answer (unreachable, timed out, connection dropped).
    case network
    /// An answer this build cannot read.
    case badResponse
    /// 404 `pairing_closed`: the code is expired, used or not the open one.
    case closed
    /// 401 `pairing_failed`: the code, nonce or signature was refused.
    case rejected
    /// 403 `pair_denied`: the person clicked Deny on the Mac.
    case denied
    /// 408 `pair_timeout`: nobody answered on the Mac in time.
    case timedOut
    /// 409 `device_limit`: the Mac cannot take another phone.
    case deviceLimit
    /// 429: too many tries.
    case rateLimited
    /// 400: the desktop did not accept the request shape.
    case invalid
}

/// The two unauthenticated pairing calls. The real one checks the SPKI pin; tests fake it.
public protocol PairingService: Sendable {
    func hello(endpoint: Endpoint) async throws -> PublicHello
    /// Answers only after the person clicked Allow on the Mac, which can take minutes.
    /// Cancelling the task hangs up, and the Mac then closes the code.
    func pair(endpoint: Endpoint, request: PairRequest) async throws -> PairResult
}

extension URLSessionTransport: PairingService {
    /// How long `POST /v1/pair` may wait for Allow: the life of a code.
    static let pairWait: TimeInterval = 15 * 60

    public func hello(endpoint: Endpoint) async throws -> PublicHello {
        guard let url = endpoint.url(path: TransportPaths.hello) else { throw PairingHTTPError.badResponse }
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.httpMethod = "GET"
        let (data, http) = try await run(request)
        guard http.statusCode == 200 else { throw Self.error(forStatus: http.statusCode) }
        guard let hello = try? JSONDecoder().decode(PublicHello.self, from: data) else {
            throw PairingHTTPError.badResponse
        }
        return hello
    }

    public func pair(endpoint: Endpoint, request body: PairRequest) async throws -> PairResult {
        guard let url = endpoint.url(path: TransportPaths.pair),
            let payload = try? JSONEncoder().encode(body)
        else { throw PairingHTTPError.badResponse }
        var request = URLRequest(url: url, timeoutInterval: Self.pairWait)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, http) = try await run(request)
        guard http.statusCode == 200 else { throw Self.error(forStatus: http.statusCode) }
        guard let result = try? JSONDecoder().decode(PairResult.self, from: data) else {
            throw PairingHTTPError.badResponse
        }
        return result
    }

    private func run(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        delegate.resetMismatch()
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw PairingHTTPError.badResponse }
            return (data, http)
        } catch let error as PairingHTTPError {
            throw error
        } catch {
            if delegate.takeMismatch() { throw PairingHTTPError.pinMismatch }
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw PairingHTTPError.network
        }
    }

    static func error(forStatus status: Int) -> PairingHTTPError {
        switch status {
        case 400: .invalid
        case 401: .rejected
        case 403: .denied
        case 404: .closed
        case 408: .timedOut
        case 409: .deviceLimit
        case 429: .rateLimited
        default: .badResponse
        }
    }
}
