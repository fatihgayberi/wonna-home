import Foundation
import Darwin

// Native socket implementation of the Wiz LAN protocol (UDP 38899, single-packet
// JSON-RPC-ish requests — see README for the full command reference).
//
// The Mac build talks to Wiz bulbs by shelling out to `nc -u` via Process. That's
// not an option on iOS (Process/NSTask doesn't exist there), so this reimplements
// the same requests as raw UDP sendto/recv, the same way YeelightService/MiioService
// already do for their protocols.
enum WizService {
    private static let port: UInt16 = 38899

    @discardableResult
    private static func send(_ payload: String, to ip: String, timeout: TimeInterval = 1.0) -> String {
        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { return "" }
        defer { close(sock) }

        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        inet_pton(AF_INET, ip, &addr.sin_addr)

        let bytes = [UInt8](payload.utf8)
        let sent = withUnsafePointer(to: &addr) { addrPtr in
            addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bytes.withUnsafeBufferPointer { bufPtr in
                    sendto(sock, bufPtr.baseAddress, bufPtr.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent > 0 else { return "" }

        var buffer = [UInt8](repeating: 0, count: 2048)
        let n = recv(sock, &buffer, buffer.count, 0)
        guard n > 0 else { return "" }
        return String(decoding: buffer[0..<n], as: UTF8.self)
    }

    // Used both for the subnet scan probe and the periodic per-IP state refresh —
    // callers string-match "\"result\"" / "\"state\":true" on the raw response,
    // same as the Mac build's `nc` output parsing.
    static func getPilot(ip: String, timeout: TimeInterval = 1.0) -> String {
        send(#"{"id":1,"method":"getPilot","params":{}}"#, to: ip, timeout: timeout)
    }

    static func setPower(ip: String, on: Bool) {
        send(#"{"id":1,"method":"setState","params":{"state":\#(on)}}"#, to: ip)
    }

    static func setDimming(ip: String, percent: Int) {
        send(#"{"id":1,"method":"setPilot","params":{"dimming":\#(percent)}}"#, to: ip)
    }

    // Wiz bulbs mix full R+G+B LEDs to fake "white", which comes out visibly tinted
    // (usually bluish/purplish) compared to the bulb's dedicated cold/warm white LEDs —
    // so near-white picks are routed through c/w instead of pure RGB. Saturated colors
    // still go through r/g/b with c/w zeroed (otherwise leftover white-channel level
    // from a previous command washes them out).
    static func setColor(ip: String, red: Int, green: Int, blue: Int, dimming: Int) {
        let isNearWhite = max(red, green, blue) - min(red, green, blue) <= 20 && max(red, green, blue) >= 200
        let ch: (r: Int, g: Int, b: Int, c: Int, w: Int) = isNearWhite ? (0, 0, 0, 255, 255) : (red, green, blue, 0, 0)
        send(#"{"id":1,"method":"setPilot","params":{"r":\#(ch.r),"g":\#(ch.g),"b":\#(ch.b),"c":\#(ch.c),"w":\#(ch.w),"dimming":\#(dimming)}}"#, to: ip)
    }

    // Warm-white default scene, used when turning a bulb on with no saved color yet.
    static func setWarmScene(ip: String, dimming: Int) {
        send(#"{"id":1,"method":"setPilot","params":{"sceneId":11,"dimming":\#(dimming)}}"#, to: ip)
    }

    // MARK: - Local subnet detection
    //
    // The Mac build hardcodes the scan base to "192.168.1" (see README's noted
    // limitation). A phone changes Wi-Fi networks far more often than a stationary
    // Mac, so hardcoding here would make the scan useless off the original network.
    // Instead, read the device's own Wi-Fi IPv4 address (en0) and derive the /24
    // base from it.
    static func localSubnetBase() -> String? {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else { return nil }
        defer { freeifaddrs(ifaddrPtr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let interface = current.pointee
            guard interface.ifa_addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            guard String(cString: interface.ifa_name) == "en0" else { continue } // en0 = Wi-Fi on iOS

            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
            guard result == 0 else { continue }

            let ip = String(cString: hostname)
            let parts = ip.split(separator: ".")
            guard parts.count == 4 else { continue }
            return parts[0...2].joined(separator: ".")
        }
        return nil
    }
}
