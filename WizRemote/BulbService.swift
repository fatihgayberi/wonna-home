import Foundation
import SwiftUI

struct Bulb: Identifiable, Equatable {
    var id: String { ip }
    let ip: String
    var isOn: Bool = false
    var color: Color = .white
    var name: String = ""
    var brightness: Int = 100
}

struct BulbSetting: Codable, Equatable {
    var ip: String
    var turnsOn: Bool
    var red: Int
    var green: Int
    var blue: Int
}

struct QuickAction: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var settings: [BulbSetting]
}

class BulbService: ObservableObject {
    @Published var bulbs: [Bulb] = []
    @Published var statusMessage: String = ""
    @Published var isScanning: Bool = false
    @Published var quickActions: [QuickAction] = []

    private let defaults = UserDefaults.standard
    private let quickActionsKey = "quickActions"
    private let knownBulbsKey = "knownBulbs"
    // Serializes outgoing bulb commands so rapid updates (e.g. dragging the brightness slider)
    // reach the bulb in the order they were issued, instead of racing on the concurrent queue.
    private let commandQueue = DispatchQueue(label: "com.wizremote.commandQueue")
    private func nameKey(for ip: String) -> String { "bulbName_\(ip)" }
    private func colorKey(for ip: String) -> String { "bulbColor_\(ip)" }
    private func brightnessKey(for ip: String) -> String { "bulbBrightness_\(ip)" }

    init() {
        if let data = defaults.data(forKey: quickActionsKey),
           let decoded = try? JSONDecoder().decode([QuickAction].self, from: data) {
            quickActions = decoded
        }
    }

    func addQuickAction(_ action: QuickAction) {
        quickActions.append(action)
        saveQuickActions()
    }

    func deleteQuickAction(id: UUID) {
        quickActions.removeAll { $0.id == id }
        saveQuickActions()
    }

    func updateQuickAction(_ action: QuickAction) {
        if let index = quickActions.firstIndex(where: { $0.id == action.id }) {
            quickActions[index] = action
        } else {
            quickActions.append(action)
        }
        saveQuickActions()
    }

    private func saveQuickActions() {
        guard let data = try? JSONEncoder().encode(quickActions) else { return }
        defaults.set(data, forKey: quickActionsKey)
    }

    // Run a saved quick action, applying each bulb's own on/off + color setting
    func runQuickAction(_ action: QuickAction) {
        for setting in action.settings {
            if setting.turnsOn {
                setColor(ip: setting.ip, red: setting.red, green: setting.green, blue: setting.blue)
            } else {
                lightOff(ip: setting.ip)
            }
        }
    }

    func savedName(for ip: String) -> String {
        defaults.string(forKey: nameKey(for: ip)) ?? ip
    }

    func renameBulb(ip: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? ip : trimmed
        defaults.set(finalName, forKey: nameKey(for: ip))
        DispatchQueue.main.async {
            if let index = self.bulbs.firstIndex(where: { $0.ip == ip }) {
                self.bulbs[index].name = finalName
            }
        }
    }

    private func savedColorComponents(for ip: String) -> (red: Int, green: Int, blue: Int)? {
        guard let stored = defaults.string(forKey: colorKey(for: ip)) else { return nil }
        let parts = stored.split(separator: ",").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return (parts[0], parts[1], parts[2])
    }

    private func saveColorComponents(red: Int, green: Int, blue: Int, for ip: String) {
        defaults.set("\(red),\(green),\(blue)", forKey: colorKey(for: ip))
    }

    func savedColor(for ip: String) -> Color {
        guard let c = savedColorComponents(for: ip) else { return .white }
        return Color(red: Double(c.red) / 255, green: Double(c.green) / 255, blue: Double(c.blue) / 255)
    }

    func savedBrightness(for ip: String) -> Int {
        let stored = defaults.integer(forKey: brightnessKey(for: ip))
        return stored == 0 ? 100 : stored
    }

    private func saveBrightness(_ percent: Int, for ip: String) {
        defaults.set(percent, forKey: brightnessKey(for: ip))
    }

