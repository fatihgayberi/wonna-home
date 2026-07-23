import Foundation

struct VacuumDevice: Identifiable, Codable, Equatable {
    var id: String { ip }
    var ip: String
    var token: String
    var name: String
    var model: String = ""
    var isOnline: Bool = false
    var battery: Int?
    var stateCode: Int?
    var fanSpeed: Int?
    var waterLevel: Int?
    var cleanArea: Int?
    var cleanTime: Int?
    var totalCleanArea: Int?
    var totalCleanTime: Int?
    var totalCleanCount: Int?

    // Token is deliberately excluded from Codable — it lives in the Keychain,
    // not in the UserDefaults-backed plist (which is plain text on disk).
    enum CodingKeys: String, CodingKey {
        case ip, name, model, isOnline, battery, stateCode, fanSpeed, waterLevel,
             cleanArea, cleanTime, totalCleanArea, totalCleanTime, totalCleanCount
    }

    init(ip: String, token: String, name: String, model: String = "", isOnline: Bool = false, battery: Int? = nil, stateCode: Int? = nil, fanSpeed: Int? = nil) {
        self.ip = ip
        self.token = token
        self.name = name
        self.model = model
        self.isOnline = isOnline
        self.battery = battery
        self.stateCode = stateCode
        self.fanSpeed = fanSpeed
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ip = try container.decode(String.self, forKey: .ip)
        name = try container.decode(String.self, forKey: .name)
        model = try container.decodeIfPresent(String.self, forKey: .model) ?? ""
        isOnline = try container.decodeIfPresent(Bool.self, forKey: .isOnline) ?? false
        battery = try container.decodeIfPresent(Int.self, forKey: .battery)
        stateCode = try container.decodeIfPresent(Int.self, forKey: .stateCode)
        fanSpeed = try container.decodeIfPresent(Int.self, forKey: .fanSpeed)
        waterLevel = try container.decodeIfPresent(Int.self, forKey: .waterLevel)
        cleanArea = try container.decodeIfPresent(Int.self, forKey: .cleanArea)
        cleanTime = try container.decodeIfPresent(Int.self, forKey: .cleanTime)
        totalCleanArea = try container.decodeIfPresent(Int.self, forKey: .totalCleanArea)
        totalCleanTime = try container.decodeIfPresent(Int.self, forKey: .totalCleanTime)
        totalCleanCount = try container.decodeIfPresent(Int.self, forKey: .totalCleanCount)
        token = "" // filled in from Keychain right after decoding, see VacuumService.init()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ip, forKey: .ip)
        try container.encode(name, forKey: .name)
        try container.encode(model, forKey: .model)
        try container.encode(isOnline, forKey: .isOnline)
        try container.encodeIfPresent(battery, forKey: .battery)
        try container.encodeIfPresent(stateCode, forKey: .stateCode)
        try container.encodeIfPresent(fanSpeed, forKey: .fanSpeed)
        try container.encodeIfPresent(waterLevel, forKey: .waterLevel)
        try container.encodeIfPresent(cleanArea, forKey: .cleanArea)
        try container.encodeIfPresent(cleanTime, forKey: .cleanTime)
        try container.encodeIfPresent(totalCleanArea, forKey: .totalCleanArea)
        try container.encodeIfPresent(totalCleanTime, forKey: .totalCleanTime)
        try container.encodeIfPresent(totalCleanCount, forKey: .totalCleanCount)
    }

    // From the MIoT "state" property (siid 2, piid 1) on mijia.vacuum.v2 / g1vacuum devices.
    var stateDescription: String {
        switch stateCode {
        case 1: return "Boşta"
        case 2: return "Temizliyor"
        case 3: return "Duraklatıldı"
        case 4: return "Hata"
        case 5: return "Şarj oluyor"
        case 6: return "Şarja gidiyor"
        default: return "Bilinmiyor"
        }
    }

