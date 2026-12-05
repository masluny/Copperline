import Foundation

enum ModelError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let m) = self { return m }; return nil }
}

/// Runs `body` with access to a file the user picked in Files or opened from another app.
func withAccess<T>(to url: URL, _ body: () throws -> T) rethrows -> T {
    let granted = url.startAccessingSecurityScopedResource()
    defer { if granted { url.stopAccessingSecurityScopedResource() } }
    return try body()
}

/// A cabinet impulse response. The token identifies one loaded file for upload tracking.
struct Impulse: Equatable {
    let name: String
    let rate: Int
    let data: [Float]
    let token = UUID()
    static func == (a: Impulse, b: Impulse) -> Bool { a.token == b.token }

    static func wav(_ url: URL) throws -> Impulse {
        let bytes = try withAccess(to: url) { try Data(contentsOf: url) }
        return try wav(bytes, name: url.lastPathComponent)
    }

    /// Same rules as the Windows importer: PCM 8–32 bit or float 32/64, mono or stereo (summed).
    static func wav(_ file: Data, name: String) throws -> Impulse {
        let bytes = [UInt8](file)
        func u32(_ o: Int) -> UInt32 { UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24 }
        func u16(_ o: Int) -> UInt16 { UInt16(bytes[o]) | UInt16(bytes[o + 1]) << 8 }
        func tag(_ o: Int) -> String { String(decoding: bytes[o..<o + 4], as: UTF8.self) }
        guard bytes.count >= 12, tag(0) == "RIFF" else { throw ModelError.invalid("Choose a RIFF WAV file.") }
        guard tag(8) == "WAVE" else { throw ModelError.invalid("The WAVE header is missing.") }
        var format = 0, channels = 0, rate = 0, align = 0, bits = 0, data = -1, length = 0, pos = 12
        while pos + 8 <= bytes.count {
            let chunk = tag(pos), size = Int(u32(pos + 4)), start = pos + 8
            guard size <= bytes.count - start else { throw ModelError.invalid("The WAV file is incomplete.") }
            if chunk == "fmt " && size >= 16 {
                format = Int(u16(start)); channels = Int(u16(start + 2)); rate = Int(u32(start + 4)); align = Int(u16(start + 12)); bits = Int(u16(start + 14))
                if format == 65534 && size >= 40 {
                    let code = Int(u16(start + 24))
                    let guid: [UInt8] = [0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71]
                    format = Array(bytes[(start + 26)..<(start + 40)]) == guid && (code == 1 || code == 3) ? code : 0
                }
            } else if chunk == "data" && data < 0 { data = start; length = size }
            pos = start + size + (size % 2)
        }
        let valid = (format == 1 && [8, 16, 24, 32].contains(bits)) || (format == 3 && [32, 64].contains(bits))
        guard valid, (1...2).contains(channels), (8000...384000).contains(rate), align == channels * (bits / 8), data >= 0, length >= align else {
            throw ModelError.invalid("Use a mono or stereo WAV, PCM 8–32-bit or float 32/64-bit.")
        }
        let count = min(65536, length / align)
        var samples = [Float](repeating: 0, count: count)
        let width = bits / 8
        for i in 0..<count {
            var sum = 0.0
            for c in 0..<channels {
                let o = data + i * align + c * width
                var v: Double
                switch (format, bits) {
                case (3, 32): v = Double(Float(bitPattern: u32(o)))
                case (3, _): v = Double(bitPattern: UInt64(u32(o)) | UInt64(u32(o + 4)) << 32)
                case (_, 8): v = (Double(bytes[o]) - 128) / 128
                case (_, 16): v = Double(Int16(bitPattern: u16(o))) / 32768
                case (_, 24):
                    var x = Int(bytes[o]) | Int(bytes[o + 1]) << 8 | Int(bytes[o + 2]) << 16
                    if x & 0x800000 != 0 { x -= 0x1000000 }
                    v = Double(x) / 8388608
                default: v = Double(Int32(bitPattern: u32(o))) / 2147483648
                }
                guard v.isFinite, abs(v) <= 8 else { throw ModelError.invalid("The WAV file contains invalid samples.") }
                sum += v
            }
            samples[i] = Float(sum / Double(channels))
        }
        guard samples.contains(where: { abs($0) > 1e-10 }) else { throw ModelError.invalid("The impulse contains only silence.") }
        return Impulse(name: name, rate: rate, data: samples)
    }
}

