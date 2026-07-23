import SwiftUI
import UIKit
import AVFoundation

extension Color {
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        self = Color(
            red: Double((value & 0xFF0000) >> 16) / 255,
            green: Double((value & 0x00FF00) >> 8) / 255,
            blue: Double(value & 0x0000FF) / 255
        )
    }

    func toHex() -> String {
        let uiColor = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}

struct HexColorField: View {
    @Binding var color: Color
    var onFocusChange: ((Bool) -> Void)? = nil
    @State private var text: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("#RRGGBB", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .foregroundColor(.white)
            .frame(width: 68)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.1))
            .cornerRadius(6)
            .focused($isFocused)
            .onAppear { text = color.toHex() }
            .onChange(of: color) { _, newColor in
                text = newColor.toHex()
            }
            .onChange(of: isFocused) { _, focused in
                onFocusChange?(focused)
            }
            .onSubmit {
                if let parsed = Color(hex: text) {
                    color = parsed
                } else {
                    text = color.toHex()
                }
            }
    }
}

class SoundPlayer: ObservableObject {
    var player: AVAudioPlayer?

    init() {
        // .ambient respects the mute switch, like a normal UI sound effect.
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    func play(_ name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav") else {
            print("Sound file '\(name).wav' not found.")
            return
        }

        do {
            player = try AVAudioPlayer(contentsOf: url)
            player?.volume = 1
            player?.play()
        } catch {
            print("Error playing sound: \(error.localizedDescription)")
        }
    }
}

struct BulbRow: View {
    @Environment(\.colorScheme) var colorScheme
    let bulb: Bulb
    let onToggle: (Bulb) -> Void
    let onColorChange: (Bulb, Color) -> Void
    let onRename: (Bulb, String) -> Void
    let onBrightnessChange: (Bulb, Int) -> Void
    let onReconnect: (Bulb) -> Void
    var onColorFieldFocusChange: ((Bool) -> Void)? = nil

    @State private var isReconnecting = false

    @State private var scale: CGFloat = 1.0
    @State private var selectedColor: Color = .white
    @State private var colorDebounceTask: DispatchWorkItem?
    @State private var isSyncingColor = false
    @State private var editedName: String = ""
    @State private var nameDebounceTask: DispatchWorkItem?
    @State private var brightness: Double = 100
    @State private var brightnessDebounceTask: DispatchWorkItem?
    @State private var isSyncingBrightness = false

    var body: some View {
        VStack(spacing: 8) {
        HStack {
            Button(action: {
                isReconnecting = true
                onReconnect(bulb)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    isReconnecting = false
                }
            }) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.1))
                    .foregroundColor(.white)
                    .clipShape(Circle())
                    .rotationEffect(.degrees(isReconnecting ? 360 : 0))
                    .animation(isReconnecting ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: isReconnecting)
            }
            .buttonStyle(PlainButtonStyle())

            VStack(alignment: .leading, spacing: 2) {
                TextField("Bulb name", text: $editedName)
                    .textFieldStyle(.plain)
                    .font(.custom("Avenir-Heavy", size: 15))
                    .foregroundColor(.white)
                    .onAppear { editedName = bulb.name }
                    .onChange(of: editedName) { _, newValue in
                        nameDebounceTask?.cancel()
                        let task = DispatchWorkItem { onRename(bulb, newValue) }
                        nameDebounceTask = task
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: task)
                    }

                HStack(spacing: 5) {
                    Circle()
                        .fill(bulb.isReachable ? Color.green : Color.red)
                        .frame(width: 8, height: 8)
                    Text("\(bulb.ip) · \(bulb.kind.displayName) · \(bulb.isOn ? "On" : "Off")")
                        .font(.custom("Avenir", size: 12))
                        .foregroundColor(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 8)

            Button(action: {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.3)) {
                    scale = 1.1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        scale = 1.0
                    }
                }
                onToggle(bulb)
            }) {
                Image(systemName: bulb.isOn ? "lightbulb.fill" : "lightbulb.slash")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 90, height: 38)
                    .background(bulb.isOn ? Color.red : Color.green)
                    .foregroundColor(.white)
                    .cornerRadius(19)
                    .scaleEffect(scale)
            }
            .buttonStyle(PlainButtonStyle())
        }

        HStack(spacing: 8) {
            HexColorField(color: $selectedColor, onFocusChange: onColorFieldFocusChange)

            ColorPicker("", selection: $selectedColor, supportsOpacity: false)
                .labelsHidden()
                .frame(width: 28)
                .onAppear {
                    isSyncingColor = true
                    selectedColor = bulb.color
                }
                .onChange(of: selectedColor) { _, newColor in
                    if isSyncingColor {
                        isSyncingColor = false
                        return
                    }
                    colorDebounceTask?.cancel()
                    let task = DispatchWorkItem { onColorChange(bulb, newColor) }
                    colorDebounceTask = task
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: task)
                }

            Spacer()
        }

        HStack(spacing: 8) {
            Image(systemName: "sun.max.fill")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.5))

            Slider(value: $brightness, in: 1...100, step: 1)
                .onAppear {
                    isSyncingBrightness = true
                    brightness = Double(bulb.brightness)
                }
                .onChange(of: brightness) { _, newValue in
                    if isSyncingBrightness {
                        isSyncingBrightness = false
                        return
                    }
                    brightnessDebounceTask?.cancel()
                    let task = DispatchWorkItem { onBrightnessChange(bulb, Int(newValue)) }
                    brightnessDebounceTask = task
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: task)
                }

            Text("\(Int(brightness))%")
                .font(.custom("Avenir", size: 11))
                .foregroundColor(.white.opacity(0.6))
                .frame(width: 34, alignment: .trailing)
        }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.08))
        .cornerRadius(14)
    }
}

