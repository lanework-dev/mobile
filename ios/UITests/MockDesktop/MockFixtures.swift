import Foundation
import LaneworkProtocol

/// The scenario the mock serves, built from the contracts' golden fixtures with the least
/// change that makes a coherent desktop: more capabilities, a second session, a third turn,
/// no permission card (the Approvals screen is not under test here).
enum MockFixtures {
    static let desktopId = "AAECAwQFBgcICQoLDA0ODw"
    static let epoch = "k3Jx9pQ2mVw"
    static let project = "lanework-public"
    /// The fixture session. It is `managed`, so the phone shows it read only.
    static let managedConversation = "c8f2a4d0-1b3e-4c5d-8e7f-0a1b2c3d4e5f"
    static let editableConversation = "0d9c7b6a-5e4f-4a3b-9c2d-1e0f9a8b7c6d"

    /// What this mock names in `hello`. It leaves out `permissions.answer`, `assistant` and
    /// `board.read`: those methods are not simulated. `sessions.send` is simulated only for held prompts
    /// (see ``MockDesktop/holdSends(_:)``).
    static let capabilities = [
        "core", "sessions.read", "sessions.send", "sessions.send_state", "sessions.stop", "needs",
        "device.revoke",
    ]

    /// The fixture folders in the test bundle (see `LaneworkUITests` in `ios/project.yml`).
    static func json(_ name: String, folder: String = "Fixtures") throws -> JSONValue {
        let bundle = Bundle(for: MockDesktop.self)
        guard let url = bundle.url(forResource: name, withExtension: "json", subdirectory: folder)
        else { throw MockError.fixture("\(folder)/\(name).json") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
    }

    static func publicHello(nonce: String, pairingOpen: Bool) throws -> JSONValue {
        var hello = try json("PublicHello")
        hello["nonce"] = .string(nonce)
        hello["pairingOpen"] = .bool(pairingOpen)
        return hello
    }

    /// The device id the fixture's `HelloResult` gives the phone.
    static func deviceId() throws -> String {
        guard case .string(let id)? = try json("HelloResult")["device"]?["id"] else {
            throw MockError.fixture("HelloResult.device.id")
        }
        return id
    }

    static func desktop() throws -> JSONValue {
        try json("HelloResult")["desktop"] ?? .null
    }

    static func device(_ device: RegisteredDevice) throws -> JSONValue {
        var view = try json("HelloResult")["device"] ?? .null
        view["id"] = .string(device.id)
        view["name"] = .string(device.name)
        return view
    }

    static func hello(for device: RegisteredDevice) throws -> JSONValue {
        var result = try json("HelloResult")
        result["capabilities"] = .array(capabilities.map(JSONValue.string))
        result["device"] = try Self.device(device)
        return result
    }

    static func projects() throws -> JSONValue {
        var result = try json("ProjectsListResult")
        if case .array(let rows)? = result["projects"] {
            result["projects"] = .array(
                rows.map { row in
                    var row = row
                    row["waitingCount"] = .int(0)
                    return row
                })
        }
        return result
    }

    static func sessions() throws -> JSONValue {
        var result = try json("SessionsListResult")
        guard case .array(let rows)? = result["items"], var second = rows.first else { return result }
        second["conversation"] = .string(editableConversation)
        second["title"] = .string("Review the pairing screen")
        second["managed"] = .bool(false)
        second["updatedAt"] = .string("2026-12-16T09:35:00.000Z")
        result["items"] = .array(rows + [second])
        return result
    }

    /// The `sessions.subscribe` answer: the fixture snapshot with one more assistant turn and
    /// no waiting card.
    static func subscribe(subscription: String) throws -> JSONValue {
        var result = try json("SessionsSubscribeResult.snapshot")
        result["subscription"] = .string(subscription)
        guard var snapshot = result["snapshot"], case .array(let turns)? = snapshot["turns"],
            var third = turns.last
        else { return result }
        third["id"] = .string("turn-43")
        third["text"] = .string("Both specs pass now.")
        third["tools"] = .array([])
        third["at"] = .string("2026-12-16T09:32:40.000Z")
        snapshot["turns"] = .array(turns + [third])
        snapshot["windowStart"] = .int(0)
        snapshot["earlier"] = .bool(false)
        snapshot["cards"] = .array([])
        result["snapshot"] = snapshot
        return result
    }
}
