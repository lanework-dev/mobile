import Foundation

/// The few DER encodings the mock needs.
enum DER {
    static func tlv(_ tag: UInt8, _ content: Data) -> Data {
        Data([tag]) + length(content.count) + content
    }

    static func sequence(_ parts: Data...) -> Data { tlv(0x30, parts.reduce(Data(), +)) }
    static func set(_ parts: Data...) -> Data { tlv(0x31, parts.reduce(Data(), +)) }
    static func object(_ identifier: Data) -> Data { tlv(0x06, identifier) }

    static func utcTime(_ date: Date) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyMMddHHmmss'Z'"
        return tlv(0x17, Data(formatter.string(from: date).utf8))
    }

    static func octetString(_ content: Data) -> Data { tlv(0x04, content) }
    static func integer(_ value: Int) -> Data { tlv(0x02, Data([UInt8(value)])) }
    /// `[0] EXPLICIT`.
    static func explicit(_ content: Data) -> Data { tlv(0xA0, content) }

    private static func length(_ count: Int) -> Data {
        if count < 0x80 { return Data([UInt8(count)]) }
        if count < 0x100 { return Data([0x81, UInt8(count)]) }
        return Data([0x82, UInt8(count >> 8), UInt8(count & 0xFF)])
    }
}
