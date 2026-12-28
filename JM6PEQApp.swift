import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

enum FilterKind: String, CaseIterable, Codable {
    case peak, lowshelf, highshelf, lowpass, highpass, notch
    var title: String {
        switch self {
        case .peak: "Peak"
        case .lowshelf: "Low shelf"
        case .highshelf: "High shelf"
        case .lowpass: "Low pass"
        case .highpass: "High pass"
        case .notch: "Notch"
        }
    }
    var shelf: Bool { self == .lowshelf || self == .highshelf }
    var hasGain: Bool { self == .peak || shelf }
}

struct Slot: Codable, Equatable, Sendable {
    var format: Int
    var coefficients: [Int32]
    static let flat = Slot(format: 3, coefficients: [4194304, 0, 0, 0, 0])

    func response(at frequency: Double, rate: Double) -> Double {
        guard format == 2 || format == 3, coefficients.count == 5 else { return 0 }
        let scale = format == 3 ? 4194304.0 : 8388608.0
        let p = coefficients.map { Double($0) / scale }
        let w = 2 * Double.pi * frequency / rate
        let nr = p[0] + p[1]*cos(w) + p[2]*cos(2*w)
        let ni = -p[1]*sin(w) - p[2]*sin(2*w)
        let dr = 1 - p[3]*cos(w) - p[4]*cos(2*w)
        let di = p[3]*sin(w) + p[4]*sin(2*w)
        return 10 * log10(max(1e-16, (nr*nr + ni*ni) / max(1e-16, dr*dr + di*di)))
    }
}

struct Band: Identifiable, Codable, Equatable, Sendable {
    var id: Int
    var enabled = false
    var kind = FilterKind.peak
    var frequency: Double
    var gain = 0.0
    var q = 1.0
    // Raw coefficients from an unfamiliar preset are preserved until the user edits the slot.
    var raw: [Slot]?

    func slot(rate: Double, channel: Int = 0) -> Slot? {
        if let raw, raw.count == 2 { return raw[channel] }
        if !enabled { return .flat }
        var words = [UInt32](repeating: 0, count: 5)
        let valid = kind.rawValue.withCString { type in
            words.withUnsafeMutableBufferPointer {
                jm6_peq_coefficients(type, frequency, gain, q, rate, $0.baseAddress)
            }
        }
        guard valid != 0 else { return nil }
        return Slot(format: 3, coefficients: words.map { Int32(bitPattern: $0) })
    }

    static func defaults() -> [Band] {
        [31.0, 63, 125, 250, 500, 1000, 2000, 4000, 8000].enumerated().map {
            Band(id: $0.offset + 1, frequency: $0.element)
        }
    }
}

// Slider mode: nine peaks spread evenly (in octaves) over 31 Hz-16 kHz.
enum SliderLayout {
    static let frequencies: [Double] = [31, 70, 150, 320, 700, 1500, 3400, 7300, 16000]
    static let q = 1.25 // one band spacing, about 1.13 octaves
    static let range = -12.0...12.0

    static func set(_ band: inout Band, gain: Double) {
        band.kind = .peak
        band.frequency = frequencies[band.id-1]
        band.q = q
        band.gain = min(range.upperBound, max(range.lowerBound, (gain*2).rounded()/2))
        band.enabled = band.gain != 0
        band.raw = nil
    }
    static func matches(_ band: Band) -> Bool {
        !band.enabled || (band.raw == nil && band.kind == .peak && band.q == q &&
                          band.frequency == frequencies[band.id-1] && range.contains(band.gain))
    }
    static func peak(_ bands: [Band], rate: Double) -> Double {
        let slots = bands.compactMap { $0.slot(rate: rate) }
        return (0...200).map { i in
            let f = 20 * pow(min(20000, rate/2*0.98)/20, Double(i)/200)
            return slots.reduce(0) { $0 + $1.response(at: f, rate: rate) }
        }.max() ?? 0
    }
    // Run with: "JM6 PEQ" --self-test   (offline, no DAC access)
    static func selfTest() {
        for rate in [44100.0, 48000, 88200, 96000, 176400, 192000, 352800, 384000] {
            for id in 1...9 {
                for gain in [-12.0, -0.5, 0.5, 12] {
                    var band = Band(id: id, frequency: 1)
                    set(&band, gain: gain)
                    guard let slot = band.slot(rate: rate) else { fatalError("band \(id) invalid at \(rate)") }
                    let error = slot.response(at: band.frequency, rate: rate) - gain
                    // 24-bit coefficients cannot resolve 31 Hz accurately above 192 kHz.
                    precondition(abs(error) < 0.75 || (id == 1 && rate > 192000), "band \(id) \(gain) dB at \(rate): off by \(error) dB")
                    precondition(matches(band))
                }
            }
        }
        var band = Band(id: 3, enabled: true, kind: .lowshelf, frequency: 100)
        precondition(!matches(band))
        set(&band, gain: 99); precondition(band.gain == 12 && matches(band))
        set(&band, gain: 0.1); precondition(!band.enabled)
        print("self-test passed")
    }
}

