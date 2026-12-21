/// Why a request failed (`ERROR_CODES`). The message beside it is a fixed
/// sentence, never an engine error verbatim.
public enum ErrorCode: WireEnum {
    /// No valid proof, ticket or session.
    case unauthorized
    /// The device lacks the method's scope.
    case forbiddenScope
    /// Slow down; retryable.
    case rateLimited
    /// The card, session or project is gone or not shared with this device.
    case gone
    /// A conductor runs the session; the phone only watches.
    case managed
    /// A card's worker session; not sendable from the phone.
    case worker
    /// A terminal runs the session; Lanework cannot send to it.
    case terminal
    /// The desktop is starting or the thing is not open yet.
    case notReady
    /// The request is malformed or breaks a limit.
    case invalid
    /// The desktop lacks the capability the method needs.
    case unsupportedCapability
    /// The desktop does not know the method.
    case unsupportedMethod
    /// The device was revoked on the Mac; forget the pairing.
    case revoked
    /// The frame or the answer is over a cap.
    case tooLarge
    /// The desktop failed; nothing more is said.
    case `internal`
    /// The Assistant is answering; try again when it is done (contracts 0.12.0).
    case busy
    /// A code this build does not know.
    case unknown(String)

    /// Every known code.
    public static var known: [ErrorCode] {
        [
            .unauthorized, .forbiddenScope, .rateLimited, .gone, .managed, .worker, .terminal,
            .notReady, .invalid, .unsupportedCapability, .unsupportedMethod, .revoked, .tooLarge,
            .internal, .busy,
        ]
    }

    /// The code as it travels.
    public var wire: String {
        switch self {
        case .unauthorized: "unauthorized"
        case .forbiddenScope: "forbidden_scope"
        case .rateLimited: "rate_limited"
        case .gone: "gone"
        case .managed: "managed"
        case .worker: "worker"
        case .terminal: "terminal"
        case .notReady: "not_ready"
        case .invalid: "invalid"
        case .unsupportedCapability: "unsupported_capability"
        case .unsupportedMethod: "unsupported_method"
        case .revoked: "revoked"
        case .tooLarge: "too_large"
        case .internal: "internal"
        case .busy: "busy"
        case .unknown(let raw): raw
        }
    }
}

/// The error half of a response.
public struct ErrorBody: Codable, Hashable, Sendable, Error {
    /// What failed.
    public var code: ErrorCode
    /// A fixed sentence for people.
    public var message: String
    /// The same request may succeed later.
    public var retryable: Bool

    /// Creates an error body.
    public init(code: ErrorCode, message: String, retryable: Bool) {
        self.code = code
        self.message = message
        self.retryable = retryable
    }
}

/// A phone's command. `params` always holds `clientId`.
public struct RequestFrame: Codable, Hashable, Sendable {
    /// Unique per request on one socket; echoed by the response.
    public var id: String
    /// The method name, for example `sessions.send`.
    public var method: String
    /// The method's params.
    public var params: JSONValue
    /// A compact JWS (`CommandProof`) on `sessions.send`, `sessions.stop`, `permission.answer`
    /// and `device.revoke`.
    public var proof: String?

    /// Creates a request frame.
    public init(id: String, method: String, params: JSONValue, proof: String? = nil) {
        self.id = id
        self.method = method
        self.params = params
        self.proof = proof
    }

    /// Builds the frame for a typed command.
    public init<C: MobileCommand>(id: String, command: C, proof: String? = nil) throws {
        self.init(id: id, method: C.method.wire, params: try JSONValue(encoding: command), proof: proof)
    }
}

/// The desktop's answer to a request.
public struct ResponseFrame: Hashable, Sendable {
    /// Success carries a result; failure carries an error.
    public enum Outcome: Hashable, Sendable {
        /// `ok: true` with the method's result.
        case success(JSONValue)
        /// `ok: false` with the error.
        case failure(ErrorBody)
    }

    /// The id of the request answered.
    public var id: String
    /// The result or the error.
    public var outcome: Outcome

    /// Creates a response frame.
    public init(id: String, outcome: Outcome) {
        self.id = id
        self.outcome = outcome
    }

