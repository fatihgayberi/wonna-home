import Foundation
import SwiftUI

enum BulbKind: String, Codable, Equatable {
    case wiz
    case yeelight

    var displayName: String {
        switch self {
        case .wiz: return "Wiz"
        case .yeelight: return "Yeelight"
        }
    }
}

struct Bulb: Identifiable, Equatable {
    var id: String { ip }
    let ip: String
    var isOn: Bool = false
    var color: Color = .white
    var name: String = ""
    var brightness: Int = 100
    var kind: BulbKind = .wiz
    // Whether the last state check (initial scan, periodic refresh, or manual
    // reconnect) actually got a response from this bulb — drives the red/green
    // status dot in the UI. Defaults false: a bulb loaded from the saved list
    // hasn't been re-verified yet until refreshBulbStates() runs.
    var isReachable: Bool = false
}

struct BulbSetting: Codable, Equatable {
    var ip: String
    var kind: BulbKind = .wiz
    var turnsOn: Bool
    var red: Int
    var green: Int
    var blue: Int
    var brightness: Int = 100

    init(ip: String, kind: BulbKind = .wiz, turnsOn: Bool, red: Int, green: Int, blue: Int, brightness: Int = 100) {
        self.ip = ip
        self.kind = kind
        self.turnsOn = turnsOn
        self.red = red
        self.green = green
        self.blue = blue
        self.brightness = brightness
    }

    // Custom decode so QuickActions saved before brightness support (no "brightness"
    // key in the persisted JSON) still load instead of failing to decode.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ip = try container.decode(String.self, forKey: .ip)
        kind = try container.decodeIfPresent(BulbKind.self, forKey: .kind) ?? .wiz
        turnsOn = try container.decode(Bool.self, forKey: .turnsOn)
        red = try container.decode(Int.self, forKey: .red)
        green = try container.decode(Int.self, forKey: .green)
        blue = try container.decode(Int.self, forKey: .blue)
        brightness = try container.decodeIfPresent(Int.self, forKey: .brightness) ?? 100
    }
}

struct QuickAction: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var settings: [BulbSetting]
}

private struct KnownBulb: Codable {
    var ip: String
    var kind: BulbKind
}

class BulbService: ObservableObject {
    @Published var bulbs: [Bulb] = []
    @Published var statusMessage: String = ""
    @Published var isScanning: Bool = false
    @Published var isAddingManualBulb: Bool = false
    @Published var quickActions: [QuickAction] = []