struct Preset: Codable {
    var sampleRate: Double
    var bands: [Band]
}

struct CLIResult: Sendable {
    var success: Bool
    var output: String
}

enum Controller {
    static func run(_ arguments: [String]) -> CLIResult {
        guard let executable = Bundle.main.url(forAuxiliaryExecutable: "jm6-peq") else {
            return CLIResult(success: false, output: "Pengontrol USB tidak ditemukan.")
        }
        let task = Process()
        let pipe = Pipe()
        task.executableURL = executable
        task.arguments = arguments
        task.standardOutput = pipe
        task.standardError = pipe
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            return CLIResult(success: task.terminationStatus == 0,
                             output: String(decoding: data, as: UTF8.self))
        } catch {
            return CLIResult(success: false, output: error.localizedDescription)
        }
    }

    static func slots(_ text: String) -> [[Slot]]? {
        var result = [[Slot?]](repeating: Array(repeating: nil, count: 9), count: 2)
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ")
            guard fields.count == 11, fields[0] == "Channel", fields[2] == "band",
                  fields[4] == "format", let ch = Int(fields[1]), (0...1).contains(ch),
                  let band = Int(fields[3]), (1...9).contains(band),
                  let format = Int(fields[5].dropLast()) else { continue }
            let coeff = fields[6...10].compactMap { Int32($0) }
            if coeff.count == 5 {
                result[ch][band-1] = Slot(format: format, coefficients: coeff)
            }
        }
        guard result.allSatisfy({ $0.allSatisfy { $0 != nil } }) else { return nil }
        return result.map { $0.compactMap { $0 } }
    }
}

@MainActor
final class PEQModel: ObservableObject {
    @Published var bands = Band.defaults()
    @Published var selected = 1
    @Published var rateChoice: Double = 0
    @Published var audio = JM6AudioInfo()
    @Published var busy = false
    @Published var connected = false
    @Published var dirty: Set<Int> = []
    @Published var status = "Membaca konfigurasi DAC…"
    @Published var errorDetail: String?
    @Published var lastLog = ""
    private var saved: Preset?
    private var applying = false
    private var applyAgain = false

    var usesSliderLayout: Bool { bands.allSatisfy(SliderLayout.matches) }

    // Sliders stay movable while an earlier change is being written.
    func slide(_ id: Int, gain: Double) {
        guard !busy || applying, usesSliderLayout else { return }
        var band = bands[id-1]
        SliderLayout.set(&band, gain: gain)
        selected = id
        guard band != bands[id-1] else { return }
        bands[id-1] = band
        dirty.insert(id)
        status = "Lepas slider untuk mengirim ke DAC."
    }

