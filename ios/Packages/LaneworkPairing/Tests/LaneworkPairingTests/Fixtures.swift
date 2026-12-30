import Foundation

@testable import LaneworkPairing

/// Fake values only: nothing here is a real code, pin or key.
enum Fixtures {
    static let code = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    static let pinBytes = Data(repeating: 0x07, count: 32)
    static var pin: String { Base64URL.encode(pinBytes) }
    static let desktopId = "AAECAwQFBgcICQoLDA0ODw"
    static let codeId = "ZGVmZ2hpamtsbW5vcHFycw"

    static func link(
        query: String = "v=1&id=\(codeId)&h=mac.example.ts.net&p=38842&n=Test%20Mac",
        fragment: String? = nil
    ) -> String {
        let frag = fragment ?? "c=\(code)&k=\(pin)&d=\(desktopId)"
        return "lanework://pair?\(query)#\(frag)"
    }
}