struct QuickActionButton: View {
    let action: QuickAction
    let onRun: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Button(action: onRun) {
            VStack(spacing: 6) {
                HStack(spacing: 3) {
                    ForEach(action.settings, id: \.ip) { setting in
                        Circle()
                            .fill(setting.turnsOn
                                  ? Color(red: Double(setting.red) / 255, green: Double(setting.green) / 255, blue: Double(setting.blue) / 255)
                                  : Color.white.opacity(0.25))
                            .frame(width: 10, height: 10)
                    }
                }
                Text(action.name)
                    .font(.custom("Avenir-Heavy", size: 12))
                    .foregroundColor(.white)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minWidth: 74)
            .background(Color.white.opacity(0.1))
            .cornerRadius(14)
        }
        .buttonStyle(PlainButtonStyle())
        .contextMenu {
            Button("Düzenle", action: onEdit)
            Button("Sil", role: .destructive, action: onDelete)
        }
    }
}

struct QuickActionEditor: View {
    let bulbs: [Bulb]
    let existing: QuickAction?
    let onSave: (QuickAction) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var includedIPs: Set<String>
    @State private var perBulbOn: [String: Bool]
    @State private var perBulbColor: [String: Color]

    init(bulbs: [Bulb], existing: QuickAction? = nil, onSave: @escaping (QuickAction) -> Void) {
        self.bulbs = bulbs
        self.existing = existing
        self.onSave = onSave

        var ips = Set<String>()
        var onStates: [String: Bool] = [:]
        var colors: [String: Color] = [:]
        for setting in existing?.settings ?? [] {
            ips.insert(setting.ip)
            onStates[setting.ip] = setting.turnsOn
            colors[setting.ip] = Color(red: Double(setting.red) / 255, green: Double(setting.green) / 255, blue: Double(setting.blue) / 255)
        }
        _name = State(initialValue: existing?.name ?? "")
        _includedIPs = State(initialValue: ips)
        _perBulbOn = State(initialValue: onStates)
        _perBulbColor = State(initialValue: colors)
    }

    private func includedBinding(_ bulb: Bulb) -> Binding<Bool> {
        Binding(
            get: { includedIPs.contains(bulb.ip) },
            set: { isIncluded in
                if isIncluded {
                    includedIPs.insert(bulb.ip)
                    if perBulbOn[bulb.ip] == nil { perBulbOn[bulb.ip] = true }
                    if perBulbColor[bulb.ip] == nil { perBulbColor[bulb.ip] = bulb.color }
                } else {
                    includedIPs.remove(bulb.ip)
                }
            }
        )
    }

    private func onBinding(_ bulb: Bulb) -> Binding<Bool> {
        Binding(
            get: { perBulbOn[bulb.ip] ?? true },
            set: { perBulbOn[bulb.ip] = $0 }
        )
    }