    private let defaults = UserDefaults.standard
    private let quickActionsKey = "quickActions"
    private let knownBulbsKey = "knownBulbs"
    // Serializes outgoing bulb commands so rapid updates (e.g. dragging the brightness slider)
    // reach the bulb in the order they were issued, instead of racing on the concurrent queue.
    private let commandQueue = DispatchQueue(label: "com.wonnahome.commandQueue")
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
                setColor(ip: setting.ip, kind: setting.kind, red: setting.red, green: setting.green, blue: setting.blue, brightness: setting.brightness)
            } else {
                lightOff(ip: setting.ip, kind: setting.kind)
            }
        }
    }

    // MARK: - Cross-device sync (Google Drive) — see DriveSyncService.swift

    func buildSyncSection() -> BulbSyncSection {
        let known = bulbs.map { SyncKnownBulb(ip: $0.ip, kind: $0.kind) }
        var names: [String: String] = [:]
        var colors: [String: String] = [:]
        var brightness: [String: Int] = [:]
        for bulb in bulbs {
            names[bulb.ip] = savedName(for: bulb.ip)
            if let c = savedColorComponents(for: bulb.ip) {
                colors[bulb.ip] = "\(c.red),\(c.green),\(c.blue)"
            }
            brightness[bulb.ip] = savedBrightness(for: bulb.ip)
        }
        return BulbSyncSection(knownBulbs: known, names: names, colors: colors, brightness: brightness, quickActions: quickActions)
    }

    // Replaces local bulb settings (names/colors/brightness/known-bulb list/Quick Actions)
    // with what's in the synced section — a full "equalize", not a merge (unlike
    // VacuumService.applySync, which only adds — bulbs are cheap to rediscover if a sync
    // goes wrong, a vacuum's token is not, see VacuumService.swift).
    func applySync(_ section: BulbSyncSection) {
        for known in section.knownBulbs {
            if let name = section.names[known.ip] {
                defaults.set(name, forKey: nameKey(for: known.ip))
            }
            if let color = section.colors[known.ip] {
                defaults.set(color, forKey: colorKey(for: known.ip))
            }
            if let percent = section.brightness[known.ip] {
                defaults.set(percent, forKey: brightnessKey(for: known.ip))
            }
        }
        let known = section.knownBulbs.map { KnownBulb(ip: $0.ip, kind: $0.kind) }
        if let data = try? JSONEncoder().encode(known) {
            defaults.set(data, forKey: knownBulbsKey)
        }

        DispatchQueue.main.async {
            self.quickActions = section.quickActions
            self.saveQuickActions()
            _ = self.loadKnownBulbs()
            self.refreshBulbStates()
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
    func setBrightness(ip: String, kind: BulbKind, percent: Int) {
        let clamped = max(1, min(100, percent))
        commandQueue.async {
            switch kind {
            case .wiz:
                WizService.setDimming(ip: ip, percent: clamped)
            case .yeelight:
                YeelightService.setBrightness(ip: ip, percent: clamped)
            }
            self.saveBrightness(clamped, for: ip)
            self.setBulbState(ip: ip, brightness: clamped)
            DispatchQueue.main.async {
                self.statusMessage = "Brightness set to \(clamped)% 🔆"
            }
        }
    }

    // Light On
    func lightOn(ip: String, kind: BulbKind) {
        commandQueue.async {
            let brightness = self.savedBrightness(for: ip)
            switch kind {
            case .wiz:
                if let c = self.savedColorComponents(for: ip) {
                    WizService.setColor(ip: ip, red: c.red, green: c.green, blue: c.blue, dimming: brightness)
                } else {
                    WizService.setWarmScene(ip: ip, dimming: brightness)
                }
            case .yeelight:
                YeelightService.powerOn(ip: ip)
                if let c = self.savedColorComponents(for: ip) {
                    YeelightService.setRGB(ip: ip, red: c.red, green: c.green, blue: c.blue)
                }
                YeelightService.setBrightness(ip: ip, percent: brightness)
            }
            self.setBulbState(ip: ip, isOn: true)
            DispatchQueue.main.async {
                self.statusMessage = "Light turned ON 💡"
            }
        }
    }

    // Light Off
    func lightOff(ip: String, kind: BulbKind) {
        commandQueue.async {
            switch kind {
            case .wiz:
                WizService.setPower(ip: ip, on: false)
            case .yeelight:
                YeelightService.powerOff(ip: ip)
            }
            self.setBulbState(ip: ip, isOn: false)
            DispatchQueue.main.async {
                self.statusMessage = "Light turned OFF 🌑"
            }
        }
    }

    // Set Color. Pass `brightness` to also apply a specific dimming level (e.g. from a
    // Quick Action) instead of falling back to the bulb's own last-saved brightness.
    func setColor(ip: String, kind: BulbKind, red: Int, green: Int, blue: Int, brightness: Int? = nil) {
        commandQueue.async {
            let dimming = brightness ?? self.savedBrightness(for: ip)
            switch kind {
            case .wiz:
                WizService.setColor(ip: ip, red: red, green: green, blue: blue, dimming: dimming)
            case .yeelight:
                YeelightService.powerOn(ip: ip)
                YeelightService.setRGB(ip: ip, red: red, green: green, blue: blue)
                YeelightService.setBrightness(ip: ip, percent: dimming)
            }
            self.saveColorComponents(red: red, green: green, blue: blue, for: ip)
            if brightness != nil {
                self.saveBrightness(dimming, for: ip)
            }
            self.setBulbState(ip: ip, isOn: true, color: Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255), brightness: brightness != nil ? dimming : nil)
            DispatchQueue.main.async {
                self.statusMessage = "Color updated 🎨"
            }
        }
    }

    private func setBulbState(ip: String, isOn: Bool? = nil, color: Color? = nil, brightness: Int? = nil, isReachable: Bool? = nil) {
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
                if let isReachable {
                    self.bulbs[index].isReachable = isReachable
                }
            }
        }
    }

    // Manual per-bulb reconnect, triggered from the UI's reconnect button when a
    // bulb shows red (unreachable) — a single targeted check against just this IP,
    // not a full subnet rescan.
    func reconnectBulb(ip: String, kind: BulbKind) {
        DispatchQueue.global(qos: .userInitiated).async {
            switch kind {
            case .wiz:
                let response = WizService.getPilot(ip: ip, timeout: 2.0)
                guard response.contains("\"result\"") else {
                    self.setBulbState(ip: ip, isReachable: false)
                    return
                }
                self.setBulbState(ip: ip, isOn: response.contains("\"state\":true"), isReachable: true)
            case .yeelight:
                let found = YeelightService.discover()
                guard let device = found.first(where: { $0.ip == ip }) else {
                    self.setBulbState(ip: ip, isReachable: false)
                    return
                }
                if let isOn = device.isOn {
                    self.setBulbState(ip: ip, isOn: isOn, isReachable: true)
                } else {
                    self.setBulbState(ip: ip, isReachable: true)
                }
            }
        }
    }

    private var stateRefreshTimer: Timer?

    // Load previously found bulbs instantly, skipping the subnet scan entirely.
    // Falls back to a full scan only if we've never found anything before.
    func loadSavedBulbsOrScan() {
        if loadKnownBulbs() {
            refreshBulbStates()
        } else {
            connectBulb()
        }
        startPeriodicStateRefresh()
    }

    // Some bulbs (seen on at least one Yeelight unit) are flaky over TCP and
    // won't reliably answer within a single launch-time attempt window, no
    // matter how many quick retries we throw at it. Rather than chase a
    // reliable one-shot check, keep periodically re-checking in the background
    // for as long as the app is open, so the toggle self-corrects whenever the
    // device finally responds — no manual refresh needed.
    private func startPeriodicStateRefresh() {
        stateRefreshTimer?.invalidate()
        stateRefreshTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            self?.refreshBulbStates()
        }
    }

    // Quick, targeted on/off check against just the already-known bulb IPs
    // (not a full subnet scan) so the toggle button reflects reality even
    // when we skipped rediscovery on launch.
    //
    // Wiz bulbs are checked with a direct per-IP UDP query (reliable in testing).
    // Yeelight bulbs are checked via the SAME SSDP discovery probe the full scan
    // uses — NOT a fresh TCP connection. Empirically, this specific Yeelight
    // hardware answers SSDP multicast far more reliably than a fresh TCP
    // get_prop connection (which drops a large fraction of attempts even with
    // retries) — the "yenile" button was correcting state reliably because it
    // takes the SSDP path; the old TCP-based check here didn't.
    func refreshBulbStates() {
        let wizBulbs = bulbs.filter { $0.kind == .wiz }
        let yeelightBulbs = bulbs.filter { $0.kind == .yeelight }

        for bulb in wizBulbs {
            DispatchQueue.global(qos: .userInitiated).async {
                let response = WizService.getPilot(ip: bulb.ip)
                guard response.contains("\"result\"") else {
                    self.setBulbState(ip: bulb.ip, isReachable: false)
                    return
                }
                self.setBulbState(ip: bulb.ip, isOn: response.contains("\"state\":true"), isReachable: true)
            }
        }

        guard !yeelightBulbs.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let found = YeelightService.discover()
            for bulb in yeelightBulbs {
                guard let device = found.first(where: { $0.ip == bulb.ip }) else {
                    self.setBulbState(ip: bulb.ip, isReachable: false)
                    continue
                }
                if let isOn = device.isOn {
                    self.setBulbState(ip: bulb.ip, isOn: isOn, isReachable: true)
                } else {
                    self.setBulbState(ip: bulb.ip, isReachable: true)
                }
            }
        }
    }

    private func loadKnownBulbs() -> Bool {
        guard let data = defaults.data(forKey: knownBulbsKey),
              let known = try? JSONDecoder().decode([KnownBulb].self, from: data),
              !known.isEmpty else {
            return false
        }
        bulbs = known.map { entry in
            Bulb(ip: entry.ip, color: savedColor(for: entry.ip), name: savedName(for: entry.ip), brightness: savedBrightness(for: entry.ip), kind: entry.kind)
        }
        bulbs.sort { $0.ip < $1.ip }
        statusMessage = "\(bulbs.count) bulb(s) loaded 💾"
        return true
    }

    private func saveKnownBulbs() {
        let known = bulbs.map { KnownBulb(ip: $0.ip, kind: $0.kind) }
        if let data = try? JSONEncoder().encode(known) {
            defaults.set(data, forKey: knownBulbsKey)
        }
    }

    // Manual fallback for when discovery doesn't find a bulb (e.g. SSDP multicast getting
    // dropped on some networks, or a Wiz bulb outside the scanned subnet) — connects straight
    // to a user-provided IP instead of relying on the subnet scan / SSDP probe.
    func addManualBulb(ip: String, kind: BulbKind, name: String) {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)

        statusMessage = "Bağlanılıyor... 🔍"
        isAddingManualBulb = true

        DispatchQueue.global(qos: .userInitiated).async {
            var isOn = false
            var reachable = false

            switch kind {
            case .wiz:
                let response = WizService.getPilot(ip: trimmedIP, timeout: 2.0)
                reachable = response.contains("\"result\"")
                isOn = response.contains("\"state\":true")
            case .yeelight:
                if let power = YeelightService.getPower(ip: trimmedIP) {
                    reachable = true
                    isOn = power
                }
            }

            DispatchQueue.main.async {
                self.isAddingManualBulb = false
                guard reachable else {
                    self.statusMessage = "Bağlanamadı ❌ — IP'yi ve ampulün açık olduğunu kontrol et"
                    return
                }
                if !trimmedName.isEmpty {
                    self.defaults.set(trimmedName, forKey: self.nameKey(for: trimmedIP))
                }
                if let index = self.bulbs.firstIndex(where: { $0.ip == trimmedIP }) {
                    self.bulbs[index].isOn = isOn
                    self.bulbs[index].kind = kind
                    self.bulbs[index].isReachable = true
                } else {
                    self.bulbs.append(Bulb(ip: trimmedIP, isOn: isOn, color: self.savedColor(for: trimmedIP), name: self.savedName(for: trimmedIP), brightness: self.savedBrightness(for: trimmedIP), kind: kind, isReachable: true))
                    self.bulbs.sort { $0.ip < $1.ip }
                }
                self.saveKnownBulbs()
                self.statusMessage = "Bağlandı ✅"
            }
        }
    }

    // Connect to all bulbs: Wiz bulbs are found by brute-forcing the local /24 subnet
    // (there's no better-known discovery protocol for them), Yeelight bulbs are found
    // via a single native SSDP multicast probe. Both run concurrently.
    func connectBulb() {
        statusMessage = "Scanning for bulbs on Wi-Fi... 🔍"
        isScanning = true
        bulbs = []

        let group = DispatchGroup()
        var foundCount = 0

        // Only ever mutated from the main queue below, so no lock is needed.
        func addFoundBulb(ip: String, kind: BulbKind, isOn: Bool) {
            DispatchQueue.main.async {
                guard !self.bulbs.contains(where: { $0.ip == ip }) else { return }
                foundCount += 1
                print("Found \(kind.displayName) bulb at IP: \(ip)")
                self.bulbs.append(Bulb(ip: ip, isOn: isOn, color: self.savedColor(for: ip), name: self.savedName(for: ip), brightness: self.savedBrightness(for: ip), kind: kind, isReachable: true))
                self.bulbs.sort { $0.ip < $1.ip }
            }
        }

        // Wiz: brute-force the subnet. OperationQueue bounds how many probes run at
        // once without blocking raw GCD worker threads (unlike a semaphore inside
        // .async blocks, which can starve some tasks entirely under a concurrent queue).
        //
        // Unlike the Mac build (which hardcodes 192.168.1.x), the phone's own Wi-Fi
        // subnet is detected dynamically since a phone roams networks far more often —
        // see WizService.localSubnetBase().
        let base = WizService.localSubnetBase() ?? "192.168.1"
        let range = 2..<255
        let scanQueue = OperationQueue()
        scanQueue.maxConcurrentOperationCount = 32

        for i in range {
            let ip = "\(base).\(i)"
            group.enter()

            scanQueue.addOperation {
                defer { group.leave() }
                let response = WizService.getPilot(ip: ip)
                if response.contains("\"result\"") {
                    let isOn = response.contains("\"state\":true")
                    addFoundBulb(ip: ip, kind: .wiz, isOn: isOn)
                }
            }
        }

        // Yeelight: one native SSDP multicast probe covers the whole subnet.
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            let found = YeelightService.discover()
            for device in found {
                addFoundBulb(ip: device.ip, kind: .yeelight, isOn: device.isOn ?? false)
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
}
