import AVFoundation
import Foundation

/// Model checks: catalogue, glyphs, factory tones, .crankup round trip, XML escaping and WAV import.
/// The same checks as the macOS self-test, without the Copperline migration, which iPad never had.
enum SelfTest {
    static func run() -> Bool {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL: \(what)"); failures += 1 } }
        let catalog = Catalog.shared
        check(catalog.effects.count == 17, "17 effects in the catalogue")
        check(Set(catalog.menuOrder) == Set(0..<catalog.effects.count) && catalog.menuOrder.count == catalog.effects.count, "menu lists every effect once")
        for e in catalog.effects {
            check(!Glyph.parse(e.icon).boundingRect.isEmpty, "glyph of \(e.name)")
            check(!e.dials.isEmpty && e.dials.count <= 4, "controls of \(e.name)")
            check(!e.about.isEmpty, "description of \(e.name)")
            for d in e.dials {
                check(d.min < d.max && (d.min...d.max).contains(d.defaultValue) && d.step > 0, "range of \(e.name) / \(d.name)")
                check(abs(d.actual(d.normal(d.defaultValue)) - d.defaultValue) < 1e-6 * max(1, abs(d.defaultValue)), "knob mapping of \(e.name) / \(d.name)")
            }
        }
        check(catalog.effects.first { $0.name == "Noise Gate" }?.about.contains("guitar's") == true, "character references in the catalogue")
        check(catalog.tones.count == 53 && catalog.tones.filter { $0.pedals.isEmpty }.count == 1, "53 factory entries, one empty chain")
        check(Set(catalog.tones.map(\.bank)) == Set(catalog.banks), "every bank is used")
        check(catalog.tones.allSatisfy { !$0.hint.isEmpty || $0.pedals.isEmpty }, "every tone has a playing tip")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crankup-selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for i in catalog.tones.indices {
            let rig = Rig.factory(i)
            for (p, spec) in zip(rig.pedals, catalog.tones[i].pedals) {
                check(p.values.count == catalog.effects[p.kind].dials.count, "\(rig.name): value count")
                check(zip(p.values, spec.values).allSatisfy { abs($0 - $1) < 1e-9 }, "\(rig.name): values inside the control ranges")
            }
            let url = folder.appendingPathComponent("\(i).crankup")
            do {
                try rig.write(to: url)
                let back = try Rig.read(from: url)
                check(back.name == rig.name && back.master == rig.master && back.pedals.count == rig.pedals.count, "\(rig.name): round trip")
                for (a, b) in zip(rig.pedals, back.pedals) { check(a.kind == b.kind && a.values == b.values && a.enabled == b.enabled, "\(rig.name): pedal round trip") }
            } catch { check(false, "\(rig.name): \(error.localizedDescription)") }
        }
        // Names with XML characters survive a round trip.
        let odd = Rig(name: "Tom & \"Jerry\" <Lead> 'live'", master: -7.5, pedals: [Pedal(kind: 2)])
        check((try? Rig.read(odd.xml()))?.name == odd.name, "XML escaping of the preset name")
        // A preset as the macOS app writes it, with XMLDocument's layout.
        let mac = """
        <?xml version="1.0" encoding="utf-8"?>
        <crankup version="1" name="From the Mac" master="-4.5">
            <pedal kind="10" on="false">
                <value>62.0</value>
                <value>45.0</value>
                <value>0.0</value>
                <value>-3.0</value>
            </pedal>
        </crankup>
        """
        if let rig = try? Rig.read(Data(mac.utf8)) {
            check(rig.name == "From the Mac" && rig.master == -4.5 && rig.pedals.count == 1 && !rig.pedals[0].enabled && rig.pedals[0].values == [62, 45, 0, -3], "macOS preset opens")
        } else { check(false, "macOS preset opens") }
        // 24-bit stereo WAV at 96 kHz, as in the Windows model test: (0.5 + 0.25) / 2 and (-1 + -1) / 2.
        var wav = Data("RIFF".utf8); wav.append(contentsOf: le(UInt32(48))); wav.append(contentsOf: Data("WAVEfmt ".utf8))
        wav.append(contentsOf: le(UInt32(16)) + le16(1) + le16(2) + le(UInt32(96000)) + le(UInt32(576000)) + le16(6) + le16(24))
        wav.append(contentsOf: Data("data".utf8)); wav.append(contentsOf: le(UInt32(12)))
        wav.append(contentsOf: [0, 0, 0x40, 0, 0, 0x20, 0, 0, 0x80, 0, 0, 0x80])
        let wavURL = folder.appendingPathComponent("ir.wav")
        try? wav.write(to: wavURL)
        if let ir = try? Impulse.wav(wavURL) {
            check(ir.rate == 96000 && ir.data == [0.375, -1], "stereo PCM24 import")
            var rig = Rig.factory(3)
            if let c = rig.pedals.firstIndex(where: { $0.kind == 4 }) {
                rig.pedals[c].ir = ir; rig.pedals[c].enabled = false
                let url = folder.appendingPathComponent("ir.crankup")
                if (try? rig.write(to: url)) != nil, let back = try? Rig.read(from: url) {
                    check(back.pedals[c].ir?.data == ir.data && back.pedals[c].ir?.rate == 96000 && !back.pedals[c].enabled, "embedded impulse round trip")
                } else { check(false, "embedded impulse round trip") }
            }
        } else { check(false, "stereo PCM24 import") }
        check((try? Rig.read(Data("<crankup version='1' name='x'><pedal kind='123'/></crankup>".utf8))) == nil, "invalid preset rejected")
        check((try? Rig.read(Data("not xml".utf8))) == nil, "non-XML rejected")
        // Presets saved under the old name.
        let tone = Rig.factory(5)
        let legacy = String(decoding: tone.xml(), as: UTF8.self)
            .replacingOccurrences(of: "<crankup", with: "<copperline").replacingOccurrences(of: "</crankup>", with: "</copperline>")
        check((try? Rig.read(Data(legacy.utf8)))?.pedals.count == tone.pedals.count, "Copperline preset opens")
        // Audio settings saved before the hand-picked flag existed still load, and follow the interface.
        let saved = Data(#"{"inputUID":"solo","inputChannel":0,"outputPair":0,"frames":64}"#.utf8)
        if let old = try? JSONDecoder().decode(AudioChoice.self, from: saved) {
            check(old.inputUID == "solo" && old.channelPicked == nil, "audio settings from 1.0 load")
        } else { check(false, "audio settings from 1.0 load") }
        check((try? JSONDecoder().decode(AudioChoice.self, from: Data(#"{"inputUID":"solo","inputChannel":1,"outputPair":0,"speaker":true,"frames":64}"#.utf8))) != nil, "audio settings with the old speaker choice load")
        let solo = AudioPort(id: "solo", name: "Scarlett Solo USB", type: .usbAudio, channels: 2)
        check(Audio.guitarChannel(solo) == 1, "Scarlett Solo guitar on IN 2")
        // Drag and drop on the signal path.
        let studio = Studio(restore: false)
        studio.load(Rig(name: "Order", master: -6, pedals: [Pedal(kind: 0), Pedal(kind: 1), Pedal(kind: 2), Pedal(kind: 3)]))
        let moved = studio.rig.pedals[0].id
        studio.move(id: moved, to: 2)
        check(studio.rig.pedals.map(\.kind) == [1, 2, 0, 3] && studio.selected == 2, "drop moves a module later")
        studio.move(id: studio.rig.pedals[3].id, to: 0)
        check(studio.rig.pedals.map(\.kind) == [3, 1, 2, 0] && studio.selected == 0, "drop moves a module earlier")
        print(failures == 0 ? "iPad model checks passed: \(catalog.effects.count) effects, \(catalog.tones.count) factory entries, preset, XML and WAV round trips." : "\(failures) model check(s) failed.")
        return failures == 0
    }
    /// Silent check of the RemoteIO host, like HostCheck on macOS. No input is opened (so no
    /// microphone prompt) and the output carries digital silence at −60 dB master.
    static func hostCheck() -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
        } catch { print("audio session failed: \(error.localizedDescription)"); return false }
        defer { try? session.setActive(false) }
        // Every effect of 2.0 plus amp and cabinet: worst realistic load.
        var chain: [CrankSpec] = [
            .init(id: 1, kind: 10, enabled: 1, a: 62, b: 45, c: 0, d: -3), .init(id: 2, kind: 11, enabled: 1, a: 18, b: 320, c: 55, d: 35),
            .init(id: 3, kind: 3, enabled: 1, a: 18, b: 5600, c: -12, d: 0), .init(id: 4, kind: 4, enabled: 1, a: 65, b: 9800, c: 0, d: 0),
            .init(id: 5, kind: 12, enabled: 1, a: 0.6, b: 80, c: 35, d: 50), .init(id: 6, kind: 13, enabled: 1, a: 0.25, b: 70, c: 55, d: 50),
            .init(id: 7, kind: 14, enabled: 1, a: 3.2, b: 75, c: 50, d: 0), .init(id: 8, kind: 15, enabled: 1, a: 2.2, b: 35, c: 18, d: 22),
            .init(id: 9, kind: 16, enabled: 1, a: 60, b: 120, c: 4500, d: -6),
        ]
        guard crank_graph(&chain, Int32(chain.count), 0, -60, 0) == 1 else { print("graph rejected: \(String(cString: crank_error()))"); return false }
        var bad: CrankSpec = .init(id: 10, kind: 10, enabled: 1, a: 500, b: 0, c: 0, d: 0)
        guard crank_graph(&bad, 1, 0, -60, 0) == 0 else { print("out-of-range parameter accepted"); return false }
        _ = crank_graph(&chain, Int32(chain.count), 0, -60, 0)
        var failed = false
        for frames in [64, 128, 256] {
            try? session.setPreferredIOBufferDuration(Double(frames) / session.sampleRate)
            guard crank_start(0, 0, Int32(max(1, session.outputNumberOfChannels)), 0, session.sampleRate) == 1 else {
                print("start failed: \(String(cString: crank_error()))"); return false
            }
            Thread.sleep(forTimeInterval: 1.5)
            var m = CrankMetrics(); crank_metrics(&m)
            let expected = 1.5 * m.rate / Double(max(m.frames, 1))
            print(String(format: "requested %3d frames -> %d at %.0f Hz: %d callbacks (expected ~%.0f), peak load %.1f%%, overruns %d",
                         frames, m.frames, m.rate, m.blocks, expected, m.load * 100, m.overruns))
            if m.blocks < Int32(expected * 0.8) || m.running != 1 || m.outputPeak > 0.01 { failed = true }
            crank_stop()
        }
        print(failed ? "HOST CHECK FAILED" : "Host check passed.")
        return !failed
    }

    /// Same text format as ModelTests --export-tones on Windows, read by engine/tests/tone_probe.cpp.
    static func exportTones(to path: String) -> Bool {
        var lines: [String] = []
        for i in Catalog.shared.tones.indices {
            let rig = Rig.factory(i)
            lines.append("\(i) \(rig.master) \(rig.pedals.count)")
            for p in rig.pedals { let v = p.values + [0, 0, 0, 0]; lines.append("\(p.kind) \(v[0]) \(v[1]) \(v[2]) \(v[3])") }
        }
        return (try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)) != nil
    }
    private static func le(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24)] }
    private static func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
}
