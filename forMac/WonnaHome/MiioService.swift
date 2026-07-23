import Foundation
import CommonCrypto
import Darwin

// Native implementation of Xiaomi's miIO LAN protocol (used by Mijia/Roborock
// vacuums and many other Xiaomi ecosystem devices). Unlike Wiz/Yeelight, every
// packet is AES-128-CBC encrypted using a per-device token that Xiaomi only
// exposes via its cloud account (not in the Mi Home app UI) — see README.
enum MiioService {
    private static let port: UInt16 = 54321

    // MARK: - Crypto helpers (CommonCrypto; CryptoKit doesn't expose plain AES-CBC)

    private static func md5(_ data: Data) -> Data {
        var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        data.withUnsafeBytes { buffer in
            _ = CC_MD5(buffer.baseAddress, CC_LONG(data.count), &digest)
        }
        return Data(digest)
    }

    private static func aesCrypt(_ data: Data, key: Data, iv: Data, encrypt: Bool) -> Data? {
        let bufferSize = data.count + kCCBlockSizeAES128
        var buffer = Data(count: bufferSize)
        var numBytesProcessed = 0

        let status = buffer.withUnsafeMutableBytes { bufferPtr -> CCCryptorStatus in
            data.withUnsafeBytes { dataPtr in
                key.withUnsafeBytes { keyPtr in
                    iv.withUnsafeBytes { ivPtr in
                        CCCrypt(
                            CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyPtr.baseAddress, key.count,
                            ivPtr.baseAddress,
                            dataPtr.baseAddress, data.count,
                            bufferPtr.baseAddress, bufferSize,
                            &numBytesProcessed
                        )
                    }
                }
            }
        }

        guard status == kCCSuccess else { return nil }
        return buffer.prefix(numBytesProcessed)
    }

    // MARK: - Handshake (discovers the device's ID + current stamp counter)