    private func colorBinding(_ bulb: Bulb) -> Binding<Color> {
        Binding(
            get: { perBulbColor[bulb.ip] ?? .white },
            set: { perBulbColor[bulb.ip] = $0 }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(existing == nil ? "Yeni Hızlı Eylem" : "Eylemi Düzenle")
                .font(.custom("Avenir-Heavy", size: 18))

            TextField("Eylem adı (ör. Film Modu)", text: $name)
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 12) {
                Text("Ampuller")
                    .font(.custom("Avenir-Heavy", size: 13))
                    .foregroundColor(.secondary)

                if bulbs.isEmpty {
                    Text("Önce ampul taraması yapmalısın.")
                        .font(.custom("Avenir", size: 13))
                        .foregroundColor(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(bulbs) { bulb in
                                VStack(alignment: .leading, spacing: 6) {
                                    Toggle("\(bulb.name.isEmpty ? bulb.ip : bulb.name) (\(bulb.kind.displayName))", isOn: includedBinding(bulb))

                                    if includedIPs.contains(bulb.ip) {
                                        HStack {
                                            Picker("", selection: onBinding(bulb)) {
                                                Text("Aç").tag(true)
                                                Text("Kapat").tag(false)
                                            }
                                            .pickerStyle(.segmented)
                                            .frame(width: 140)
                                            .labelsHidden()

                                            if perBulbOn[bulb.ip] ?? true {
                                                HexColorField(color: colorBinding(bulb))

                                                ColorPicker("", selection: colorBinding(bulb), supportsOpacity: false)
                                                    .labelsHidden()
                                            }

                                            Spacer()
                                        }
                                        .padding(.leading, 18)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("İptal") { dismiss() }
                Button("Kaydet") {
                    let settings: [BulbSetting] = includedIPs.map { ip in
                        let turnsOn = perBulbOn[ip] ?? true
                        let color = perBulbColor[ip] ?? .white
                        let uiColor = UIColor(color)
                        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
                        let kind = bulbs.first(where: { $0.ip == ip })?.kind ?? .wiz
                        return BulbSetting(
                            ip: ip,
                            kind: kind,
                            turnsOn: turnsOn,
                            red: Int((r * 255).rounded()),
                            green: Int((g * 255).rounded()),
                            blue: Int((b * 255).rounded())
                        )
                    }
                    let action = QuickAction(
                        id: existing?.id ?? UUID(),
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Eylem" : name,
                        settings: settings
                    )
                    onSave(action)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || includedIPs.isEmpty)
            }
        }
        .padding(20)
        .presentationDetents([.medium, .large])
    }
}

enum QuickActionEditorMode: Identifiable {
    case new
    case edit(QuickAction)

    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let action): return action.id.uuidString
        }
    }

    var existingAction: QuickAction? {
        if case .edit(let action) = self { return action }
        return nil
    }
}

// Confirmed direction: 1 = Sağ (Right), 2 = İleri (Forward). 3/4 had no observed
// effect when tested against the real device, so they stay unlabeled/dashed until
// someone confirms what (if anything) they do.
private struct VacuumDirectionButton: View {
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 40, height: 40)
                .background(Color.white.opacity(0.14))
                .clipShape(Circle())
        }
        .buttonStyle(PlainButtonStyle())
    }
}

struct VacuumRow: View {
    let vacuum: VacuumDevice
    let onRefresh: () -> Void
    let onStart: () -> Void
    let onStop: () -> Void
    let onHome: () -> Void
    let onDelete: () -> Void
    let onFanSpeedChange: (VacuumFanSpeed) -> Void
    let onWaterLevelChange: (VacuumWaterLevel) -> Void
    let onDirection: (VacuumDirection) -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(vacuum.name)
                        .font(.custom("Avenir-Heavy", size: 15))
                        .foregroundColor(.white)
                    HStack(spacing: 4) {
                        Text(vacuum.ip)
                        Text("·")
                        Text(vacuum.stateDescription)
                        if let battery = vacuum.battery {
                            Text("· 🔋\(battery)%")
                        }
                    }
                    .font(.custom("Avenir", size: 12))
                    .foregroundColor(.white.opacity(0.6))
                }

                Spacer()

                Circle()
                    .fill(vacuum.isOnline ? Color.green : Color.red)
                    .frame(width: 10, height: 10)

                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white)
                        .padding(8)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Circle())
                }
                .buttonStyle(PlainButtonStyle())
                .padding(.leading, 8)
            }

            if let stats = vacuum.cleanStatsSummary {
                Text(stats)
                    .font(.custom("Avenir", size: 11))
                    .foregroundColor(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 6) {
                ForEach(VacuumFanSpeed.allCases, id: \.self) { speed in
                    let isSelected = vacuum.fanSpeed == speed.rawValue
                    Button(action: { onFanSpeedChange(speed) }) {
                        Text(speed.title)
                            .font(.custom("Avenir-Heavy", size: 11))
                            .frame(maxWidth: .infinity)
                            .frame(height: 26)
                            .background(isSelected ? Color.white.opacity(0.9) : Color.white.opacity(0.1))
                            .foregroundColor(isSelected ? .black : .white)
                            .cornerRadius(13)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }

            HStack(spacing: 6) {
                ForEach(VacuumWaterLevel.allCases, id: \.self) { level in
                    let isSelected = vacuum.waterLevel == level.rawValue
                    Button(action: { onWaterLevelChange(level) }) {
                        Text("💧 " + level.title)
                            .font(.custom("Avenir-Heavy", size: 11))
                            .frame(maxWidth: .infinity)
                            .frame(height: 26)
                            .background(isSelected ? Color.white.opacity(0.9) : Color.white.opacity(0.1))
                            .foregroundColor(isSelected ? .black : .white)
                            .cornerRadius(13)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }

            HStack(spacing: 10) {
                Button(action: onStart) {
                    Label("Başlat", systemImage: "play.fill")
                        .font(.custom("Avenir-Heavy", size: 13))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(17)
                }
                .buttonStyle(PlainButtonStyle())

                Button(action: onStop) {
                    Label("Durdur", systemImage: "pause.fill")
                        .font(.custom("Avenir-Heavy", size: 13))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(Color.orange)
                        .foregroundColor(.white)
                        .cornerRadius(17)
                }
                .buttonStyle(PlainButtonStyle())

                Button(action: onHome) {
                    Label("Şarja Git", systemImage: "bolt.fill")
                        .font(.custom("Avenir-Heavy", size: 13))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(17)
                }
                .buttonStyle(PlainButtonStyle())
            }

            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.04))
                    .frame(width: 110, height: 96)

                VacuumDirectionButton(systemImage: "arrow.up", action: { onDirection(.forward) })
                    .offset(y: -28)
                VacuumDirectionButton(systemImage: "arrow.left", action: { onDirection(.left) })
                    .offset(x: -32, y: 24)
                VacuumDirectionButton(systemImage: "arrow.right", action: { onDirection(.right) })
                    .offset(x: 32, y: 24)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.08))
        .cornerRadius(14)
        .contextMenu {
            Button("Sil", role: .destructive, action: onDelete)
        }
    }
}