    // Set Brightness
    func setBrightness(ip: String, percent: Int) {
        let clamped = max(1, min(100, percent))
        commandQueue.async {
            let command = #"""
            echo -n "{\"id\":1,\"method\":\"setPilot\",\"params\":{\"dimming\":\#(clamped)}}" | nc -u -w 1 \#(ip) 38899
            """#
            let output = self.runShellCommand(command)
            print("Command output: \(output)")
            self.saveBrightness(clamped, for: ip)
            self.setBulbState(ip: ip, brightness: clamped)
            DispatchQueue.main.async {
                self.statusMessage = "Brightness set to \(clamped)% 🔆"
            }
        }
    }

    // Light On
    func lightOn(ip: String) {
        commandQueue.async {
            let brightness = self.savedBrightness(for: ip)
            let command: String
            if let c = self.savedColorComponents(for: ip) {
                command = #"""
                echo -n "{\"id\":1,\"method\":\"setPilot\",\"params\":{\"r\":\#(c.red),\"g\":\#(c.green),\"b\":\#(c.blue),\"dimming\":\#(brightness)}}" | nc -u -w 1 \#(ip) 38899
                """#
            } else {
                command = #"""
                echo -n "{\"id\":1,\"method\":\"setPilot\",\"params\":{\"sceneId\":11,\"dimming\":\#(brightness)}}" | nc -u -w 1 \#(ip) 38899
                """#
            }

            let output = self.runShellCommand(command)
            print("Command output: \(output)")
            self.setBulbState(ip: ip, isOn: true)
            DispatchQueue.main.async {
                self.statusMessage = "Light turned ON 💡"
            }
        }
    }

    // Light Off
    func lightOff(ip: String) {
        commandQueue.async {
            let command = #"""
            echo -n "{\"id\":1,\"method\":\"setState\",\"params\":{\"state\":false}}" | nc -u -w 1 \#(ip) 38899
            """#
            let output = self.runShellCommand(command)
            print("Command output: \(output)")
            self.setBulbState(ip: ip, isOn: false)
            DispatchQueue.main.async {
                self.statusMessage = "Light turned OFF 🌑"
            }
        }
    }

    // Set Color
    func setColor(ip: String, red: Int, green: Int, blue: Int) {
        commandQueue.async {
            let brightness = self.savedBrightness(for: ip)
            let command = #"""
            echo -n "{\"id\":1,\"method\":\"setPilot\",\"params\":{\"r\":\#(red),\"g\":\#(green),\"b\":\#(blue),\"dimming\":\#(brightness)}}" | nc -u -w 1 \#(ip) 38899
            """#
            let output = self.runShellCommand(command)
            print("Command output: \(output)")
            self.saveColorComponents(red: red, green: green, blue: blue, for: ip)
            self.setBulbState(ip: ip, isOn: true, color: Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255))
            DispatchQueue.main.async {
                self.statusMessage = "Color updated 🎨"
            }
        }
    }

    private func setBulbState(ip: String, isOn: Bool? = nil, color: Color? = nil, brightness: Int? = nil) {
        DispatchQueue.main.async {
            if let index = self.bulbs.firstIndex(where: { $0.ip == ip }) {
                if let isOn {
                    self.bulbs[index].isOn = isOn
                }
                if let color {
                    self.bulbs[index].color = color
                }
                if let brightness {
                    self.bulbs[index].brightness = brightness
                }
            }
        }
    }

    // Load previously found bulbs instantly, skipping the subnet scan entirely.
    // Falls back to a full scan only if we've never found anything before.
    func loadSavedBulbsOrScan() {
        if !loadKnownBulbs() {
            connectBulb()
        }
    }

    private func loadKnownBulbs() -> Bool {
        guard let ips = defaults.stringArray(forKey: knownBulbsKey), !ips.isEmpty else {
            return false
        }
        bulbs = ips.map { ip in
            Bulb(ip: ip, color: savedColor(for: ip), name: savedName(for: ip), brightness: savedBrightness(for: ip))
        }
        bulbs.sort { $0.ip < $1.ip }
        statusMessage = "\(bulbs.count) bulb(s) loaded 💾"
        return true
    }

    private func saveKnownBulbs() {
        let ips = bulbs.map { $0.ip }
        defaults.set(ips, forKey: knownBulbsKey)
    }

    // Connect to all bulbs by scanning the local subnet
    func connectBulb() {
        statusMessage = "Scanning for bulbs on Wi-Fi... 🔍"
        isScanning = true
        bulbs = []

        let base = "192.168.1"
        let range = 2..<255
        let group = DispatchGroup()
        let lock = NSLock()
        var foundCount = 0

        // OperationQueue bounds how many probes run at once without blocking raw GCD
        // worker threads (unlike a semaphore inside .async blocks, which can starve
        // some tasks entirely under a concurrent queue).
        let scanQueue = OperationQueue()
        scanQueue.maxConcurrentOperationCount = 32

        for i in range {
            let ip = "\(base).\(i)"
            group.enter()

            scanQueue.addOperation {
                let testCommand = #"""
                echo -n "{\"id\":1,\"method\":\"getProp\",\"params\":[\"power\"]}" | nc -u -w 1 \#(ip) 38899
                """#
                let response = self.runShellCommand(testCommand)

                if response.contains("method") {
                    lock.lock()
                    foundCount += 1
                    lock.unlock()

                    DispatchQueue.main.async {
                        print("Found bulb at IP: \(ip)")
                        self.bulbs.append(Bulb(ip: ip, color: self.savedColor(for: ip), name: self.savedName(for: ip), brightness: self.savedBrightness(for: ip)))
                        self.bulbs.sort { $0.ip < $1.ip }
                    }
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            self.isScanning = false
            self.saveKnownBulbs()
            if foundCount > 0 {
                self.statusMessage = "\(foundCount) bulb(s) found ✅"
            } else {
                self.statusMessage = "No bulbs found on network ❌"
            }
        }
    }

    // Shell command runner
    func runShellCommand(_ command: String) -> String {
        let process = Process()
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.arguments = ["-c", command]
        process.launchPath = "/bin/zsh"

        do {
            try process.run()
        } catch {
            print("Failed to run shell command: \(error)")
            return ""
        }

        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self)
    }
}