    private static func handshake(ip: String, timeout: TimeInterval) -> (unknown: Data, deviceId: Data, stamp: UInt32)? {
        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { return nil }
        defer { close(sock) }

        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        inet_pton(AF_INET, ip, &addr.sin_addr)

        // 32-byte "hello": magic 0x2131, length 0x0020, rest all 0xFF.
        let hello: [UInt8] = [0x21, 0x31, 0x00, 0x20] + [UInt8](repeating: 0xFF, count: 28)

        let sent = withUnsafePointer(to: &addr) { addrPtr in
            addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                hello.withUnsafeBufferPointer { bufPtr in
                    sendto(sock, bufPtr.baseAddress, bufPtr.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: 64)
        let n = recv(sock, &buffer, buffer.count, 0)
        guard n >= 32 else { return nil }

        let unknown = Data(buffer[4..<8])
        let deviceId = Data(buffer[8..<12])
        let stamp = (UInt32(buffer[12]) << 24) | (UInt32(buffer[13]) << 16) | (UInt32(buffer[14]) << 8) | UInt32(buffer[15])
        return (unknown, deviceId, stamp)
    }

    // MARK: - Command sending

    @discardableResult
    static func send(ip: String, token: String, method: String, params: Any = [], timeout: TimeInterval = 2.0) -> [String: Any]? {
        guard let tokenData = Data(hexString: token), tokenData.count == 16 else { return nil }
        guard let hs = handshake(ip: ip, timeout: timeout) else { return nil }

        let key = md5(tokenData)
        let iv = md5(key + tokenData)

        let requestDict: [String: Any] = ["id": Int.random(in: 1...100_000), "method": method, "params": params]
        guard let payloadData = try? JSONSerialization.data(withJSONObject: requestDict),
              let encrypted = aesCrypt(payloadData, key: key, iv: iv, encrypt: true) else { return nil }

        var header = [UInt8]()
        let totalLength = UInt16(32 + encrypted.count)
        header.append(0x21)
        header.append(0x31)
        header.append(UInt8(totalLength >> 8))
        header.append(UInt8(totalLength & 0xFF))
        header.append(contentsOf: hs.unknown)
        header.append(contentsOf: hs.deviceId)
        let stamp = hs.stamp &+ 1
        header.append(UInt8((stamp >> 24) & 0xFF))
        header.append(UInt8((stamp >> 16) & 0xFF))
        header.append(UInt8((stamp >> 8) & 0xFF))
        header.append(UInt8(stamp & 0xFF))

        var checksumInput = Data(header)
        checksumInput.append(tokenData)
        checksumInput.append(encrypted)
        let checksum = md5(checksumInput)

        var packet = Data(header)
        packet.append(checksum)
        packet.append(encrypted)

        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { return nil }
        defer { close(sock) }

        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        inet_pton(AF_INET, ip, &addr.sin_addr)

        let sent = withUnsafePointer(to: &addr) { addrPtr in
            addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                packet.withUnsafeBytes { bufPtr in
                    sendto(sock, bufPtr.baseAddress, bufPtr.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent > 0 else { return nil }

        var responseBuffer = [UInt8](repeating: 0, count: 4096)
        let n = recv(sock, &responseBuffer, responseBuffer.count, 0)
        guard n > 32 else { return nil }

        let responseEncrypted = Data(responseBuffer[32..<n])
        guard let decrypted = aesCrypt(responseEncrypted, key: key, iv: iv, encrypt: false),
              let json = try? JSONSerialization.jsonObject(with: decrypted) as? [String: Any] else { return nil }
        return json
    }

    // Supported by virtually every miIO device regardless of model — good
    // baseline "can I talk to this thing" probe (model, firmware, mac, etc).
    static func getInfo(ip: String, token: String) -> [String: Any]? {
        send(ip: ip, token: token, method: "miIO.info")
    }

    // MARK: - MIoT-spec (used by newer devices, e.g. mijia.vacuum.v2):
    // actions/properties are addressed by service-id (siid) + action/property-id (aiid/piid),
    // not named methods like the legacy miIO vacuum protocol.

    @discardableResult
    static func callAction(ip: String, token: String, siid: Int, aiid: Int, params: [Any] = []) -> Bool {
        let payload: [String: Any] = ["did": "call-\(siid)-\(aiid)", "siid": siid, "aiid": aiid, "in": params]
        guard let response = send(ip: ip, token: token, method: "action", params: payload) else { return false }
        if let result = response["result"] as? [String: Any], let code = result["code"] as? Int {
            return code == 0
        }
        return response["result"] != nil
    }

    static func getProperties(ip: String, token: String, items: [(siid: Int, piid: Int)]) -> [[String: Any]]? {
        let paramsArray: [[String: Any]] = items.map { ["did": "\($0.siid)-\($0.piid)", "siid": $0.siid, "piid": $0.piid] }
        guard let response = send(ip: ip, token: token, method: "get_properties", params: paramsArray) else { return nil }
        return response["result"] as? [[String: Any]]
    }

    @discardableResult
    static func setProperty(ip: String, token: String, siid: Int, piid: Int, value: Any) -> Bool {
        let payload: [[String: Any]] = [["did": "\(siid)-\(piid)", "siid": siid, "piid": piid, "value": value]]
        guard let response = send(ip: ip, token: token, method: "set_properties", params: payload) else { return false }
        guard let results = response["result"] as? [[String: Any]], let code = results.first?["code"] as? Int else { return false }
        return code == 0
    }
}

private extension Data {
    init?(hexString: String) {
        let trimmed = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count % 2 == 0, !trimmed.isEmpty else { return nil }
        var data = Data(capacity: trimmed.count / 2)
        var index = trimmed.startIndex
        while index < trimmed.endIndex {
            let nextIndex = trimmed.index(index, offsetBy: 2)
            guard let byte = UInt8(trimmed[index..<nextIndex], radix: 16) else { return nil }
            data.append(byte)
            index = nextIndex
        }
        self = data
    }
}