    func commitSlider() {
        if applying { applyAgain = true } else { apply() }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: "lastVerifiedPreset"),
           let preset = try? JSONDecoder().decode(Preset.self, from: data),
           Self.validPreset(preset) { saved = preset }
    }

    var rate: Double { rateChoice == 0 ? (audio.rate ?? 48000) : rateChoice }
    var invalidBands: [Int] { bands.filter { $0.slot(rate: rate) == nil }.map(\.id) }
    var canApply: Bool { connected && !busy && !dirty.isEmpty && invalidBands.isEmpty }
    var rates: [Double] {
        let available = audio.rates.isEmpty ? [44100.0, 48000, 88200, 96000, 176400, 192000, 352800, 384000] : audio.rates
        return Array(Set(available + [rateChoice, audio.rate ?? 48000]).filter { $0 > 0 }).sorted()
    }

    func refreshAudio() {
        let before = rate
        let wasDetected = audio.detected
        audio = JM6AudioInfo.read()
        if wasDetected && !audio.detected && connected {
            connected = false
            status = "DAC terputus. Sambungkan dan klik Read DAC."
        }
        if rate != before { rateChanged() }
    }

    func selectRate(_ value: Double) {
        let before = rate
        rateChoice = value
        if rate != before { rateChanged() }
    }

    private func rateChanged() {
        let affected = bands.filter { $0.enabled && $0.raw == nil }.map(\.id)
        dirty.formUnion(affected)
        if !affected.isEmpty && !busy { status = "Sample rate berubah. Apply untuk menghitung ulang filter." }
    }

    func edit(_ id: Int, _ change: (inout Band) -> Void) {
        guard !busy, let i = bands.firstIndex(where: { $0.id == id }) else { return }
        var band = bands[i]
        let original = band
        band.raw = nil
        change(&band)
        if band.kind.shelf && band.q > 1 { band.q = 1 }
        guard band != original else { return }
        bands[i] = band
        selected = id
        dirty.insert(id)
        status = "Perubahan menunggu Apply."
    }

    func flatAll() {
        guard !busy else { return }
        for i in bands.indices {
            bands[i].enabled = false
            bands[i].raw = nil
        }
        dirty = Set(1...9)
        status = "Semua band disiapkan ke flat. Klik Apply."
    }

    func readDevice() {
        guard !busy else { return }
        refreshAudio()
        busy = true
        status = "Membaca 18 slot stereo…"
        errorDetail = nil
        Task {
            let response = await Task.detached { Controller.run(["read"]) }.value
            busy = false
            lastLog = response.output
            guard response.success, let raw = Controller.slots(response.output) else {
                connected = false
                status = "DAC belum bisa dibaca. Cek koneksi USB."
                errorDetail = response.output
                return
            }
            let defaults = Band.defaults()
            bands = (0..<9).map { i in
                let actual = [raw[0][i], raw[1][i]]
                var band = saved?.bands[i] ?? defaults[i]
                if actual.allSatisfy({ $0 == .flat }) {
                    band.enabled = false; band.raw = nil
                    return band
                }
                if let preset = saved, let expected = band.slot(rate: preset.sampleRate),
                   actual.allSatisfy({ $0 == expected }) && band.raw == nil {
                    return band
                }
                band.enabled = true
                band.raw = actual
                return band
            }
            connected = true
            dirty = Set(bands.filter { band in
                guard band.raw == nil else { return false }
                return band.slot(rate: rate) != raw[0][band.id-1] || band.slot(rate: rate) != raw[1][band.id-1]
            }.map(\.id))
            status = dirty.isEmpty ? "18 slot terverifikasi dari DAC." : "Sample rate berbeda. Apply untuk menyesuaikan."
        }
    }

    func apply() {
        guard canApply else { return }
        let snapshot = bands
        let snapshotRate = rate
        let changed = dirty
        var arguments = ["apply", String(snapshotRate)]
        for b in snapshot where changed.contains(b.id) {
            arguments += [String(b.id), b.enabled ? b.kind.rawValue : "flat",
                          String(b.frequency), String(b.gain), String(b.q)]
        }
        busy = true
        applying = true
        applyAgain = false
        status = "Menulis dan memverifikasi \(changed.count) band stereo…"
        errorDetail = nil
        Task {
            let response = await Task.detached { Controller.run(arguments) }.value
            busy = false
            applying = false
            lastLog = response.output
            if response.success {
                // Bands moved again during the write are still pending.
                dirty.subtract(changed.filter { bands[$0-1] == snapshot[$0-1] })
                if rate != snapshotRate { rateChanged() }
                status = "EQ berhasil diterapkan dan diverifikasi."
                saved = Preset(sampleRate: snapshotRate, bands: snapshot)
                if let data = try? JSONEncoder().encode(saved) {
                    UserDefaults.standard.set(data, forKey: "lastVerifiedPreset")
                }
                if applyAgain { apply() }
            } else {
                connected = false
                status = "Apply gagal. Baca DAC ulang untuk memeriksa pemulihan."
                errorDetail = response.output
            }
        }
    }

    static func validPreset(_ preset: Preset) -> Bool {
        guard preset.bands.count == 9, preset.bands.map(\.id) == Array(1...9),
              preset.sampleRate.isFinite, (8000...384000).contains(preset.sampleRate) else { return false }
        return preset.bands.allSatisfy {
            $0.raw == nil && $0.frequency.isFinite && (10...40000).contains($0.frequency) &&
            $0.gain.isFinite && (-24...12).contains($0.gain) &&
            $0.q.isFinite && (0.01...30).contains($0.q) &&
            (!$0.kind.shelf || $0.q <= 1) && $0.slot(rate: preset.sampleRate) != nil
        }
    }

    func savePreset() {
        let preset = Preset(sampleRate: rate, bands: bands)
        guard Self.validPreset(preset) else {
            status = "Preset berisi filter raw atau nilai tidak valid. Edit band tersebut dahulu."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "JM6 PEQ.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(preset).write(to: url, options: .atomic)
            status = "Preset disimpan."
        } catch { errorDetail = error.localizedDescription; status = "Preset gagal disimpan." }
    }

    func loadPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let preset = try JSONDecoder().decode(Preset.self, from: Data(contentsOf: url))
            guard Self.validPreset(preset) else { status = "Format atau nilai preset tidak valid."; return }
            bands = preset.bands
            dirty = Set(1...9)
            status = "Preset dimuat. Apply pada sample rate yang dipilih."
        } catch { errorDetail = error.localizedDescription; status = "Preset gagal dibaca." }
    }
}

