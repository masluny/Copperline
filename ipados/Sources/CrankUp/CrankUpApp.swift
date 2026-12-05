import SwiftUI
import UIKit

@main
struct CrankUpApp: App {
    @State private var studio: Studio
    @Environment(\.scenePhase) private var phase

    init() {
        // Tooling, run with: xcrun simctl launch --console-pty booted io.github.masluny.crankup --selftest
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--selftest") { exit(SelfTest.run() ? 0 : 1) }
        if args.contains("--hostcheck") { exit(SelfTest.hostCheck() ? 0 : 1) }
        if let i = args.firstIndex(of: "--export-tones"), i + 1 < args.count { exit(SelfTest.exportTones(to: args[i + 1]) ? 0 : 1) }
        if let i = args.firstIndex(of: "--snapshot") {
            let folder = i + 1 < args.count ? URL(fileURLWithPath: args[i + 1])
                : FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Snapshots")
            exit(Snapshot.run(into: folder) ? 0 : 1)
        }
        _studio = State(initialValue: Studio())
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(studio)
                .onOpenURL { studio.open($0) }
        }
        .onChange(of: phase) { _, now in if now != .active { studio.persist() } }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Presets…") { studio.showPresets = true }
                Button("Open Preset…") { studio.openPreset() }.keyboardShortcut("o")
                Button("Save Preset…") { studio.savePreset() }.keyboardShortcut("s")
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { studio.showSettings = true }.keyboardShortcut(",")
            }
            CommandMenu("Monitoring") {
                Button(studio.audio.running ? "Stop Monitoring" : "Start Monitoring") { studio.toggleMonitor() }.keyboardShortcut("r")
                Button(studio.bypass ? "Turn Bypass Off" : "Bypass") { studio.toggleBypass() }.keyboardShortcut("b")
            }
        }
    }
}

/// Off-screen renders of the main screens at iPad sizes, for review and documentation.
@MainActor enum Snapshot {
    static func run(into folder: URL) -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var ok = true
        func shot<V: View>(_ name: String, _ view: V, _ width: CGFloat, _ height: CGFloat, dark: Bool = false) {
            let themed = view.environment(\.colorScheme, dark ? .dark : .light)
            ok = render(themed, size: CGSize(width: width, height: height), to: folder.appendingPathComponent("\(name).png")) && ok
        }
        let main = Studio(restore: false)
        let thrash = Studio(restore: false)
        if let t = Catalog.shared.tones.firstIndex(where: { $0.name == "Thrash Rhythm" }) { thrash.load(Rig.factory(t)); thrash.selected = 1 }
        let cabinet = Studio(restore: false)
        if let t = Catalog.shared.tones.firstIndex(where: { $0.name == "Machine Downpick" }) {
            cabinet.load(Rig.factory(t))
            cabinet.selected = cabinet.rig.pedals.firstIndex { $0.kind == 4 }
        }
        let empty = Studio(restore: false)
        empty.load(Rig(name: "Empty Chain", master: -6, pedals: []))

        // 13-inch iPad Pro: 1376 x 1032 points in landscape. 11-inch: 1210 x 834. mini: 1133 x 744.
        shot("ipad-13-landscape", ContentView().environment(main), 1376, 1032)
        shot("ipad-13-landscape-dark", ContentView().environment(thrash), 1376, 1032, dark: true)
        shot("ipad-13-portrait", ContentView().environment(thrash), 1032, 1376)
        shot("ipad-11-landscape", ContentView().environment(cabinet), 1210, 810)
        shot("ipad-11-portrait", ContentView().environment(cabinet), 834, 1186)
        shot("ipad-mini-portrait-dark", ContentView().environment(main), 744, 1109, dark: true)
        shot("ipad-split-half", ContentView().environment(thrash), 600, 1032)
        shot("ipad-slide-over", ContentView().environment(cabinet), 375, 1032)
        shot("ipad-empty", ContentView().environment(empty), 834, 1186)
        shot("presets", PresetBrowser(initialBank: "Thrash").environment(thrash), 700, 860)
        shot("presets-narrow", PresetBrowser(initialBank: "Thrash").environment(thrash), 420, 860)

        // Example ports, so documentation images never show the machine's own hardware.
        main.audio.inputs = [
            AudioPort(id: "demo.solo", name: "Scarlett Solo USB", type: .usbAudio, channels: 2),
            AudioPort(id: "demo.mic", name: "iPad Microphone", type: .builtInMic, channels: 1),
        ]
        main.audio.outputs = [AudioPort(id: "demo.solo.out", name: "Scarlett Solo USB", type: .usbAudio, channels: 2)]
        main.audio.choice = AudioChoice(inputUID: "demo.solo", inputChannel: 1, outputPair: 0, frames: 64)
        shot("settings", SettingsSheet().environment(main), 560, 800)
        shot("settings-dark", SettingsSheet().environment(main), 560, 800, dark: true)
        shot("picker", EffectPicker { _ in }, 330, 860)
        print(ok ? "Snapshots written to \(folder.path)" : "Snapshot failed")
        return ok
    }

    static func render<V: View>(_ view: V, size: CGSize, to url: URL) -> Bool {
        let renderer = ImageRenderer(content: view.environment(\.snapshot, true).frame(width: size.width, height: size.height))
        renderer.scale = 2
        guard let png = renderer.uiImage?.pngData() else { return false }
        return (try? png.write(to: url)) != nil
    }
}
