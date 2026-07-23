import Foundation
import CoreBluetooth
import CryptoSwift

// Xiaomi/Yunmai "Body Composition Scale S400" (model yunmai.scales.ms104) — a BLE-only
// device, no LAN/IP involved. It broadcasts weight/impedance/heart-rate as an AES-CCM
// encrypted "MiBeacon" advertisement (service UUID 0xFE95), decrypted with a per-device
// "beacon key" pulled from the Xiaomi cloud once (same tool used for the vacuum token,
// see VACUUM_SETUP.md and tools/xiaomi-cloud-tokens-extractor) — never derived on-device.
//
// Protocol reverse-engineered from the open-source "Bluetooth-Devices/xiaomi-ble" parser
// (the library behind Home Assistant's official Xiaomi BLE integration) and confirmed
// against this exact scale's live advertisements.
struct ScaleDevice: Identifiable, Codable, Equatable {
    var id: String { mac }
    var mac: String
    var beaconKey: String
    var name: String
    var isOnline: Bool = false
    var weightKg: Double?
    var impedanceOhm: Double?
    var heartRateBpm: Int?
    var lastUpdate: Date?

    // beaconKey is deliberately excluded from Codable — it lives in the Keychain,
    // not in the UserDefaults-backed plist (which is plain text on disk).
    enum CodingKeys: String, CodingKey {
        case mac, name, isOnline, weightKg, impedanceOhm, heartRateBpm, lastUpdate
    }

    init(mac: String, beaconKey: String, name: String) {
        self.mac = mac
        self.beaconKey = beaconKey
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mac = try container.decode(String.self, forKey: .mac)
        name = try container.decode(String.self, forKey: .name)
        isOnline = try container.decodeIfPresent(Bool.self, forKey: .isOnline) ?? false
        weightKg = try container.decodeIfPresent(Double.self, forKey: .weightKg)
        impedanceOhm = try container.decodeIfPresent(Double.self, forKey: .impedanceOhm)
        heartRateBpm = try container.decodeIfPresent(Int.self, forKey: .heartRateBpm)
        lastUpdate = try container.decodeIfPresent(Date.self, forKey: .lastUpdate)
        beaconKey = "" // filled in from Keychain right after decoding, see ScaleService.init()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(mac, forKey: .mac)
        try container.encode(name, forKey: .name)
        try container.encode(isOnline, forKey: .isOnline)
        try container.encodeIfPresent(weightKg, forKey: .weightKg)
        try container.encodeIfPresent(impedanceOhm, forKey: .impedanceOhm)
        try container.encodeIfPresent(heartRateBpm, forKey: .heartRateBpm)
        try container.encodeIfPresent(lastUpdate, forKey: .lastUpdate)
    }
}

struct ScaleMeasurement: Identifiable, Codable {
    var id = UUID()
    var date: Date
    var weightKg: Double
    var impedanceOhm: Double?
    var heartRateBpm: Int?
}

struct ScaleWeeklyStats {
    let average: Double
    let minimum: Double
    let maximum: Double
    let deltaFromPrevious: Double?
    let count: Int
}