struct Pedal: Identifiable {
    private static var serial: Int32 = 0
    let id: Int32
    var kind: Int
    var enabled = true
    var values: [Double]
    var ir: Impulse?

    var type: EffectType { Catalog.shared.effects[kind] }

    init(kind: Int, values initial: [Double] = []) {
        Pedal.serial += 1
        id = Pedal.serial
        self.kind = kind
        let dials = Catalog.shared.effects[kind].dials
        values = dials.enumerated().map { i, d in i < initial.count ? d.limit(initial[i]) : d.defaultValue }
    }
    func duplicate() -> Pedal { var p = Pedal(kind: kind, values: values); p.enabled = enabled; p.ir = ir; return p }
}

/// A chain of pedals with a master level, stored as the same .crankup XML as on Windows and macOS.
/// Presets from before the rename (.copper, root element `copperline`) still open.
struct Rig {
    static let limit = 24
    var name: String
    var master: Double = -6
    var pedals: [Pedal] = []

    static func factory(_ index: Int) -> Rig {
        let tone = Catalog.shared.tones[index]
        return Rig(name: tone.name, master: tone.master, pedals: tone.pedals.map { Pedal(kind: $0.kind, values: $0.values) })
    }

    /// The preset as XML, laid out like the files the macOS app writes.
    func xml() -> Data {
        var s = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
        s += "<crankup version=\"1\" name=\"\(XMLItem.escape(name))\" master=\"\(master)\">\n"
        for p in pedals {
            s += "    <pedal kind=\"\(p.kind)\" on=\"\(p.enabled ? "true" : "false")\">\n"
            for v in p.values { s += "        <value>\(v)</value>\n" }
            if let ir = p.ir {
                let data = ir.data.withUnsafeBufferPointer { Data(buffer: $0) }
                s += "        <impulse name=\"\(XMLItem.escape(ir.name))\" rate=\"\(ir.rate)\">\(data.base64EncodedString())</impulse>\n"
            }
            s += "    </pedal>\n"
        }
        s += "</crankup>\n"
        return Data(s.utf8)
    }

    /// Atomic writes suit the app's own folder; files in Files locations are written in place.
    func write(to url: URL, atomically: Bool = true) throws {
        try withAccess(to: url) { try xml().write(to: url, options: atomically ? .atomic : []) }
    }

    static func read(from url: URL) throws -> Rig {
        let data = try withAccess(to: url) { try Data(contentsOf: url) }
        return try read(data)
    }

    static func read(_ data: Data) throws -> Rig {
        guard let root = XMLItem.parse(data), ["crankup", "copperline"].contains(root.name), root["version"] == "1" else {
            throw ModelError.invalid("Unknown preset format.")
        }
        var rig = Rig(name: String((root["name"] ?? "My Preset").trimmingCharacters(in: .whitespaces).prefix(100)),
                      master: Double(root["master"] ?? "-6") ?? .nan)
        guard rig.master.isFinite, (-60...6).contains(rig.master) else { throw ModelError.invalid("Invalid output level.") }
        for e in root.elements("pedal") {
            guard let k = Int(e["kind"] ?? ""), Catalog.shared.effects.indices.contains(k), rig.pedals.count < limit else {
                throw ModelError.invalid("Invalid effect chain.")
            }
            let values = try e.elements("value").map { v -> Double in
                guard let d = Double(v.text.trimmingCharacters(in: .whitespacesAndNewlines)), d.isFinite else { throw ModelError.invalid("Invalid parameter value.") }
                return d
            }
            var p = Pedal(kind: k, values: values)
            p.enabled = (e["on"] ?? "true").lowercased() != "false"
            if let i = e.first("impulse") {
                guard k == 4, let rate = Int(i["rate"] ?? ""), (8000...384000).contains(rate),
                      let data = Data(base64Encoded: i.text.trimmingCharacters(in: .whitespacesAndNewlines)),
                      data.count >= 4, data.count % 4 == 0, data.count <= 65536 * 4 else {
                    throw ModelError.invalid("Invalid impulse in the preset.")
                }
                let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                guard samples.allSatisfy({ $0.isFinite && abs($0) <= 8 }) else { throw ModelError.invalid("Invalid impulse samples.") }
                p.ir = Impulse(name: i["name"] ?? "Custom impulse", rate: rate, data: samples)
            }
            rig.pedals.append(p)
        }
        return rig
    }
}