    // From the "clean-record" service (siid 9) — current-session + lifetime cleaning stats.
    var cleanStatsSummary: String? {
        var parts: [String] = []
        if let cleanArea, let cleanTime {
            parts.append("Son: \(cleanArea)m² · \(cleanTime)dk")
        }
        if let totalCleanArea, let totalCleanTime, let totalCleanCount {
            parts.append("Toplam: \(totalCleanArea)m² · \(totalCleanTime)dk · \(totalCleanCount)x")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }
}

// From the MIoT "fan_speed" property (siid 2, piid 6) on mijia.vacuum.v2 / g1vacuum devices —
// matches python-miio's G1FanSpeed enum (Mute/Standard/Medium/High = 0/1/2/3).
enum VacuumFanSpeed: Int, CaseIterable {
    case mute = 0
    case standard = 1
    case medium = 2
    case high = 3

    var title: String {
        switch self {
        case .mute: return "Sessiz"
        case .standard: return "Standart"
        case .medium: return "Orta"
        case .high: return "Turbo"
        }
    }
}

// From the MIoT "target-water-level" property (siid 2, piid 5) — mop water flow.
enum VacuumWaterLevel: Int, CaseIterable {
    case level1 = 1
    case level2 = 2
    case level3 = 3

    var title: String {
        switch self {
        case .level1: return "Az"
        case .level2: return "Orta"
        case .level3: return "Yüksek"
        }
    }
}

// From the MIoT "direction-key" property (siid 8, piid 1) — manual drive remote control.
// The spec's value-list descriptions are all empty; mapping confirmed by hand against the
// real device (0=left, 1=right, 2=forward). Values 3/4 had no observed effect and were dropped.
enum VacuumDirection: Int, CaseIterable {
    case left = 0
    case right = 1
    case forward = 2
}

// Old on-disk shape (before tokens moved to the Keychain), used only to
// migrate any already-saved token out of UserDefaults on first load.
private struct LegacyVacuumRecord: Codable {
    let ip: String
    let token: String
}

class VacuumService: ObservableObject {
    @Published var vacuums: [VacuumDevice] = []
    @Published var statusMessage: String = ""
    @Published var isConnecting: Bool = false

    private let defaults = UserDefaults.standard
    private let vacuumsKey = "vacuums"

    init() {
        guard let data = defaults.data(forKey: vacuumsKey) else { return }

        // One-time migration: pull any token still embedded in the old
        // UserDefaults blob into the Keychain, then rewrite the blob without it.
        var migrated = false
        if let legacy = try? JSONDecoder().decode([LegacyVacuumRecord].self, from: data) {
            for record in legacy where !record.token.isEmpty && KeychainService.loadToken(for: record.ip) == nil {
                KeychainService.saveToken(record.token, for: record.ip)
                migrated = true
            }
        }

        guard let decoded = try? JSONDecoder().decode([VacuumDevice].self, from: data) else { return }
        vacuums = decoded.map { device in
            var device = device
            device.token = KeychainService.loadToken(for: device.ip) ?? ""
            return device
        }

        if migrated { save() } // rewrite UserDefaults now that tokens live in the Keychain
    }

    private func save() {
        for vacuum in vacuums where !vacuum.token.isEmpty {
            KeychainService.saveToken(vacuum.token, for: vacuum.ip)
        }
        if let data = try? JSONEncoder().encode(vacuums) {
            defaults.set(data, forKey: vacuumsKey)
        }
    }

    func removeVacuum(ip: String) {
        vacuums.removeAll { $0.ip == ip }
        KeychainService.deleteToken(for: ip)
        save()
    }

    // MARK: - Cross-device sync (Google Drive) — see DriveSyncService.swift

    func buildSyncSection() -> VacuumSyncSection {
        VacuumSyncSection(vacuums: vacuums.map { SyncVacuumEntry(ip: $0.ip, name: $0.name, model: $0.model) })
    }