private let mint = Color(red: 0.31, green: 0.91, blue: 0.75)
private let panel = Color(red: 0.075, green: 0.105, blue: 0.13)
private let appBackground = Color(red: 0.045, green: 0.065, blue: 0.085)
private let muted = Color(red: 0.58, green: 0.65, blue: 0.72)
private let palette: [Color] = [Color(red: 0.95,green: 0.46,blue: 0.39), .orange, .yellow, .green, mint, .cyan, .blue, .purple, .pink]
private func rateLabel(_ rate: Double) -> String {
    String(format: "%g kHz", rate / 1000)
}

private func frequencyLabel(_ frequency: Double) -> String {
    frequency >= 1000 ? String(format: "%gk", frequency/1000) : String(format: "%g", frequency)
}

struct EQGraph: View {
    let bands: [Band]
    let rate: Double
    let selected: Int
    let onEdit: (Int, Double, Double) -> Void
    @State private var dragging: Int?

    private let levels = [-24.0, -18, -12, -6, 0, 6, 12, 18, 24]
    private let ticks = [20.0, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000]
    private var maxF: Double { min(20000, rate/2 * 0.98) }

    private func rect(_ size: CGSize) -> CGRect { CGRect(x: 43, y: 12, width: max(1,size.width-61), height: max(1,size.height-38)) }
    private func x(_ f: Double, _ rect: CGRect) -> Double {
        rect.minX + log(max(20,min(maxF,f))/20) / log(maxF/20) * rect.width
    }
    private func y(_ gain: Double, _ rect: CGRect) -> Double {
        rect.minY + (24-max(-24,min(24,gain)))/48 * rect.height
    }
    private func point(_ band: Band, _ rect: CGRect) -> CGPoint {
        CGPoint(x: x(band.frequency,rect), y: y(band.kind.hasGain ? band.gain : 0,rect))
    }