final class ScaleService: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published var scales: [ScaleDevice] = []
    @Published var statusMessage: String = ""
    @Published var history: [String: [ScaleMeasurement]] = [:]

    private var manager: CBCentralManager!
    private let defaults = UserDefaults.standard
    private let scalesKey = "scales"
    private let historyKey = "scaleHistory"

    // A weigh-in streams several BLE packets over a few seconds while the reading
    // converges; committing to history on every packet would flood it with near-
    // duplicates. Instead each new weight (re)starts a short timer per scale and only
    // the last value once packets stop arriving — i.e. once the person steps off — gets
    // recorded, so each weigh-in session yields exactly one history entry.
    private var historyCommitTimers: [String: Timer] = [:]
    private let historyCommitDelay: TimeInterval = 3.0

    // Xiaomi hides the real BLE MAC behind CoreBluetooth's per-app peripheral.identifier
    // (privacy), but this scale conveniently echoes its own real MAC in-band on some
    // advertisements — cache it per-identifier so we can recognize a configured scale
    // even on packets that omit the MAC to save space.
    private var identifierToMac: [UUID: String] = [:]

    private static let xiaomiServiceUUID = CBUUID(string: "FE95")
    private static let bodyCompositionObjectType: UInt16 = 0x6E16

    override init() {
        super.init()
        load()
        loadHistory()
        manager = CBCentralManager(delegate: self, queue: nil)
    }

    private func load() {
        guard let data = defaults.data(forKey: scalesKey),
              let decoded = try? JSONDecoder().decode([ScaleDevice].self, from: data) else { return }
        scales = decoded.map { device in
            var device = device
            device.beaconKey = KeychainService.loadToken(for: device.mac, service: KeychainService.scaleService) ?? ""
            return device
        }
    }

    private func loadHistory() {
        guard let data = defaults.data(forKey: historyKey),
              let decoded = try? JSONDecoder().decode([String: [ScaleMeasurement]].self, from: data) else { return }
        history = decoded
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            defaults.set(data, forKey: historyKey)
        }
    }

    // Last 7 days of history for a scale, oldest first.
    func weeklyMeasurements(for mac: String) -> [ScaleMeasurement] {
        let cutoff = Date().addingTimeInterval(-7 * 24 * 3600)
        return (history[mac] ?? [])
            .filter { $0.date >= cutoff }
            .sorted { $0.date < $1.date }
    }

    func weeklyStats(for mac: String) -> ScaleWeeklyStats? {
        let entries = weeklyMeasurements(for: mac)
        guard !entries.isEmpty else { return nil }
        let weights = entries.map(\.weightKg)
        let allForScale = (history[mac] ?? []).sorted { $0.date < $1.date }
        let previous = allForScale.last(where: { $0.date < (entries.first?.date ?? .distantPast) })

        return ScaleWeeklyStats(
            average: weights.reduce(0, +) / Double(weights.count),
            minimum: weights.min() ?? 0,
            maximum: weights.max() ?? 0,
            deltaFromPrevious: previous.map { (entries.last?.weightKg ?? 0) - $0.weightKg },
            count: entries.count
        )
    }

    private func commitHistoryEntry(mac: String) {
        guard let scale = scales.first(where: { $0.mac == mac }), let weight = scale.weightKg else { return }
        let entry = ScaleMeasurement(date: Date(), weightKg: weight, impedanceOhm: scale.impedanceOhm, heartRateBpm: scale.heartRateBpm)
        history[mac, default: []].append(entry)
        saveHistory()
    }

    private func save() {
        for scale in scales where !scale.beaconKey.isEmpty {
            KeychainService.saveToken(scale.beaconKey, for: scale.mac, service: KeychainService.scaleService)
        }
        if let data = try? JSONEncoder().encode(scales) {
            defaults.set(data, forKey: scalesKey)
        }
    }

    func addScale(mac: String, beaconKey: String, name: String) -> Bool {
        let trimmedMac = mac.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let trimmedKey = beaconKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)

        guard isValidMac(trimmedMac), trimmedKey.count == 32, trimmedKey.allSatisfy(\.isHexDigit) else {
            return false
        }

        let device = ScaleDevice(mac: trimmedMac, beaconKey: trimmedKey, name: trimmedName.isEmpty ? "Tartı" : trimmedName)
        if let index = scales.firstIndex(where: { $0.mac == trimmedMac }) {
            scales[index] = device
        } else {
            scales.append(device)
        }
        save()
        statusMessage = "Tartı eklendi — üzerine çıkınca burada görünecek 📶"
        return true
    }

    func removeScale(mac: String) {
        scales.removeAll { $0.mac == mac }
        KeychainService.deleteToken(for: mac, service: KeychainService.scaleService)
        save()
    }

    private func isValidMac(_ mac: String) -> Bool {
        let parts = mac.split(separator: ":")
        guard parts.count == 6 else { return false }
        return parts.allSatisfy { $0.count == 2 && $0.allSatisfy(\.isHexDigit) }
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else { return }
        central.scanForPeripherals(withServices: [Self.xiaomiServiceUUID], options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard let serviceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data],
              let payload = serviceData[Self.xiaomiServiceUUID] else { return }
        handleMiBeacon(payload: [UInt8](payload), peripheralId: peripheral.identifier)
    }

    // MARK: - MiBeacon envelope (Xiaomi service UUID 0xFE95)

    private func handleMiBeacon(payload data: [UInt8], peripheralId: UUID) {
        guard data.count >= 5 else { return }

        let frameControl = UInt16(data[0]) | (UInt16(data[1]) << 8)
        let isMesh = (frameControl >> 7) & 1
        let version = frameControl >> 12
        guard isMesh == 0, version >= 2 else { return }

        let hasObject = (frameControl >> 6) & 1
        let hasCapability = (frameControl >> 5) & 1
        let hasMac = (frameControl >> 4) & 1
        let isEncrypted = (frameControl >> 3) & 1

        let deviceId = UInt16(data[2]) | (UInt16(data[3]) << 8)

        var i = 5
        if hasMac == 1 {
            guard data.count >= i + 6 else { return }
            let macReversed = Array(data[i..<(i + 6)])
            let mac = macReversed.reversed().map { String(format: "%02X", $0) }.joined(separator: ":")
            identifierToMac[peripheralId] = mac
            i += 6
        }

        guard let mac = identifierToMac[peripheralId],
              let scaleIndex = scales.firstIndex(where: { $0.mac == mac }) else { return }

        if hasCapability == 1 {
            i += 1
            guard data.count > i - 1 else { return }
            if (data[i - 1] & 0x20) != 0 { i += 1 } // capability_io byte, unused
        }

        guard hasObject == 1 else {
            // Idle/reset advertisement (e.g. person stepped off) — no measurement in this packet.
            DispatchQueue.main.async { self.scales[scaleIndex].isOnline = true }
            return
        }

        guard data.count >= i + 3 else { return }

        let payload: [UInt8]?
        if isEncrypted == 1 {
            payload = decryptMiBeacon(data: data, objectStart: i, mac: mac, beaconKeyHex: scales[scaleIndex].beaconKey)
        } else {
            payload = Array(data[i...])
        }
        guard let objectPayload = payload else { return }

        parseObjects(objectPayload, scaleIndex: scaleIndex)
    }

    // MiBeacon V4/V5 AES-CCM decryption, per Bluetooth-Devices/xiaomi-ble's
    // _decrypt_mibeacon_v4_v5: nonce = reversed(MAC) + productId+counter(3) + trailer(3),
    // 4-byte MIC at the very end, associated data is the constant byte 0x11.
    private func decryptMiBeacon(data: [UInt8], objectStart: Int, mac: String, beaconKeyHex: String) -> [UInt8]? {
        guard data.count >= objectStart + 7,
              let beaconKey = Data(hexString: beaconKeyHex).map({ [UInt8]($0) }),
              beaconKey.count == 16 else { return nil }

        let macBytes = mac.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard macBytes.count == 6 else { return nil }

        let count = data.count
        let nonce = macBytes.reversed() + data[2..<5] + data[(count - 7)..<(count - 4)]
        let mic = Array(data[(count - 4)...])
        let encrypted = Array(data[objectStart..<(count - 7)])
        let associatedData: [UInt8] = [0x11]

        do {
            let aes = try AES(
                key: beaconKey,
                blockMode: CCM(iv: Array(nonce), tagLength: 4, messageLength: encrypted.count, additionalAuthenticatedData: associatedData),
                padding: .noPadding
            )
            return try aes.decrypt(encrypted + mic)
        } catch {
            return nil
        }
    }

    // MiBeacon objects are TLV-ish: 2-byte type, 1-byte length, then payload.
    private func parseObjects(_ payload: [UInt8], scaleIndex: Int) {
        var start = 0
        while payload.count >= start + 3 {
            let objType = UInt16(payload[start]) | (UInt16(payload[start + 1]) << 8)
            let objLength = Int(payload[start + 2])
            let nextStart = start + 3 + objLength
            guard payload.count >= nextStart else { break }
            let object = Array(payload[(start + 3)..<nextStart])

            if objType == Self.bodyCompositionObjectType {
                applyBodyComposition(object, scaleIndex: scaleIndex)
            }
            start = nextStart
        }
    }

    // profile_id(1) + data(4, little-endian uint32) + timestamp(4, little-endian uint32).
    // data packs mass (0.1kg units, bits 0-10), heart rate (bits 11-17, biased by 50,
    // 127 = not present), and impedance (0.1Ω units, bits 18+).
    private func applyBodyComposition(_ object: [UInt8], scaleIndex: Int) {
        guard object.count == 9 else { return }
        let value = UInt32(object[1]) | (UInt32(object[2]) << 8) | (UInt32(object[3]) << 16) | (UInt32(object[4]) << 24)

        let massRaw = value & 0x7FF
        let heartRateRaw = (value >> 11) & 0x7F
        let impedanceRaw = value >> 18

        DispatchQueue.main.async {
            let mac = self.scales[scaleIndex].mac
            self.scales[scaleIndex].isOnline = true
            self.scales[scaleIndex].lastUpdate = Date()
            if massRaw != 0 {
                self.scales[scaleIndex].weightKg = Double(massRaw) / 10.0
                self.armHistoryCommit(mac: mac)
            }
            if heartRateRaw > 0 && heartRateRaw < 127 {
                self.scales[scaleIndex].heartRateBpm = Int(heartRateRaw) + 50
            }
            if impedanceRaw != 0 {
                self.scales[scaleIndex].impedanceOhm = Double(impedanceRaw) / 10.0
            }
            self.statusMessage = "Ölçüm alındı ⚖️"
        }
    }

    private func armHistoryCommit(mac: String) {
        historyCommitTimers[mac]?.invalidate()
        let timer = Timer(timeInterval: historyCommitDelay, repeats: false) { [weak self] _ in
            self?.commitHistoryEntry(mac: mac)
        }
        RunLoop.main.add(timer, forMode: .common)
        historyCommitTimers[mac] = timer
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