    // Additive only — never touches an existing local entry (even a stale/offline one),
    // so a sync can't clobber a vacuum that took real effort to set up (token extraction,
    // see VACUUM_SETUP.md). Only adds entries for IPs not already known locally. Added
    // entries have no token (sync payloads never carry one) — they show up offline until
    // the user re-enters the token via "Süpürge Ekle" with the same IP.
    func applySync(_ entries: [SyncVacuumEntry]) {
        for entry in entries where !vacuums.contains(where: { $0.ip == entry.ip }) {
            vacuums.append(VacuumDevice(ip: entry.ip, token: "", name: entry.name, model: entry.model, isOnline: false))
        }
        save()
    }

    // Connects to (or re-tests) a vacuum by IP + token, using miIO.info as a
    // baseline reachability check, then saves it on success.
    func addOrTestVacuum(ip: String, token: String, name: String) {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)

        statusMessage = "Süpürgeye bağlanılıyor... 🔍"
        isConnecting = true

        DispatchQueue.global(qos: .userInitiated).async {
            let info = MiioService.getInfo(ip: trimmedIP, token: trimmedToken)

            DispatchQueue.main.async {
                self.isConnecting = false
                if let info {
                    let result = info["result"] as? [String: Any]
                    let model = result?["model"] as? String ?? ""
                    let device = VacuumDevice(
                        ip: trimmedIP,
                        token: trimmedToken,
                        name: trimmedName.isEmpty ? "Süpürge" : trimmedName,
                        model: model,
                        isOnline: true
                    )
                    if let index = self.vacuums.firstIndex(where: { $0.ip == trimmedIP }) {
                        self.vacuums[index] = device
                    } else {
                        self.vacuums.append(device)
                    }
                    self.save()
                    self.statusMessage = "Bağlandı ✅ (\(model))"
                    self.refreshStatus(device)
                } else {
                    self.statusMessage = "Bağlanamadı ❌ — IP/Token'ı kontrol et"
                }
            }
        }
    }

    // Pings the device and, if reachable, also pulls battery level + cleaning state.
    func refreshStatus(_ device: VacuumDevice) {
        DispatchQueue.global(qos: .userInitiated).async {
            let info = MiioService.getInfo(ip: device.ip, token: device.token)
            let props = info != nil
                ? MiioService.getProperties(ip: device.ip, token: device.token, items: [
                    (siid: 3, piid: 1), (siid: 2, piid: 1), (siid: 2, piid: 6), (siid: 2, piid: 5),
                    (siid: 9, piid: 1), (siid: 9, piid: 2), (siid: 9, piid: 3), (siid: 9, piid: 4), (siid: 9, piid: 5),
                ])
                : nil

            var battery: Int?
            var stateCode: Int?
            var fanSpeed: Int?
            var waterLevel: Int?
            var cleanArea: Int?
            var cleanTime: Int?
            var totalCleanArea: Int?
            var totalCleanTime: Int?
            var totalCleanCount: Int?
            for prop in props ?? [] {
                guard let siid = prop["siid"] as? Int, let piid = prop["piid"] as? Int else { continue }
                if siid == 3, piid == 1 { battery = prop["value"] as? Int }
                if siid == 2, piid == 1 { stateCode = prop["value"] as? Int }
                if siid == 2, piid == 6 { fanSpeed = prop["value"] as? Int }
                if siid == 2, piid == 5 { waterLevel = prop["value"] as? Int }
                if siid == 9, piid == 1 { cleanArea = prop["value"] as? Int }
                if siid == 9, piid == 2 { cleanTime = prop["value"] as? Int }
                if siid == 9, piid == 3 { totalCleanArea = prop["value"] as? Int }
                if siid == 9, piid == 4 { totalCleanTime = prop["value"] as? Int }
                if siid == 9, piid == 5 { totalCleanCount = prop["value"] as? Int }
            }

            DispatchQueue.main.async {
                guard let index = self.vacuums.firstIndex(where: { $0.ip == device.ip }) else { return }
                self.vacuums[index].isOnline = (info != nil)
                if let battery { self.vacuums[index].battery = battery }
                if let stateCode { self.vacuums[index].stateCode = stateCode }
                if let fanSpeed { self.vacuums[index].fanSpeed = fanSpeed }
                if let waterLevel { self.vacuums[index].waterLevel = waterLevel }
                if let cleanArea { self.vacuums[index].cleanArea = cleanArea }
                if let cleanTime { self.vacuums[index].cleanTime = cleanTime }
                if let totalCleanArea { self.vacuums[index].totalCleanArea = totalCleanArea }
                if let totalCleanTime { self.vacuums[index].totalCleanTime = totalCleanTime }
                if let totalCleanCount { self.vacuums[index].totalCleanCount = totalCleanCount }
            }
        }
    }