    var body: some View {
        Canvas { context, size in
            let area = rect(size)
            for level in levels {
                let yy = y(level,area)
                var line = Path()
                line.move(to: CGPoint(x: area.minX,y: yy)); line.addLine(to: CGPoint(x: area.maxX,y: yy))
                context.stroke(line, with: .color(.white.opacity(level == 0 ? 0.24 : 0.075)), lineWidth: level == 0 ? 1.2 : 1)
                context.draw(Text(level == 0 ? "0" : String(format: "%+.0f",level)).font(.system(size: 10,design: .monospaced)).foregroundStyle(muted), at: CGPoint(x: area.minX-10,y: yy), anchor: .trailing)
            }
            for f in ticks where f <= maxF {
                let xx = x(f,area)
                var line = Path()
                line.move(to: CGPoint(x: xx,y: area.minY)); line.addLine(to: CGPoint(x: xx,y: area.maxY))
                context.stroke(line, with: .color(.white.opacity(0.075)), lineWidth: 1)
                context.draw(Text(frequencyLabel(f)).font(.system(size: 10,design: .monospaced)).foregroundStyle(muted), at: CGPoint(x: xx,y: area.maxY+15))
            }
            let left = bands.compactMap { $0.slot(rate: rate, channel: 0) }
            let right = bands.compactMap { $0.slot(rate: rate, channel: 1) }
            func curve(_ filters: [Slot]) -> Path {
                var path = Path()
                for i in 0...300 {
                    let factor = Double(i)/300
                    let frequency = 20 * pow(maxF/20,factor)
                    let response = filters.reduce(0.0) { $0 + $1.response(at: frequency,rate: rate) }
                    let p = CGPoint(x: area.minX + area.width*factor,y: y(response,area))
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                return path
            }
            if left.count == 9 && right.count == 9 {
                let combined = curve(left)
                var fill = combined
                fill.addLine(to: CGPoint(x: area.maxX,y: y(0,area)))
                fill.addLine(to: CGPoint(x: area.minX,y: y(0,area)))
                fill.closeSubpath()
                context.fill(fill, with: .color(mint.opacity(0.1)))
                for b in bands where b.enabled && b.raw == nil {
                    if let slot = b.slot(rate: rate) {
                        context.stroke(curve([slot]), with: .color(palette[b.id-1].opacity(0.32)), style: StrokeStyle(lineWidth: 1, dash: [4,4]))
                    }
                }
                if left != right { context.stroke(curve(right),with: .color(.blue.opacity(0.8)),style: StrokeStyle(lineWidth: 1.5,dash: [5,3])) }
                context.stroke(combined,with: .color(mint),style: StrokeStyle(lineWidth: 2.4,lineCap: .round,lineJoin: .round))
            }
            for b in bands where b.enabled && b.raw == nil {
                let pos = point(b,area)
                let r = b.id == selected ? 10.0 : 8.5
                let circle = Path(ellipseIn: CGRect(x: pos.x-r,y: pos.y-r,width: 2*r,height: 2*r))
                context.fill(circle,with: .color(palette[b.id-1]))
                if b.id == selected { context.stroke(circle,with: .color(.white),lineWidth: 1.5) }
                context.draw(Text(String(b.id)).font(.system(size: 10,weight: .bold,design: .monospaced)).foregroundStyle(.black),at: pos)
            }
        }
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            let area = rect(graphSize)
            if dragging == nil {
                let candidates = bands.filter { $0.enabled && $0.raw == nil }
                if let nearest = candidates.min(by: { hypot(point($0,area).x-value.startLocation.x,point($0,area).y-value.startLocation.y) < hypot(point($1,area).x-value.startLocation.x,point($1,area).y-value.startLocation.y) }),
                   hypot(point(nearest,area).x-value.startLocation.x,point(nearest,area).y-value.startLocation.y) < 20 { dragging = nearest.id }
            }
            if let id = dragging {
                let fraction = min(1,max(0,(value.location.x-area.minX)/area.width))
                let f = (20 * pow(maxF/20,fraction)).rounded()
                let gain = min(12,max(-24,((24-(value.location.y-area.minY)/area.height*48)*10).rounded()/10))
                onEdit(id,f,gain)
            }
        }.onEnded { _ in dragging = nil })
        .background(GeometryReader { proxy in
            Color.clear.onAppear { graphSize = proxy.size }.onChange(of: proxy.size) { _, size in graphSize = size }
        })
    }
    @State private var graphSize = CGSize(width: 880,height: 220)
}