struct BulbAddForm: View {
    let isConnecting: Bool
    let statusMessage: String
    let onSubmit: (String, BulbKind, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""
    @State private var ip: String = ""
    @State private var kind: BulbKind = .yeelight

    private var isValidIPv4: Bool {
        let parts = ip.trimmingCharacters(in: .whitespaces).split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let value = Int(part) else { return false }
            return value >= 0 && value <= 255
        }
    }

    private var canSubmit: Bool { !isConnecting && isValidIPv4 }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Ampul Ekle (IP ile)")
                .font(.custom("Avenir-Heavy", size: 18))

            Picker("Tür", selection: $kind) {
                Text("Yeelight").tag(BulbKind.yeelight)
                Text("Wiz").tag(BulbKind.wiz)
            }
            .pickerStyle(.segmented)

            TextField("İsim (opsiyonel)", text: $name)
                .textFieldStyle(.roundedBorder)

            TextField("IP adresi (ör. 192.168.1.50)", text: $ip)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.numbersAndPunctuation)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.custom("Avenir", size: 12))
                    .foregroundColor(.secondary)
            }

            HStack {
                Spacer()
                Button("İptal") { dismiss() }
                Button(action: { onSubmit(ip, kind, name) }) {
                    HStack(spacing: 6) {
                        if isConnecting {
                            ProgressView().scaleEffect(0.6)
                        }
                        Text(isConnecting ? "Bağlanılıyor..." : "Bağlan")
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
        }
        .padding(20)
        .presentationDetents([.medium])
    }
}

struct VacuumAddForm: View {
    let isConnecting: Bool
    let statusMessage: String
    let onSubmit: (String, String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""
    @State private var ip: String = ""
    @State private var token: String = ""

    private var isValidIPv4: Bool {
        let parts = ip.trimmingCharacters(in: .whitespaces).split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let value = Int(part) else { return false }
            return value >= 0 && value <= 255
        }
    }

    private var canSubmit: Bool {
        !isConnecting
            && isValidIPv4
            && token.trimmingCharacters(in: .whitespaces).count == 32
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Süpürge Ekle")
                .font(.custom("Avenir-Heavy", size: 18))

            TextField("İsim (ör. Süpürge)", text: $name)
                .textFieldStyle(.roundedBorder)

            TextField("IP adresi (ör. 192.168.1.124)", text: $ip)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.numbersAndPunctuation)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            SecureField("Token (32 haneli hex)", text: $token)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.custom("Avenir", size: 12))
                    .foregroundColor(.secondary)
            }

            HStack {
                Spacer()
                Button("İptal") { dismiss() }
                Button(action: { onSubmit(ip, token, name) }) {
                    HStack(spacing: 6) {
                        if isConnecting {
                            ProgressView().scaleEffect(0.6)
                        }
                        Text(isConnecting ? "Bağlanılıyor..." : "Bağlan")
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
        }
        .padding(20)
        .presentationDetents([.medium, .large])
    }
}

