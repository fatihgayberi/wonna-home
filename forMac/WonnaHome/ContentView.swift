import SwiftUI
import AppKit
import AVFoundation
import Charts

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
        let nsColor = NSColor(self).usingColorSpace(.sRGB) ?? NSColor(self)
        let r = Int((nsColor.redComponent * 255).rounded())
        let g = Int((nsColor.greenComponent * 255).rounded())
        let b = Int((nsColor.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

struct HexColorField: View {
    @Binding var color: Color
    @State private var text: String = ""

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
            .onAppear { text = color.toHex() }
            .onChange(of: color) { _, newColor in
                text = newColor.toHex()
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
            .help("Bağlanmayı yeniden dene")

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
            HexColorField(color: $selectedColor)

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
    @State private var perBulbBrightness: [String: Double]

    init(bulbs: [Bulb], existing: QuickAction? = nil, onSave: @escaping (QuickAction) -> Void) {
        self.bulbs = bulbs
        self.existing = existing
        self.onSave = onSave

        var ips = Set<String>()
        var onStates: [String: Bool] = [:]
        var colors: [String: Color] = [:]
        var brightnesses: [String: Double] = [:]
        for setting in existing?.settings ?? [] {
            ips.insert(setting.ip)
            onStates[setting.ip] = setting.turnsOn
            colors[setting.ip] = Color(red: Double(setting.red) / 255, green: Double(setting.green) / 255, blue: Double(setting.blue) / 255)
            brightnesses[setting.ip] = Double(setting.brightness)
        }
        _name = State(initialValue: existing?.name ?? "")
        _includedIPs = State(initialValue: ips)
        _perBulbOn = State(initialValue: onStates)
        _perBulbColor = State(initialValue: colors)
        _perBulbBrightness = State(initialValue: brightnesses)
    }

    private func includedBinding(_ bulb: Bulb) -> Binding<Bool> {
        Binding(
            get: { includedIPs.contains(bulb.ip) },
            set: { isIncluded in
                if isIncluded {
                    includedIPs.insert(bulb.ip)
                    if perBulbOn[bulb.ip] == nil { perBulbOn[bulb.ip] = true }
                    if perBulbColor[bulb.ip] == nil { perBulbColor[bulb.ip] = bulb.color }
                    if perBulbBrightness[bulb.ip] == nil { perBulbBrightness[bulb.ip] = Double(bulb.brightness) }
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

    private func brightnessBinding(_ bulb: Bulb) -> Binding<Double> {
        Binding(
            get: { perBulbBrightness[bulb.ip] ?? 100 },
            set: { perBulbBrightness[bulb.ip] = $0 }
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

                                if perBulbOn[bulb.ip] ?? true {
                                    HStack(spacing: 8) {
                                        Image(systemName: "sun.max.fill")
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)

                                        Slider(value: brightnessBinding(bulb), in: 1...100, step: 1)

                                        Text("\(Int(perBulbBrightness[bulb.ip] ?? 100))%")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(.secondary)
                                            .frame(width: 34, alignment: .trailing)
                                    }
                                    .padding(.leading, 18)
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
                        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
                        let kind = bulbs.first(where: { $0.ip == ip })?.kind ?? .wiz
                        return BulbSetting(
                            ip: ip,
                            kind: kind,
                            turnsOn: turnsOn,
                            red: Int((nsColor.redComponent * 255).rounded()),
                            green: Int((nsColor.greenComponent * 255).rounded()),
                            blue: Int((nsColor.blueComponent * 255).rounded()),
                            brightness: Int(perBulbBrightness[ip] ?? 100)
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
        .frame(width: 340)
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

struct ScaleRow: View {
    let scale: ScaleDevice
    let weeklyMeasurements: [ScaleMeasurement]
    let weeklyStats: ScaleWeeklyStats?
    let onDelete: () -> Void

    private var lastUpdateText: String {
        guard let date = scale.lastUpdate else { return "Henüz ölçüm yok" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(scale.name)
                        .font(.custom("Avenir-Heavy", size: 15))
                        .foregroundColor(.white)
                    Text("\(scale.mac) · \(lastUpdateText)")
                        .font(.custom("Avenir", size: 12))
                        .foregroundColor(.white.opacity(0.6))
                }
                Spacer()
                Circle()
                    .fill(scale.isOnline ? Color.green : Color.gray)
                    .frame(width: 10, height: 10)
            }

            HStack(spacing: 16) {
                VStack(spacing: 2) {
                    Text(scale.weightKg.map { String(format: "%.1f", $0) } ?? "—")
                        .font(.custom("Avenir-Heavy", size: 24))
                        .foregroundColor(.white)
                    Text("kg")
                        .font(.custom("Avenir", size: 11))
                        .foregroundColor(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: 2) {
                    Text(scale.heartRateBpm.map { "\($0)" } ?? "—")
                        .font(.custom("Avenir-Heavy", size: 24))
                        .foregroundColor(.white)
                    Text("bpm")
                        .font(.custom("Avenir", size: 11))
                        .foregroundColor(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: 2) {
                    Text(scale.impedanceOhm.map { String(format: "%.0f", $0) } ?? "—")
                        .font(.custom("Avenir-Heavy", size: 24))
                        .foregroundColor(.white)
                    Text("Ω")
                        .font(.custom("Avenir", size: 11))
                        .foregroundColor(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.05))
            .cornerRadius(10)

            if let stats = weeklyStats {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 4) {
                        Text("Haftalık Trend")
                            .font(.custom("Avenir-Heavy", size: 12))
                            .foregroundColor(.white.opacity(0.7))
                        Spacer()
                        if let delta = stats.deltaFromPrevious {
                            Text((delta >= 0 ? "▲ " : "▼ ") + String(format: "%.1f kg", abs(delta)))
                                .font(.custom("Avenir-Heavy", size: 11))
                                .foregroundColor(delta > 0 ? .orange : (delta < 0 ? .green : .white.opacity(0.5)))
                        }
                    }

                    WeightTrendChart(measurements: weeklyMeasurements)
                        .frame(height: 90)

                    HStack {
                        statLabel("Ort.", String(format: "%.1f kg", stats.average))
                        Spacer()
                        statLabel("Min", String(format: "%.1f kg", stats.minimum))
                        Spacer()
                        statLabel("Maks", String(format: "%.1f kg", stats.maximum))
                        Spacer()
                        statLabel("Ölçüm", "\(stats.count)")
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.08))
        .cornerRadius(14)
        .contextMenu {
            Button("Sil", role: .destructive, action: onDelete)
        }
    }

    private func statLabel(_ title: String, _ value: String) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.custom("Avenir-Heavy", size: 12))
                .foregroundColor(.white.opacity(0.85))
            Text(title)
                .font(.custom("Avenir", size: 9))
                .foregroundColor(.white.opacity(0.45))
        }
    }
}

// Single-series weight trend — no legend needed (the section title above already
// names it). Thin 2pt rounded line, ≥8pt point markers, a subtle area fill fading to
// the surface, recessive axes. One hue throughout; color never carries a second
// meaning here so no categorical/CVD concerns apply.
struct WeightTrendChart: View {
    let measurements: [ScaleMeasurement]
    private let lineColor = Color(red: 0.40, green: 0.78, blue: 0.98)

    @State private var hovered: ScaleMeasurement?
    // Trackpad pinch narrows/widens the visible kg span (sensitivity); scroll wheel pans it up/down.
    @State private var yZoomScale: CGFloat = 1.0
    @State private var zoomGestureBase: CGFloat = 1.0
    @State private var yPanOffset: Double = 0

    private let minZoom: CGFloat = 0.12
    private let maxZoom: CGFloat = 2.5

    private var dataRange: (min: Double, max: Double)? {
        guard !measurements.isEmpty else { return nil }
        let values = measurements.map(\.weightKg)
        return (values.min()!, values.max()!)
    }

    private var baseCenter: Double {
        guard let range = dataRange else { return 0 }
        return (range.min + range.max) / 2
    }

    // Half the default auto-scaled span, with headroom for point markers.
    private var baseHalfSpan: Double {
        guard let range = dataRange else { return 1 }
        return max((range.max - range.min) / 2, 0.3) * 1.4
    }

    private var yDomain: ClosedRange<Double> {
        guard dataRange != nil else { return 0...1 }
        let halfSpan = baseHalfSpan * Double(yZoomScale)
        let center = baseCenter + yPanOffset
        return (center - halfSpan)...(center + halfSpan)
    }

    var body: some View {
        Chart(measurements) { entry in
            AreaMark(
                x: .value("Tarih", entry.date),
                y: .value("Kilo", entry.weightKg)
            )
            .foregroundStyle(
                LinearGradient(
                    colors: [lineColor.opacity(0.28), lineColor.opacity(0)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .interpolationMethod(.monotone)

            LineMark(
                x: .value("Tarih", entry.date),
                y: .value("Kilo", entry.weightKg)
            )
            .foregroundStyle(lineColor)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .interpolationMethod(.monotone)

            PointMark(
                x: .value("Tarih", entry.date),
                y: .value("Kilo", entry.weightKg)
            )
            .foregroundStyle(lineColor)
            .symbolSize(hovered?.id == entry.id ? 70 : 28)

            if let hovered, hovered.id == entry.id {
                RuleMark(x: .value("Tarih", hovered.date))
                    .foregroundStyle(Color.white.opacity(0.25))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .annotation(position: .top, alignment: .center, spacing: 6) {
                        hoverTooltip(hovered)
                    }
            }
        }
        .chartYScale(domain: yDomain)
        .chartYAxis {
            AxisMarks(position: .trailing) { _ in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                AxisValueLabel().foregroundStyle(Color.white.opacity(0.4)).font(.system(size: 9))
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.narrow)).foregroundStyle(Color.white.opacity(0.4)).font(.system(size: 9))
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                ZStack {
                    ScrollWheelCatcher { deltaY in pan(by: deltaY) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Rectangle()
                        .fill(Color.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                hovered = nearestMeasurement(atX: location.x, proxy: proxy, geometry: geometry)
                            case .ended:
                                hovered = nil
                            }
                        }
                        .simultaneousGesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    yZoomScale = clampZoom(zoomGestureBase / value)
                                }
                                .onEnded { _ in
                                    zoomGestureBase = yZoomScale
                                }
                        )
                        .simultaneousGesture(
                            TapGesture(count: 2).onEnded {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    yZoomScale = 1.0
                                    zoomGestureBase = 1.0
                                    yPanOffset = 0
                                }
                            }
                        )
                }
            }
        }
    }

    private func clampZoom(_ value: CGFloat) -> CGFloat {
        min(max(value, minZoom), maxZoom)
    }

    private func pan(by deltaY: CGFloat) {
        let sensitivity = baseHalfSpan * Double(yZoomScale) * 0.02
        yPanOffset += Double(deltaY) * sensitivity
        let maxOffset = baseHalfSpan * 3
        yPanOffset = min(max(yPanOffset, -maxOffset), maxOffset)
    }

    private func nearestMeasurement(atX x: CGFloat, proxy: ChartProxy, geometry: GeometryProxy) -> ScaleMeasurement? {
        guard !measurements.isEmpty, let plotFrame = proxy.plotFrame else { return nil }
        let originX = geometry[plotFrame].origin.x
        guard let date: Date = proxy.value(atX: x - originX) else { return nil }
        return measurements.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    @ViewBuilder
    private func hoverTooltip(_ entry: ScaleMeasurement) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(entry.date, format: .dateTime.day().month(.abbreviated).hour().minute())
                .font(.custom("Avenir-Heavy", size: 10))
                .foregroundColor(.white.opacity(0.55))
            Text(String(format: "%.1f kg", entry.weightKg))
                .font(.custom("Avenir-Heavy", size: 13))
                .foregroundColor(.white)
            HStack(spacing: 8) {
                if let hr = entry.heartRateBpm {
                    Text("♥︎ \(hr) bpm")
                        .font(.custom("Avenir", size: 10))
                        .foregroundColor(.white.opacity(0.7))
                }
                if let imp = entry.impedanceOhm {
                    Text(String(format: "%.0f Ω", imp))
                        .font(.custom("Avenir", size: 10))
                        .foregroundColor(.white.opacity(0.7))
                }
            }
        }
        .padding(8)
        .background(Color.black.opacity(0.85))
        .cornerRadius(8)
        .fixedSize()
    }
}

// Bridges raw trackpad/mouse scroll-wheel events into SwiftUI, since Charts has no
// native scroll hook. Only vertical delta is used, to pan WeightTrendChart's Y range.
private struct ScrollWheelCatcher: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = CatchingView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? CatchingView)?.onScroll = onScroll
    }

    final class CatchingView: NSView {
        var onScroll: ((CGFloat) -> Void)?

        override func scrollWheel(with event: NSEvent) {
            onScroll?(event.scrollingDeltaY)
        }
    }
}

struct ScaleAddForm: View {
    let onSubmit: (String, String, String) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""
    @State private var mac: String = ""
    @State private var beaconKey: String = ""
    @State private var errorMessage: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Tartı Ekle")
                .font(.custom("Avenir-Heavy", size: 18))

            Text("MAC ve beacon key, Xiaomi Cloud Tokens Extractor aracının çıktısındaki \"BLE KEY\" satırından alınır — bkz. VACUUM_SETUP.md.")
                .font(.custom("Avenir", size: 11))
                .foregroundColor(.secondary)

            TextField("İsim (ör. Tartı)", text: $name)
                .textFieldStyle(.roundedBorder)

            TextField("MAC adresi (ör. F8:83:06:4C:D8:87)", text: $mac)
                .textFieldStyle(.roundedBorder)

            SecureField("Beacon Key (32 haneli hex)", text: $beaconKey)
                .textFieldStyle(.roundedBorder)

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.custom("Avenir", size: 12))
                    .foregroundColor(.red)
            }

            HStack {
                Spacer()
                Button("İptal") { dismiss() }
                Button("Ekle") {
                    if onSubmit(mac, beaconKey, name) {
                        dismiss()
                    } else {
                        errorMessage = "MAC (AA:BB:CC:DD:EE:FF) ya da beacon key (32 haneli hex) geçersiz."
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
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

            SecureField("Token (32 haneli hex)", text: $token)
                .textFieldStyle(.roundedBorder)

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
        .frame(width: 320)
    }
}

// Lets the user pick which Wiz bulbs react to system audio and start/stop the
// capture (see MusicSyncService.swift) — Wiz-only for now, since Yeelight's
// per-command TCP connect/close doesn't suit ~10 updates/sec.
struct MusicSyncCard: View {
    let wizBulbs: [Bulb]
    @ObservedObject var service: MusicSyncService

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("🎵 Müzik Senkronu")
                    .font(.custom("Avenir-Heavy", size: 14))
                    .foregroundColor(.white.opacity(0.8))
                Spacer()
                Button(action: { service.isRunning ? service.stop() : service.start() }) {
                    Text(service.isRunning ? "Durdur" : "Başlat")
                        .font(.custom("Avenir-Heavy", size: 12))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(service.isRunning ? Color.red : Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(14)
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(wizBulbs.isEmpty)
            }

            if wizBulbs.isEmpty {
                Text("Müzik senkronu sadece Wiz ampullerde çalışıyor — henüz Wiz ampulü yok.")
                    .font(.custom("Avenir", size: 11))
                    .foregroundColor(.white.opacity(0.5))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(wizBulbs) { bulb in
                            let isSelected = service.selectedIPs.contains(bulb.ip)
                            Button(action: { service.toggleSelection(ip: bulb.ip) }) {
                                Text(bulb.name.isEmpty ? bulb.ip : bulb.name)
                                    .font(.custom("Avenir-Heavy", size: 11))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(isSelected ? Color.white.opacity(0.9) : Color.white.opacity(0.1))
                                    .foregroundColor(isSelected ? .black : .white)
                                    .cornerRadius(12)
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    }
                }

                HStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.5))
                    Slider(value: $service.sensitivity, in: 0.3...3.0, step: 0.1)
                    Text(String(format: "%.1fx", service.sensitivity))
                        .font(.custom("Avenir", size: 11))
                        .foregroundColor(.white.opacity(0.6))
                        .frame(width: 34, alignment: .trailing)
                }
            }

            if !service.statusMessage.isEmpty {
                Text(service.statusMessage)
                    .font(.custom("Avenir", size: 11))
                    .foregroundColor(.white.opacity(0.6))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.08))
        .cornerRadius(14)
    }
}