    // MARK: - Cleaning controls (MIoT actions on mijia.vacuum.v2 / g1vacuum devices)

    func startCleaning(_ device: VacuumDevice) {
        statusMessage = "Temizlik başlatılıyor... 🧹"
        DispatchQueue.global(qos: .userInitiated).async {
            let success = MiioService.callAction(ip: device.ip, token: device.token, siid: 2, aiid: 1)
            DispatchQueue.main.async {
                self.statusMessage = success ? "Temizlik başladı 🧹" : "Başlatılamadı ❌"
                self.refreshStatus(device)
            }
        }
    }

    func stopCleaning(_ device: VacuumDevice) {
        statusMessage = "Durduruluyor..."
        DispatchQueue.global(qos: .userInitiated).async {
            let success = MiioService.callAction(ip: device.ip, token: device.token, siid: 2, aiid: 2)
            DispatchQueue.main.async {
                self.statusMessage = success ? "Durduruldu ⏸️" : "Durdurulamadı ❌"
                self.refreshStatus(device)
            }
        }
    }

    func returnHome(_ device: VacuumDevice) {
        statusMessage = "Şarj istasyonuna gönderiliyor... 🔌"
        DispatchQueue.global(qos: .userInitiated).async {
            let success = MiioService.callAction(ip: device.ip, token: device.token, siid: 2, aiid: 3)
            DispatchQueue.main.async {
                self.statusMessage = success ? "Şarja gönderildi 🔌" : "Gönderilemedi ❌"
                self.refreshStatus(device)
            }
        }
    }

    func setFanSpeed(_ device: VacuumDevice, speed: VacuumFanSpeed) {
        if let index = vacuums.firstIndex(where: { $0.ip == device.ip }) {
            vacuums[index].fanSpeed = speed.rawValue // optimistic update, corrected by refreshStatus below if it fails
        }
        statusMessage = "Emiş gücü ayarlanıyor... 🌀"
        DispatchQueue.global(qos: .userInitiated).async {
            let success = MiioService.setProperty(ip: device.ip, token: device.token, siid: 2, piid: 6, value: speed.rawValue)
            DispatchQueue.main.async {
                self.statusMessage = success ? "Emiş gücü: \(speed.title) 🌀" : "Ayarlanamadı ❌"
                self.refreshStatus(device)
            }
        }
    }

    func setWaterLevel(_ device: VacuumDevice, level: VacuumWaterLevel) {
        if let index = vacuums.firstIndex(where: { $0.ip == device.ip }) {
            vacuums[index].waterLevel = level.rawValue // optimistic update, corrected by refreshStatus below if it fails
        }
        statusMessage = "Su seviyesi ayarlanıyor... 💧"
        DispatchQueue.global(qos: .userInitiated).async {
            let success = MiioService.setProperty(ip: device.ip, token: device.token, siid: 2, piid: 5, value: level.rawValue)
            DispatchQueue.main.async {
                self.statusMessage = success ? "Su seviyesi: \(level.title) 💧" : "Ayarlanamadı ❌"
                self.refreshStatus(device)
            }
        }
    }

    // MARK: - Manual drive (MIoT "direction-key" property, siid 8 piid 1)

    func sendDirection(_ device: VacuumDevice, direction: VacuumDirection) {
        DispatchQueue.global(qos: .userInitiated).async {
            let success = MiioService.setProperty(ip: device.ip, token: device.token, siid: 8, piid: 1, value: direction.rawValue)
            DispatchQueue.main.async {
                if !success { self.statusMessage = "Yön komutu gönderilemedi ❌" }
            }
        }
    }
}