    /// Decodes the result as the command's result type, or throws the ``ErrorBody``.
    public func result<C: MobileCommand>(for _: C.Type) throws -> C.Result {
        switch outcome {
        case .success(let value): return try value.decoded(as: C.Result.self)
        case .failure(let error): throw error
        }
    }
}

/// Something the desktop says unasked. `sub` and `seq` are set for a subscription.
public struct EventFrame: Codable, Hashable, Sendable {
    /// The event name; a phone ignores names it does not know.
    public var event: String
    /// The subscription id, on subscribed events.
    public var sub: String?
    /// That conversation's cursor, on subscribed events.
    public var seq: Int?
    /// The event's data.
    public var data: JSONValue

    /// Creates an event frame.
    public init(event: String, sub: String? = nil, seq: Int? = nil, data: JSONValue) {
        self.event = event
        self.sub = sub
        self.seq = seq
        self.data = data
    }
}

/// One JSON text frame. Mirrors `MobileEnvelope`: the contracts tell frames
/// apart by `type` (`request`, `response`, `event`), not by `{v,id,t,m,p}`.
public enum MobileEnvelope: Sendable, Hashable, Codable {
    /// A command from the phone.
    case request(RequestFrame)
    /// The answer to a command.
    case response(ResponseFrame)
    /// An unasked event.
    case event(EventFrame)
    /// A frame type this build does not know; ignore it, never close the socket.
    case unknown(type: String)

    private enum Key: String, CodingKey {
        case type, id, method, params, proof, succeeded = "ok", result, error, event, sub, seq, data
    }

    /// Decodes a frame by its `type`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "request":
            self = .request(
                RequestFrame(
                    id: try container.decode(String.self, forKey: .id),
                    method: try container.decode(String.self, forKey: .method),
                    // Assumption: a missing `params` reads as an empty object.
                    params: try container.decodeIfPresent(JSONValue.self, forKey: .params) ?? .object([:]),
                    proof: try container.decodeIfPresent(String.self, forKey: .proof)))
        case "response":
            let id = try container.decode(String.self, forKey: .id)
            if try container.decode(Bool.self, forKey: .succeeded) {
                let result = try container.decodeIfPresent(JSONValue.self, forKey: .result) ?? .object([:])
                self = .response(ResponseFrame(id: id, outcome: .success(result)))
            } else {
                let error = try container.decode(ErrorBody.self, forKey: .error)
                self = .response(ResponseFrame(id: id, outcome: .failure(error)))
            }
        case "event":
            self = .event(
                EventFrame(
                    event: try container.decode(String.self, forKey: .event),
                    sub: try container.decodeIfPresent(String.self, forKey: .sub),
                    seq: try container.decodeIfPresent(Int.self, forKey: .seq),
                    data: try container.decodeIfPresent(JSONValue.self, forKey: .data) ?? .object([:])))
        default:
            self = .unknown(type: type)
        }
    }

    /// Encodes a frame with its `type`.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        switch self {
        case .request(let frame):
            try container.encode("request", forKey: .type)
            try container.encode(frame.id, forKey: .id)
            try container.encode(frame.method, forKey: .method)
            try container.encode(frame.params, forKey: .params)
            try container.encodeIfPresent(frame.proof, forKey: .proof)
        case .response(let frame):
            try container.encode("response", forKey: .type)
            try container.encode(frame.id, forKey: .id)
            switch frame.outcome {
            case .success(let result):
                try container.encode(true, forKey: .succeeded)
                try container.encode(result, forKey: .result)
            case .failure(let error):
                try container.encode(false, forKey: .succeeded)
                try container.encode(error, forKey: .error)
            }
        case .event(let frame):
            try container.encode("event", forKey: .type)
            try container.encode(frame.event, forKey: .event)
            try container.encodeIfPresent(frame.sub, forKey: .sub)
            try container.encodeIfPresent(frame.seq, forKey: .seq)
            try container.encode(frame.data, forKey: .data)
        case .unknown(let type):
            try container.encode(type, forKey: .type)
        }
    }
}