enum AppTab: CaseIterable {
    case light
    case vacuum
    case scale

    var title: String {
        switch self {
        case .light: return "Light"
        case .vacuum: return "Vacuum"
        case .scale: return "Scale"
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
        }
        .padding(20)
        .frame(width: 360)
    }
}

struct ContentView: View {
    @Environment(\.colorScheme) var colorScheme
    @StateObject private var viewModel: BulbService
    @StateObject private var soundPlayer = SoundPlayer()
    @StateObject private var vacuumService = VacuumService()
    @StateObject private var gameControllerService = GameControllerService()
    @StateObject private var scaleService = ScaleService()
    @StateObject private var musicSyncService = MusicSyncService()
    @State private var editorMode: QuickActionEditorMode?
    @State private var selectedTab: AppTab = .light
    @State private var showingAddVacuum = false
    @State private var showingAddScale = false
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
        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
        let red = Int((nsColor.redComponent * 255).rounded())
        let green = Int((nsColor.greenComponent * 255).rounded())
        let blue = Int((nsColor.blueComponent * 255).rounded())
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
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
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
                Spacer().frame(height: 40)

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
                .padding(.bottom, 20)

                if viewModel.bulbs.isEmpty {
                    Spacer()
                    Text(viewModel.isScanning ? "Scanning for bulbs..." : "No bulbs found")
                        .font(.custom("Avenir", size: 15))
                        .foregroundColor(.white.opacity(0.7))
                    Spacer()
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(viewModel.bulbs) { bulb in
                                BulbRow(bulb: bulb, onToggle: toggle, onColorChange: changeColor, onRename: rename, onBrightnessChange: changeBrightness, onReconnect: reconnect)
                            }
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

                MusicSyncCard(wizBulbs: viewModel.bulbs.filter { $0.kind == .wiz }, service: musicSyncService)
                    .padding(.top, 14)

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
                } else if selectedTab == .vacuum {
                    HStack {
                        Text("Süpürgeler")
                            .font(.custom("Avenir-Heavy", size: 14))
                            .foregroundColor(.white.opacity(0.8))
                        Spacer()
                        if gameControllerService.isConnected {
                            Label(gameControllerService.controllerName, systemImage: "gamecontroller.fill")
                                .font(.custom("Avenir", size: 11))
                                .foregroundColor(.green)
                        }
                        Button(action: { showingAddVacuum = true }) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 18))
                                .foregroundColor(.white)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                    .padding(.top, 4)
                    .onAppear {
                        gameControllerService.onDirection = { direction in
                            guard let vacuum = vacuumService.vacuums.first else { return }
                            vacuumService.sendDirection(vacuum, direction: direction)
                        }
                    }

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
                } else {
                    HStack {
                        Text("Tartılar")
                            .font(.custom("Avenir-Heavy", size: 14))
                            .foregroundColor(.white.opacity(0.8))
                        Spacer()
                        Button(action: { showingAddScale = true }) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 18))
                                .foregroundColor(.white)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                    .padding(.top, 4)

                    if scaleService.scales.isEmpty {
                        Spacer()
                        Text("Henüz tartı yok. + ile ekle.")
                            .font(.custom("Avenir", size: 15))
                            .foregroundColor(.white.opacity(0.7))
                        Spacer()
                    } else {
                        ScrollView {
                            VStack(spacing: 14) {
                                VStack(spacing: 10) {
                                    ForEach(scaleService.scales) { scale in
                                        ScaleRow(
                                            scale: scale,
                                            weeklyMeasurements: scaleService.weeklyMeasurements(for: scale.mac),
                                            weeklyStats: scaleService.weeklyStats(for: scale.mac),
                                            onDelete: { scaleService.removeScale(mac: scale.mac) }
                                        )
                                    }
                                }

                                if !scaleService.statusMessage.isEmpty {
                                    Text(scaleService.statusMessage)
                                        .font(.custom("Avenir", size: 12))
                                        .foregroundColor(.white.opacity(0.7))
                                }
                            }
                            .padding(.top, 10)
                        }
                    }
                }
            }
            .padding(.horizontal, 30)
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
        .sheet(isPresented: $showingAddScale) {
            ScaleAddForm { mac, beaconKey, name in
                scaleService.addScale(mac: mac, beaconKey: beaconKey, name: name)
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