struct BandRow: View {
    @ObservedObject var model: PEQModel
    let band: Band
    private var color: Color { palette[band.id-1] }
    private var active: Bool { model.selected == band.id }
    private func binding<T>(_ path: WritableKeyPath<Band,T>) -> Binding<T> {
        Binding(get: { model.bands[band.id-1][keyPath: path] },
                set: { value in model.edit(band.id) { $0[keyPath: path] = value } })
    }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(band.enabled ? color : color.opacity(0.35)).frame(width: 9,height: 9)
                Text(String(format: "%02d", band.id)).font(.system(size: 12,weight: .semibold,design: .monospaced))
                Toggle("",isOn: binding(\.enabled)).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(color)
            }.frame(width: 94,alignment: .leading)
            Picker("",selection: binding(\.kind)) {
                ForEach(FilterKind.allCases,id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden().frame(width: 134)
            TextField("Hz",value: binding(\.frequency),format: .number.precision(.fractionLength(0...1)))
                .frame(width: 96).monospacedDigit()
            TextField("dB",value: binding(\.gain),format: .number.precision(.fractionLength(1...2)))
                .frame(width: 82).monospacedDigit().disabled(!band.kind.hasGain || band.raw != nil)
            TextField("Q",value: binding(\.q),format: .number.precision(.fractionLength(1...3)))
                .frame(width: 82).monospacedDigit()
            if band.raw != nil {
                Text("Raw dari DAC").foregroundStyle(.orange).font(.caption)
            } else if band.slot(rate: model.rate) == nil {
                Text("Nilai invalid").foregroundStyle(.orange).font(.caption)
            } else if model.dirty.contains(band.id) {
                Text("Edited").foregroundStyle(mint).font(.caption)
            } else {
                Text(band.enabled ? "On" : "Flat").foregroundStyle(muted).font(.caption)
            }
            Spacer(minLength: 0)
            Button {
                model.edit(band.id) { $0.enabled = false; $0.gain = 0 }
            } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.borderless).help("Set band ke flat")
        }
        .font(.system(size: 13)).padding(.horizontal,12).padding(.vertical,3)
        .background(active ? .white.opacity(0.055) : .clear)
        .contentShape(Rectangle()).onTapGesture { model.selected = band.id }
        .overlay(alignment: .leading) { if active { Rectangle().fill(color).frame(width: 2) } }
    }
}

struct GainSlider: View {
    @ObservedObject var model: PEQModel
    let id: Int
    @State private var startGain: Double?
    @FocusState private var focused: Bool
    private var band: Band { model.bands[id-1] }
    private var gain: Double { band.enabled ? band.gain : 0 }
    private var color: Color { palette[id-1] }
    private let knob = 18.0

    private func step(_ delta: Double) {
        model.slide(id, gain: gain + delta)
        model.commitSlider()
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(gain == 0 ? "0" : String(format: "%+.1f", gain))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(gain == 0 ? muted : .white)
            GeometryReader { proxy in
                let travel = max(1, proxy.size.height - knob)
                let y = knob/2 + (12-gain)/24*travel
                let zero = proxy.size.height/2
                ZStack {
                    Capsule().fill(.white.opacity(0.1)).frame(width: 5)
                    Rectangle().fill(.white.opacity(0.3)).frame(width: 22, height: 1)
                    Capsule().fill(color).frame(width: 5, height: abs(y-zero))
                        .position(x: proxy.size.width/2, y: (y+zero)/2)
                    RoundedRectangle(cornerRadius: 5).fill(color)
                        .overlay { if focused { RoundedRectangle(cornerRadius: 5).stroke(.white, lineWidth: 2) } }
                        .frame(width: 34, height: knob)
                        .position(x: proxy.size.width/2, y: y)
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { step(-gain) }
                .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                    if startGain == nil { startGain = gain }
                    model.slide(id, gain: startGain! - value.translation.height/travel*24)
                }.onEnded { _ in startGain = nil; model.commitSlider() })
            }
            Text(frequencyLabel(SliderLayout.frequencies[id-1]))
                .font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity)
        .focusable().focused($focused).focusEffectDisabled()
        .onMoveCommand { direction in
            if direction == .up { step(0.5) } else if direction == .down { step(-0.5) }
        }
        .accessibilityElement()
        .accessibilityLabel("\(frequencyLabel(SliderLayout.frequencies[id-1])) hertz")
        .accessibilityValue(String(format: "%.1f desibel", gain))
        .accessibilityAdjustableAction { step($0 == .increment ? 0.5 : -0.5) }
    }
}

