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
}

class VacuumService: ObservableObject {
    @Published var vacuums: [VacuumDevice] = []
    @Published var statusMessage: String = ""
    @Published var isConnecting: Bool = false

    private let defaults = UserDefaults.standard
    private let vacuumsKey = "vacuums"

    init() {
        guard let data = defaults.data(forKey: vacuumsKey),
              let decoded = try? JSONDecoder().decode([VacuumDevice].self, from: data) else { return }
        vacuums = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(vacuums) {
            defaults.set(data, forKey: vacuumsKey)
        }
    }

    func removeVacuum(ip: String) {
        vacuums.removeAll { $0.ip == ip }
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
                ? MiioService.getProperties(ip: device.ip, token: device.token, items: [(siid: 3, piid: 1), (siid: 2, piid: 1)])
                : nil

            var battery: Int?
            var stateCode: Int?
            for prop in props ?? [] {
                guard let siid = prop["siid"] as? Int, let piid = prop["piid"] as? Int else { continue }
                if siid == 3, piid == 1 { battery = prop["value"] as? Int }
                if siid == 2, piid == 1 { stateCode = prop["value"] as? Int }
            }

            DispatchQueue.main.async {
                guard let index = self.vacuums.firstIndex(where: { $0.ip == device.ip }) else { return }
                self.vacuums[index].isOnline = (info != nil)
                if let battery { self.vacuums[index].battery = battery }
                if let stateCode { self.vacuums[index].stateCode = stateCode }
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
}
