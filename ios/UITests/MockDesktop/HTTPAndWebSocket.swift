import CryptoKit
import Foundation

/// A parsed HTTP/1.1 request. Header names are lower case.
struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    /// Parses one request from the front of `buffer`. Nil while it is incomplete.
    static func parse(_ buffer: Data) -> (request: HTTPRequest, consumed: Int)? {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(bytes: buffer[buffer.startIndex..<end.lowerBound], encoding: .utf8) ?? ""
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ").map(String.init)
        guard requestLine.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = end.upperBound
        guard buffer.endIndex - bodyStart >= length else { return nil }
        let path = String(requestLine[1].split(separator: "?").first ?? "")
        return (
            HTTPRequest(
                method: requestLine[0], path: path, headers: headers,
                body: Data(buffer[bodyStart..<(bodyStart + length)])),
            bodyStart + length - buffer.startIndex
        )
    }
}

enum HTTPResponse {
    static func make(status: Int, json: Data? = nil, extraHeaders: [(String, String)] = []) -> Data {
        let reasons = [
            101: "Switching Protocols", 200: "OK", 401: "Unauthorized", 403: "Forbidden",
            404: "Not Found", 408: "Request Timeout",
        ]
        let body = json ?? Data()
        var head = "HTTP/1.1 \(status) \(reasons[status] ?? "Status")\r\n"
        if status != 101 {
            head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        }
        for (name, value) in extraHeaders { head += "\(name): \(value)\r\n" }
        return Data((head + "\r\n").utf8) + body
    }
}

/// The few RFC 6455 pieces the mock needs. The phone's frames are masked, the mock's are not.
enum WebSocketFrame {
    static func acceptValue(forKey key: String) -> String {
        let guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        return Data(Insecure.SHA1.hash(data: Data((key + guid).utf8))).base64EncodedString()
    }

    static func text(_ text: String) -> Data { frame(opcode: 0x1, payload: Data(text.utf8)) }
    static func pong(_ payload: Data) -> Data { frame(opcode: 0xA, payload: payload) }

    /// A close frame. Any code works, including the 4xxx ones the desktop uses.
    static func close(code: Int) -> Data {
        frame(opcode: 0x8, payload: Data([UInt8(code >> 8), UInt8(code & 0xFF)]))
    }

    private static func frame(opcode: UInt8, payload: Data) -> Data {
        var out = Data([0x80 | opcode])
        switch payload.count {
        case ..<126: out.append(UInt8(payload.count))
        case ..<65536: out += [126, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)]
        default:
            out.append(127)
            out += (0..<8).reversed().map { UInt8((payload.count >> ($0 * 8)) & 0xFF) }
        }
        return out + payload
    }

    struct Incoming {
        let opcode: UInt8
        let payload: Data
    }

    /// Removes one complete frame from the front of `buffer`. Nil while it is incomplete.
    static func parse(_ buffer: inout Data) -> Incoming? {
        let bytes = [UInt8](buffer)
        guard bytes.count >= 2 else { return nil }
        let opcode = bytes[0] & 0x0F
        let masked = bytes[1] & 0x80 != 0
        var length = Int(bytes[1] & 0x7F)
        var offset = 2
        if length == 126 {
            guard bytes.count >= 4 else { return nil }
            length = Int(bytes[2]) << 8 | Int(bytes[3])
            offset = 4
        } else if length == 127 {
            guard bytes.count >= 10 else { return nil }
            length = bytes[2..<10].reduce(0) { $0 << 8 | Int($1) }
            offset = 10
        }
        let maskLength = masked ? 4 : 0
        guard bytes.count >= offset + maskLength + length else { return nil }
        var payload = Array(bytes[(offset + maskLength)..<(offset + maskLength + length)])
        if masked {
            let mask = bytes[offset..<(offset + 4)]
            for index in payload.indices { payload[index] ^= mask[mask.startIndex + index % 4] }
        }
        buffer.removeFirst(offset + maskLength + length)
        return Incoming(opcode: opcode, payload: Data(payload))
    }
}