enum AppTab: CaseIterable {
    case light
    case vacuum

    var title: String {
        switch self {
        case .light: return "Light"
        case .vacuum: return "Vacuum"
        }
    }
}

// Small reusable UI for the optional Google Drive settings sync (see DriveSyncService.swift).
// Used once in the Light tab (bulb settings) and once in the Vacuum tab (vacuum list) —
// both share the same Drive file ID but act on independent sections of the JSON, so a
// sync in one tab can't affect the other.
struct DriveSyncControls: View {
    let title: String
    @Binding var fileIDInput: String
    let isSyncing: Bool
    let statusMessage: String
    let onExport: () -> Void
    let onSync: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.custom("Avenir-Heavy", size: 14))
                .foregroundColor(.white.opacity(0.8))

            TextField("Drive dosya linki veya ID", text: $fileIDInput)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit {
                    DriveSyncService.fileID = DriveSyncService.parseFileID(from: fileIDInput)
                }

            HStack(spacing: 10) {
                Button(action: onExport) {
                    Text("Dışa Aktar")
                        .font(.custom("Avenir-Heavy", size: 12))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.1))
                        .foregroundColor(.white)
                        .cornerRadius(12)
                }
                .buttonStyle(PlainButtonStyle())

                Button(action: onSync) {
                    HStack(spacing: 6) {
                        if isSyncing { ProgressView().scaleEffect(0.6) }
                        Text(isSyncing ? "Senkronize ediliyor..." : "Senkronize Et")
                    }
                    .font(.custom("Avenir-Heavy", size: 12))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.1))
                    .foregroundColor(.white)
                    .cornerRadius(12)
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(isSyncing || fileIDInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.custom("Avenir", size: 11))
                    .foregroundColor(.white.opacity(0.6))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.06))
        .cornerRadius(14)
    }
}

struct SettingsView: View {
    @Binding var fileIDInput: String
    let isSyncingBulbs: Bool
    let bulbSyncStatus: String
    let onExportBulbs: () -> Void
    let onSyncBulbs: () -> Void
    let isSyncingVacuum: Bool
    let vacuumSyncStatus: String
    let onExportVacuum: () -> Void
    let onSyncVacuum: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Ayarlar")
                    .font(.custom("Avenir-Heavy", size: 18))
                Spacer()
                Button("Kapat") { dismiss() }
            }

            DriveSyncControls(
                title: "Senkronizasyon (Ampuller)",
                fileIDInput: $fileIDInput,
                isSyncing: isSyncingBulbs,
                statusMessage: bulbSyncStatus,
                onExport: onExportBulbs,
                onSync: onSyncBulbs
            )

            DriveSyncControls(
                title: "Senkronizasyon (Süpürge)",
                fileIDInput: $fileIDInput,
                isSyncing: isSyncingVacuum,
                statusMessage: vacuumSyncStatus,
                onExport: onExportVacuum,
                onSync: onSyncVacuum
            )

            Spacer()
        }
        .padding(20)
        .presentationDetents([.medium])
    }
}

struct ContentView: View {
    @Environment(\.colorScheme) var colorScheme
    @StateObject private var viewModel: BulbService
    @StateObject private var soundPlayer = SoundPlayer()
    @StateObject private var vacuumService = VacuumService()
    @State private var editorMode: QuickActionEditorMode?
    @State private var selectedTab: AppTab = .light
    @State private var showingAddVacuum = false
    @State private var showingAddBulb = false
    @State private var driveFileIDInput = ""
    @State private var isSyncingBulbs = false
    @State private var bulbSyncStatus = ""
    @State private var isSyncingVacuum = false
    @State private var vacuumSyncStatus = ""
    @State private var showingSettings = false

    init() {
        _viewModel = StateObject(wrappedValue: BulbService())
    }

    private func toggle(_ bulb: Bulb) {
        soundPlayer.play(bulb.isOn ? "off" : "on")
        DispatchQueue.global(qos: .userInitiated).async {
            if bulb.isOn {
                viewModel.lightOff(ip: bulb.ip, kind: bulb.kind)
            } else {
                viewModel.lightOn(ip: bulb.ip, kind: bulb.kind)
            }
        }
    }

    private func turnAllOn() {
        soundPlayer.play("on")
        let targets = viewModel.bulbs.map { ($0.ip, $0.kind) }
        DispatchQueue.global(qos: .userInitiated).async {
            for (ip, kind) in targets {
                viewModel.lightOn(ip: ip, kind: kind)
            }
        }
    }

