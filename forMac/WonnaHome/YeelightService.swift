import Foundation
import Darwin

// Native socket implementation for the Yeelight LAN Control protocol.
// (LAN Control must be enabled on the bulb in the Yeelight/Mi Home app.)
// Uses raw POSIX sockets instead of shelling out to `nc`, which was too
// fragile for receiving multiple multicast replies and bounding TCP
// connect time reliably.
enum YeelightService {
    private static let multicastAddress = "239.255.255.250"
    private static let multicastPort: UInt16 = 1982
    private static let controlPort = 55443

    // MARK: - Discovery (SSDP multicast M-SEARCH)

    static func discover(timeout: TimeInterval = 3.0) -> [(ip: String, port: Int, isOn: Bool?)] {
        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { return [] }
        defer { close(sock) }

        var reuse: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var localAddr = sockaddr_in()
        localAddr.sin_family = sa_family_t(AF_INET)
        localAddr.sin_addr.s_addr = INADDR_ANY
        localAddr.sin_port = 0
        let bindResult = withUnsafePointer(to: &localAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else { return [] }

        // Short per-call receive timeout so we can poll against our own deadline
        // and still catch multiple replies arriving over the discovery window.
        var tv = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var destAddr = sockaddr_in()
        destAddr.sin_family = sa_family_t(AF_INET)
        destAddr.sin_port = multicastPort.bigEndian
        inet_pton(AF_INET, multicastAddress, &destAddr.sin_addr)

        let message = "M-SEARCH * HTTP/1.1\r\nHOST: \(multicastAddress):\(multicastPort)\r\nMAN: \"ssdp:discover\"\r\nST: wifi_bulb\r\n\r\n"
        let messageBytes = [UInt8](message.utf8)

        _ = withUnsafePointer(to: &destAddr) { destPtr in
            destPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                messageBytes.withUnsafeBufferPointer { bufPtr in
                    sendto(sock, bufPtr.baseAddress, bufPtr.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }

        var results: [(ip: String, port: Int, isOn: Bool?)] = []
        var buffer = [UInt8](repeating: 0, count: 2048)
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline {
            let n = recv(sock, &buffer, buffer.count, 0)
            guard n > 0 else { continue } // timeout on this call; keep polling until deadline

            let response = String(decoding: buffer[0..<n], as: UTF8.self)
            if let device = parseDevice(from: response), !results.contains(where: { $0.ip == device.ip }) {
                results.append(device)
            }
        }

        return results
    }

    // Each SSDP reply already includes the bulb's current power state in its
    // headers, so we can populate initial on/off state for free during discovery.
    private static func parseDevice(from response: String) -> (ip: String, port: Int, isOn: Bool?)? {
        var ip: String?
        var port: Int?
        var isOn: Bool?

        for rawLine in response.components(separatedBy: "\r\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.lowercased().hasPrefix("location:"), let range = line.range(of: "yeelight://") {
                let hostPort = line[range.upperBound...]
                let parts = hostPort.split(separator: ":")
                if parts.count == 2, let parsedPort = Int(parts[1]) {
                    ip = String(parts[0])
                    port = parsedPort
                }
            } else if line.lowercased().hasPrefix("power:") {
                let value = line.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                isOn = value.lowercased() == "on"
            }
        }

        guard let ip, let port else { return nil }
        return (ip, port, isOn)
    }

    // Live power query (used to correct state for cached/already-known bulbs,
    // since discovery isn't re-run on every launch). This bulb's embedded Wi-Fi
    // chip drops a meaningful fraction of fresh TCP connect attempts under quick
    // retry — empirically, spacing attempts ~0.6s apart is much more reliable
    // than firing them back-to-back.
    static func getPower(ip: String, retries: Int = 4) -> Bool? {
        for attempt in 0...retries {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.6) }
            let response = send(#"{"id":1,"method":"get_prop","params":["power"]}"#, to: ip, timeout: 2.0)
            guard let range = response.range(of: "\"result\":[") else { continue }
            let after = response[range.upperBound...]
            if after.hasPrefix("\"on\"") { return true }
            if after.hasPrefix("\"off\"") { return false }
        }
        return nil
    }

    // MARK: - Control (TCP JSON-RPC, one connection per command)

    @discardableResult
    private static func send(_ payload: String, to ip: String, port: Int = controlPort, timeout: TimeInterval = 1.5) -> String {
        let sock = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard sock >= 0 else { return "" }
        defer { close(sock) }

        // Non-blocking connect + select() bounds how long a connect attempt can take —
        // SO_SNDTIMEO/SO_RCVTIMEO don't reliably bound connect() itself on macOS.
        let flags = fcntl(sock, F_GETFL, 0)
        _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(port).bigEndian
        inet_pton(AF_INET, ip, &addr.sin_addr)

        let connectResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        if connectResult != 0 && errno != EINPROGRESS {
            return ""
        }

        // poll() for the socket becoming writable, which signals the non-blocking
        // connect() has completed (successfully or not) — this is what reliably
        // bounds connect() time, unlike SO_SNDTIMEO on macOS.
        var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
        let pollResult = poll(&pfd, 1, Int32(timeout * 1000))
        guard pollResult > 0, (Int32(pfd.revents) & POLLOUT) != 0 else { return "" }

        var socketError: Int32 = 0
        var errorLen = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(sock, SOL_SOCKET, SO_ERROR, &socketError, &errorLen)
        guard socketError == 0 else { return "" }

        // Back to blocking mode for the send/recv exchange.
        _ = fcntl(sock, F_SETFL, flags)
        var rtv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &rtv, socklen_t(MemoryLayout<timeval>.size))

        let message = payload + "\r\n"
        let messageBytes = [UInt8](message.utf8)
        _ = messageBytes.withUnsafeBufferPointer { Darwin.send(sock, $0.baseAddress, $0.count, 0) }

        var buffer = [UInt8](repeating: 0, count: 2048)
        let n = recv(sock, &buffer, buffer.count, 0)
        guard n > 0 else { return "" }
        return String(decoding: buffer[0..<n], as: UTF8.self)
    }

    static func powerOn(ip: String) {
        send(#"{"id":1,"method":"set_power","params":["on","smooth",500]}"#, to: ip)
    }

    static func powerOff(ip: String) {
        send(#"{"id":1,"method":"set_power","params":["off","smooth",500]}"#, to: ip)
    }

    static func setRGB(ip: String, red: Int, green: Int, blue: Int) {
        let value = (red << 16) | (green << 8) | blue
        send(#"{"id":1,"method":"set_rgb","params":[\#(value),"smooth",500]}"#, to: ip)
    }

    static func setBrightness(ip: String, percent: Int) {
        send(#"{"id":1,"method":"set_bright","params":[\#(percent),"smooth",500]}"#, to: ip)
    }
}
