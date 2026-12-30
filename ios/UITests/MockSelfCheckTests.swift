import CryptoKit
import LaneworkPairing
import LaneworkProtocol
import LaneworkTransport
import XCTest

/// Checks of the mock itself, in the same bundle so they run with the smoke tests and need no
/// app: they are what tells a broken mock from a broken app.
@MainActor
final class MockSelfCheckTests: XCTestCase {
    /// The contracts' signed vector goes through the mock's verifier: it accepts every signed
    /// command (the second has the hard escapes) and refuses a changed one.
    func testVerifierAcceptsTheGoldenCommandProofs() throws {
        let file = try MockFixtures.json("command-proof-v1", folder: "PairingFixtures")
        guard case .string(let x)? = file["key"]?["x"], case .string(let y)? = file["key"]?["y"],
            case .string(let deviceId)? = file["deviceId"], case .string(let jkt)? = file["jkt"],
            case .array(let vectors)? = file["vectors"]
        else { return XCTFail("unexpected vector file") }
        let device = RegisteredDevice(
            id: deviceId, name: "vector", x: try XCTUnwrap(Base64URL.decode(x)),
            y: try XCTUnwrap(Base64URL.decode(y)))
        XCTAssertEqual(device.thumbprint, jkt)
        var verifier = ProofVerifier(device: device)
        verifier.maxSkew = nil  // the vectors carry a fixed `iat`

        XCTAssertFalse(vectors.isEmpty)
        for vector in vectors {
            guard case .string(let method)? = vector["method"],
                case .string(let compact)? = vector["compact"],
                let params = vector["params"]
            else { return XCTFail("unexpected vector") }
            XCTAssertNotNil(verifier.command(compact: compact, method: method, params: params))
            XCTAssertNil(verifier.command(compact: compact, method: "sessions.stop", params: params))
            var changed = params
            changed["text"] = .string("changed")
            XCTAssertNil(verifier.command(compact: compact, method: method, params: changed))
        }
    }

    /// The real `URLSessionTransport` reaches the mock over TLS with the pin from its link, and
    /// stops on a different pin.
    func testPinnedHelloReachesTheMockAndAWrongPinDoesNot() async throws {
        let mock = try MockDesktop()
        try mock.start()
        defer { mock.stop() }
        let link = try PairingLink(parsing: mock.pairingLink)
        let endpoint = Endpoint(host: link.host, port: link.port)

        let hello = try await URLSessionTransport(pin: link.pin).hello(endpoint: endpoint)
        XCTAssertEqual(hello.desktopId, link.desktopId)
        XCTAssertTrue(hello.pairingOpen)

        let other = try SPKIPin(bytes: Data(SHA256.hash(data: Data("another desktop".utf8))))
        do {
            _ = try await URLSessionTransport(pin: other).hello(endpoint: endpoint)
            XCTFail("a wrong pin must be refused")
        } catch {
            XCTAssertEqual(error as? PairingHTTPError, .pinMismatch)
        }
    }
}