    private func turnAllOff() {
        soundPlayer.play("off")
        let targets = viewModel.bulbs.map { ($0.ip, $0.kind) }
        DispatchQueue.global(qos: .userInitiated).async {
            for (ip, kind) in targets {
                viewModel.lightOff(ip: ip, kind: kind)
            }
        }
    }

    private func runQuickAction(_ action: QuickAction) {
        let anyOn = action.settings.contains { $0.turnsOn }
        soundPlayer.play(anyOn ? "on" : "off")
        DispatchQueue.global(qos: .userInitiated).async {
            viewModel.runQuickAction(action)
        }
    }

    private func rename(_ bulb: Bulb, _ name: String) {
        viewModel.renameBulb(ip: bulb.ip, name: name)
    }

    private func changeColor(_ bulb: Bulb, _ color: Color) {
        let uiColor = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        let red = Int((r * 255).rounded())
        let green = Int((g * 255).rounded())
        let blue = Int((b * 255).rounded())
        DispatchQueue.global(qos: .userInitiated).async {
            viewModel.setColor(ip: bulb.ip, kind: bulb.kind, red: red, green: green, blue: blue)
        }
    }

    private func changeBrightness(_ bulb: Bulb, _ percent: Int) {
        DispatchQueue.global(qos: .userInitiated).async {
            viewModel.setBrightness(ip: bulb.ip, kind: bulb.kind, percent: percent)
        }
    }

    private func reconnect(_ bulb: Bulb) {
        viewModel.reconnectBulb(ip: bulb.ip, kind: bulb.kind)
    }

    // MARK: - Drive sync (see DriveSyncService.swift)

    private func commitDriveFileID() {
        DriveSyncService.fileID = DriveSyncService.parseFileID(from: driveFileIDInput)
    }

    private func copyToClipboard(_ text: String) {
        UIPasteboard.general.string = text
    }

    private func encodedPayload(_ payload: SyncPayload) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(payload) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func exportBulbSync() {
        commitDriveFileID()
        isSyncingBulbs = true
        bulbSyncStatus = "Hazırlanıyor..."
        let section = viewModel.buildSyncSection()
        DriveSyncService.download { result in
            let existing = (try? result.get()) ?? SyncPayload()
            var payload = existing
            payload.bulbs = section
            DispatchQueue.main.async {
                isSyncingBulbs = false
                if let text = encodedPayload(payload) {
                    copyToClipboard(text)
                    bulbSyncStatus = "Panoya kopyalandı — Drive dosyasına yapıştır ✅"
                } else {
                    bulbSyncStatus = "Dışa aktarma başarısız ❌"
                }
            }
        }
    }

    private func syncBulbs() {
        commitDriveFileID()
        isSyncingBulbs = true
        bulbSyncStatus = "İndiriliyor..."
        DriveSyncService.download { result in
            DispatchQueue.main.async {
                isSyncingBulbs = false
                switch result {
                case .success(let payload):
                    if let section = payload.bulbs {
                        viewModel.applySync(section)
                        bulbSyncStatus = "Senkronize edildi ✅"
                    } else {
                        bulbSyncStatus = "Drive dosyasında ampul ayarı yok"
                    }
                case .failure:
                    bulbSyncStatus = "Senkronizasyon başarısız ❌ — linki/ID'yi kontrol et"
                }
            }
        }
    }

    private func exportVacuumSync() {
        commitDriveFileID()
        isSyncingVacuum = true
        vacuumSyncStatus = "Hazırlanıyor..."
        let section = vacuumService.buildSyncSection()
        DriveSyncService.download { result in
            let existing = (try? result.get()) ?? SyncPayload()
            var payload = existing
            payload.vacuum = section
            DispatchQueue.main.async {
                isSyncingVacuum = false
                if let text = encodedPayload(payload) {
                    copyToClipboard(text)
                    vacuumSyncStatus = "Panoya kopyalandı — Drive dosyasına yapıştır ✅"
                } else {
                    vacuumSyncStatus = "Dışa aktarma başarısız ❌"
                }
            }
        }
    }

    private func syncVacuumEntries() {
        commitDriveFileID()
        isSyncingVacuum = true
        vacuumSyncStatus = "İndiriliyor..."
        DriveSyncService.download { result in
            DispatchQueue.main.async {
                isSyncingVacuum = false
                switch result {
                case .success(let payload):
                    vacuumService.applySync(payload.vacuum?.vacuums ?? [])
                    vacuumSyncStatus = (payload.vacuum == nil) ? "Drive dosyasında süpürge ayarı yok" : "Senkronize edildi ✅ (mevcut süpürgeler değişmedi)"
                case .failure:
                    vacuumSyncStatus = "Senkronizasyon başarısız ❌ — linki/ID'yi kontrol et"
                }
            }
        }
    }