struct SliderPanel: View {
    @ObservedObject var model: PEQModel
    var body: some View {
        let peak = SliderLayout.peak(model.bands, rate: model.rate)
        VStack(spacing: 10) {
            HStack {
                Text("Klik dua kali untuk kembali ke 0").foregroundStyle(muted)
                Spacer()
                if peak >= 0.5 {
                    Text(String(format: "Boost tertinggi %+.1f dB. Turunkan volume kalau suara pecah.", peak))
                        .foregroundStyle(.orange)
                }
            }.font(.caption)
            if model.usesSliderLayout {
                HStack(spacing: 4) { ForEach(1...9, id: \.self) { GainSlider(model: model, id: $0) } }
            } else {
                VStack(spacing: 12) {
                    Text("EQ saat ini memakai filter dari mode Advanced, jadi tidak bisa ditampilkan sebagai slider.")
                        .foregroundStyle(muted)
                    Button("Ganti ke slider, mulai dari 0") { model.flatAll(); model.apply() }
                        .disabled(model.busy || !model.connected)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(14).frame(maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
        .background(panel, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct MainView: View {
    @AppStorage("sliderMode") private var sliderMode = true
    @StateObject var model = PEQModel()
    @State private var showLog = false
    let poll = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    private var graphStatus: String {
        let invalid = model.invalidBands
        return invalid.isEmpty ? "Q22 · Stereo · 9 band" : "Periksa band " + invalid.map { String($0) }.joined(separator: ", ")
    }
    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading,spacing: 4) {
                    Text("JM6 PEQ").font(.system(size: 28,weight: .bold)).tracking(-1)
                    HStack(spacing: 6) {
                        Circle().fill(model.connected ? mint : muted).frame(width: 7,height: 7)
                        Text(model.connected ? "JM6PRO_2  ·  Firmware 9.5.2.5" : "JCALLY JM6 Pro 2").font(.system(size: 12,weight: .medium)).foregroundStyle(muted)
                    }
                }
                Spacer()
                Picker("Mode",selection: $sliderMode) {
                    Text("Slider").tag(true)
                    Text("Advanced").tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 170)
                Spacer()
                VStack(alignment: .trailing,spacing: 3) {
                    Text(model.audio.rate.map { rateLabel($0) } ?? "Sample rate belum terdeteksi")
                        .font(.system(size: 16,weight: .semibold,design: .monospaced))
                    Text(model.audio.bits.map { "\($0)-bit PCM  ·  USB Audio" } ?? "Hardware DSP via USB").font(.caption).foregroundStyle(muted)
                        .help(model.audio.format192Bits.isEmpty ? "Format fisik CoreAudio saat ini" : "192 kHz: " + model.audio.format192Bits.map { String($0) }.joined(separator: ", ") + " bit tersedia")
                }
                Button { model.readDevice() } label: { Label("Read DAC",systemImage: "arrow.clockwise") }
                    .disabled(model.busy).padding(.leading,10)
            }
            VStack(alignment: .leading,spacing: 5) {
                HStack {
                    Text("RESPONS FREKUENSI").font(.system(size: 11,weight: .semibold)).tracking(1).foregroundStyle(muted)
                    Spacer()
                    Text("Desain \(rateLabel(model.rate))").font(.caption).foregroundStyle(muted)
                    Picker("Sample rate",selection: Binding(get: {model.rateChoice},set: {model.selectRate($0)})) {
                        Text("Auto").tag(0.0)
                        ForEach(model.rates,id: \.self) { Text(rateLabel($0)).tag($0) }
                    }.labelsHidden().frame(width: 135).disabled(model.busy)
                }
                EQGraph(bands: model.bands,rate: model.rate,selected: model.selected) { id,f,g in
                    model.edit(id) { band in band.frequency = f; if band.kind.hasGain { band.gain = g } }
                }.frame(height: 184).allowsHitTesting(!model.busy && !sliderMode)
                HStack(spacing: 10) {
                    Circle().fill(mint).frame(width: 7,height: 7)
                    Text("Total perkiraan respons").font(.caption).foregroundStyle(muted)
                    Spacer()
                    Text(graphStatus)
                        .font(.caption).foregroundStyle(model.invalidBands.isEmpty ? muted : .orange)
                }
            }
            .padding(12).background(panel,in: RoundedRectangle(cornerRadius: 10))
            if sliderMode { SliderPanel(model: model) } else { VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("BAND").frame(width: 94,alignment: .leading)
                    Text("FILTER").frame(width: 134,alignment: .leading)
                    Text("FREQ (Hz)").frame(width: 96,alignment: .leading)
                    Text("GAIN (dB)").frame(width: 82,alignment: .leading)
                    Text("Q / SLOPE").frame(width: 82,alignment: .leading)
                    Text("STATUS")
                    Spacer()
                }.font(.system(size: 10,weight: .semibold)).tracking(0.7).foregroundStyle(muted).padding(12)
                Divider().opacity(0.5)
                ForEach(model.bands) { band in
                    BandRow(model: model,band: band)
                    if band.id != 9 { Divider().opacity(0.3).padding(.horizontal,12) }
                }
            }.background(panel,in: RoundedRectangle(cornerRadius: 10)).disabled(model.busy) }
            HStack(spacing: 10) {
                Button { model.loadPreset() } label: { Label("Load preset",systemImage: "folder") }.disabled(model.busy)
                Button { model.savePreset() } label: { Label("Save preset",systemImage: "square.and.arrow.down") }.disabled(model.busy)
                Button { model.flatAll(); if sliderMode { model.apply() } } label: { Label("Flat semua",systemImage: "equal") }.disabled(model.busy)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                if !model.dirty.isEmpty { Text("\(model.dirty.count) band diedit").font(.caption).foregroundStyle(muted) }
                Button { model.apply() } label: { Label("Apply ke DAC",systemImage: "checkmark.circle").font(.system(size: 13,weight: .semibold)).padding(.horizontal,9).padding(.vertical,4) }
                    .buttonStyle(.borderedProminent).tint(mint).foregroundStyle(model.canApply ? Color.black : muted).disabled(!model.canApply)
            }
            HStack {
                Text(model.status).font(.caption).foregroundStyle(model.errorDetail != nil ? .orange : muted).lineLimit(2)
                Spacer()
                if model.errorDetail != nil || !model.lastLog.isEmpty {
                    Button("Log") { showLog = true }.buttonStyle(.borderless)
                }
            }
        }
        .padding(18).frame(minWidth: 800,minHeight: 740).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(appBackground).preferredColorScheme(.dark).tint(mint)
        .onAppear { model.readDevice() }
        .onReceive(poll) { _ in if !model.busy { model.refreshAudio() } }
        .sheet(isPresented: $showLog) {
            VStack(alignment: .leading,spacing: 12) {
                HStack { Text("Log DAC").font(.headline); Spacer(); Button("Tutup") { showLog = false } }
                ScrollView { Text(model.errorDetail ?? model.lastLog).font(.system(.caption,design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity,alignment: .leading) }
            }.padding(18).frame(width: 640,height: 400)
        }
    }
}

@main
struct JM6PEQApp: App {
    init() {
        if CommandLine.arguments.contains("--self-test") { SliderLayout.selfTest(); exit(0) }
    }
    var body: some Scene {
        WindowGroup("JM6 PEQ") { MainView() }
            .defaultSize(width: 920,height: 780)
            .windowResizability(.contentMinSize)
    }
}