    var body: some View {
        ZStack {
            LinearGradient(
                gradient: Gradient(colors: [Color.black, Color.blue.opacity(0.7)]),
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack {
                Spacer().frame(height: 20)

                HStack {
                    Text("Wonna Home")
                        .font(.custom("Avenir-Heavy", size: 32))
                        .foregroundColor(.white)

                    Spacer()

                    Button(action: {
                        viewModel.connectBulb()
                    }) {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .font(.system(size: 22, weight: .medium, design: .rounded))
                            .padding(5)
                            .background(Color.white.opacity(0.1))
                            .foregroundColor(.white)
                            .clipShape(Circle())
                            .rotationEffect(.degrees(viewModel.isScanning ? 360 : 0))
                            .animation(viewModel.isScanning ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: viewModel.isScanning)
                    }
                    .buttonStyle(PlainButtonStyle())

                    Button(action: { showingSettings = true }) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 22, weight: .medium, design: .rounded))
                            .padding(5)
                            .background(Color.white.opacity(0.1))
                            .foregroundColor(.white)
                            .clipShape(Circle())
                    }
                    .buttonStyle(PlainButtonStyle())
                }

                HStack(spacing: 4) {
                    ForEach(AppTab.allCases, id: \.self) { tab in
                        Button(action: { selectedTab = tab }) {
                            Text(tab.title)
                                .font(.custom("Avenir-Heavy", size: 14))
                                .foregroundColor(selectedTab == tab ? .black : .white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 34)
                                .background(selectedTab == tab ? Color.white : Color.clear)
                                .cornerRadius(17)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
                .padding(4)
                .background(Color.white.opacity(0.08))
                .cornerRadius(21)
                .padding(.top, 16)

                if selectedTab == .light {
                HStack(spacing: 6) {
                    if !viewModel.statusMessage.isEmpty {
                        Image(systemName: viewModel.bulbs.isEmpty ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(viewModel.bulbs.isEmpty ? .red : .green)
                        Text(viewModel.statusMessage)
                            .font(.custom("Avenir", size: 12))
                            .foregroundColor(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .frame(height: 16)
                .padding(.top, 4)
                .padding(.bottom, 8)

                HStack {
                    Text("Ampuller")
                        .font(.custom("Avenir-Heavy", size: 14))
                        .foregroundColor(.white.opacity(0.8))
                    Spacer()
                    Button(action: { showingAddBulb = true }) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 18))
                            .foregroundColor(.white)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                .padding(.bottom, 12)

                ScrollViewReader { scrollProxy in
                    ScrollView {
                        // Everything lives in this one scroll region (not just the bulb list) so
                        // there's enough slack to actually scroll a focused row above the keyboard —
                        // a small ScrollView boxed in between fixed siblings above/below has nowhere
                        // to grow into when the keyboard eats a third of the screen.
                        if viewModel.bulbs.isEmpty {
                            Text(viewModel.isScanning ? "Scanning for bulbs..." : "No bulbs found")
                                .font(.custom("Avenir", size: 15))
                                .foregroundColor(.white.opacity(0.7))
                                .padding(.top, 60)
                        } else {
                            VStack(spacing: 10) {
                                ForEach(viewModel.bulbs) { bulb in
                                    BulbRow(
                                        bulb: bulb,
                                        onToggle: toggle,
                                        onColorChange: changeColor,
                                        onRename: rename,
                                        onBrightnessChange: changeBrightness,
                                        onReconnect: reconnect,
                                        onColorFieldFocusChange: { focused in
                                            guard focused else { return }
                                            // Wait for the keyboard's own show animation so we scroll to the final, post-keyboard position.
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                                withAnimation { scrollProxy.scrollTo(bulb.ip, anchor: .center) }
                                            }
                                        }
                                    )
                                    .id(bulb.ip)
                                }
                            }

                            HStack(spacing: 12) {
                                Button(action: turnAllOff) {
                                    Text("Tümünü Kapat")
                                        .font(.custom("Avenir-Heavy", size: 14))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 40)
                                        .background(Color.red)
                                        .foregroundColor(.white)
                                        .cornerRadius(20)
                                }
                                .buttonStyle(PlainButtonStyle())

                                Button(action: turnAllOn) {
                                    Text("Tümünü Aç")
                                        .font(.custom("Avenir-Heavy", size: 14))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 40)
                                        .background(Color.green)
                                        .foregroundColor(.white)
                                        .cornerRadius(20)
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                            .padding(.top, 12)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Hızlı Eylemler")
                                    .font(.custom("Avenir-Heavy", size: 14))
                                    .foregroundColor(.white.opacity(0.8))
                                Spacer()
                                Button(action: { editorMode = .new }) {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.system(size: 18))
                                        .foregroundColor(.white)
                                }
                                .buttonStyle(PlainButtonStyle())
                            }

                            if viewModel.quickActions.isEmpty {
                                Text("Henüz hızlı eylem yok. + ile ekle.")
                                    .font(.custom("Avenir", size: 12))
                                    .foregroundColor(.white.opacity(0.5))
                            } else {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 10) {
                                        ForEach(viewModel.quickActions) { action in
                                            QuickActionButton(
                                                action: action,
                                                onRun: { runQuickAction(action) },
                                                onEdit: { editorMode = .edit(action) },
                                                onDelete: { viewModel.deleteQuickAction(id: action.id) }
                                            )
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.top, 18)
                        .padding(.bottom, 20)
                    }
                }
                } else {
                    HStack {
                        Text("Süpürgeler")
                            .font(.custom("Avenir-Heavy", size: 14))
                            .foregroundColor(.white.opacity(0.8))
                        Spacer()
                        Button(action: { showingAddVacuum = true }) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 18))
                                .foregroundColor(.white)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                    .padding(.top, 4)

                    if vacuumService.vacuums.isEmpty {
                        Spacer()
                        Text("Henüz süpürge yok. + ile ekle.")
                            .font(.custom("Avenir", size: 15))
                            .foregroundColor(.white.opacity(0.7))
                        Spacer()
                    } else {
                        ScrollView {
                            VStack(spacing: 14) {
                                VStack(spacing: 10) {
                                    ForEach(vacuumService.vacuums) { vacuum in
                                        VacuumRow(
                                            vacuum: vacuum,
                                            onRefresh: { vacuumService.refreshStatus(vacuum) },
                                            onStart: { vacuumService.startCleaning(vacuum) },
                                            onStop: { vacuumService.stopCleaning(vacuum) },
                                            onHome: { vacuumService.returnHome(vacuum) },
                                            onDelete: { vacuumService.removeVacuum(ip: vacuum.ip) },
                                            onFanSpeedChange: { speed in vacuumService.setFanSpeed(vacuum, speed: speed) },
                                            onWaterLevelChange: { level in vacuumService.setWaterLevel(vacuum, level: level) },
                                            onDirection: { direction in vacuumService.sendDirection(vacuum, direction: direction) }
                                        )
                                    }
                                }

                                if !vacuumService.statusMessage.isEmpty {
                                    Text(vacuumService.statusMessage)
                                        .font(.custom("Avenir", size: 12))
                                        .foregroundColor(.white.opacity(0.7))
                                }
                            }
                            .padding(.top, 10)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .sheet(item: $editorMode) { mode in
            QuickActionEditor(bulbs: viewModel.bulbs, existing: mode.existingAction) { action in
                viewModel.updateQuickAction(action)
            }
        }
        .sheet(isPresented: $showingAddVacuum) {
            VacuumAddForm(isConnecting: vacuumService.isConnecting, statusMessage: vacuumService.statusMessage) { ip, token, name in
                vacuumService.addOrTestVacuum(ip: ip, token: token, name: name)
            }
        }
        .sheet(isPresented: $showingAddBulb) {
            BulbAddForm(isConnecting: viewModel.isAddingManualBulb, statusMessage: viewModel.statusMessage) { ip, kind, name in
                viewModel.addManualBulb(ip: ip, kind: kind, name: name)
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView(
                fileIDInput: $driveFileIDInput,
                isSyncingBulbs: isSyncingBulbs,
                bulbSyncStatus: bulbSyncStatus,
                onExportBulbs: exportBulbSync,
                onSyncBulbs: syncBulbs,
                isSyncingVacuum: isSyncingVacuum,
                vacuumSyncStatus: vacuumSyncStatus,
                onExportVacuum: exportVacuumSync,
                onSyncVacuum: syncVacuumEntries
            )
        }
        .task {
            print("Loading bulbs on view appear")
            viewModel.loadSavedBulbsOrScan()
            driveFileIDInput = DriveSyncService.fileID ?? ""
        }
        .onChange(of: viewModel.statusMessage) {
            guard !viewModel.statusMessage.isEmpty else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                withAnimation {
                    viewModel.statusMessage = ""
                }
            }
        }
    }
}

#Preview {
    ContentView()
}
