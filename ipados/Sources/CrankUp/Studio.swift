import AVFoundation
import CoreTransferable
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Light, dark, or whatever iPadOS uses.
enum Appearance: String, CaseIterable {
    case system, light, dark
    var title: String { self == .system ? "System" : self == .light ? "Light" : "Dark" }
    var symbol: String { self == .system ? "circle.lefthalf.filled" : self == .light ? "sun.max" : "moon" }
}

extension UTType {
    /// .crankup and the older .copper, declared in Info.plist.
    static let crankupPreset = UTType(exportedAs: "io.github.masluny.crankup.preset", conformingTo: .xml)
    /// A module dragged along the signal path.
    static let crankupPedal = UTType(exportedAs: "io.github.masluny.crankup.pedal", conformingTo: .data)
}

/// The payload of a module dragged to a new place on the signal path.
struct PedalDrag: Codable, Transferable {
    let id: Int32
    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: .crankupPedal) }
}

/// A preset on its way to Files.
struct PresetDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.crankupPreset] }
    let data: Data
    init(rig: Rig) { data = rig.xml() }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// What the file importer is choosing.
enum Importing {
    case preset, impulse
    var types: [UTType] { self == .preset ? [.crankupPreset] : [.wav] }
}

/// Everything the window edits: the rig, the selection and the audio engine.
@Observable final class Studio {
    var rig: Rig
    var selected: Int?
    var dirty = false
    var bypass = false
    var notice: String?
    var showSettings = false
    var showPresets = false
    var showImporter = false
    var importing = Importing.preset
    var exportDocument: PresetDocument?
    let audio = Audio()
    var appearance = Studio.savedAppearance() {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance"); Studio.apply(appearance) }
    }

    /// Applies to every window, so sheets, popovers and the Files picker follow too.
    static func apply(_ a: Appearance) {
        let style: UIUserInterfaceStyle = a == .system ? .unspecified : a == .dark ? .dark : .light
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = style }
        }
    }
    static func savedAppearance(_ defaults: UserDefaults = .standard) -> Appearance {
        Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
    }

    var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CrankUp", isDirectory: true)
    }
    var factoryIndex: Int? { Catalog.shared.tones.firstIndex { $0.name == rig.name } }
    var current: Pedal? { selected.flatMap { rig.pedals.indices.contains($0) ? rig.pedals[$0] : nil } }

    init(restore: Bool = true) {
        rig = Rig.factory(0)
        guard restore else { selected = rig.pedals.count > 1 ? 1 : 0; return }
        if let saved = try? Rig.read(from: folder.appendingPathComponent("session.crankup")) { rig = saved }
        if let data = try? Data(contentsOf: folder.appendingPathComponent("audio.json")),
           let choice = try? JSONDecoder().decode(AudioChoice.self, from: data) { audio.choice = choice }
        selected = rig.pedals.isEmpty ? nil : min(1, rig.pedals.count - 1)
        audio.refreshDevices()
        audio.publish(rig: rig, bypass: bypass)
    }

    func persist() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? rig.write(to: folder.appendingPathComponent("session.crankup"))
        if let data = try? JSONEncoder().encode(audio.choice) { try? data.write(to: folder.appendingPathComponent("audio.json")) }
    }

    // MARK: Editing. Every change goes straight to the engine.
    func changed() { dirty = true; publish() }
    func publish() { audio.publish(rig: rig, bypass: bypass) }

    func set(_ index: Int, dial: Int, to value: Double) {
        guard rig.pedals.indices.contains(index) else { return }
        let d = rig.pedals[index].type.dials[dial]
        let v = d.snap(value)
        guard rig.pedals[index].values[dial] != v else { return }
        rig.pedals[index].values[dial] = v
        changed()
    }
    func toggle(_ index: Int) { guard rig.pedals.indices.contains(index) else { return }; rig.pedals[index].enabled.toggle(); changed() }
    func add(kind: Int) {
        guard rig.pedals.count < Rig.limit else { return }
        let at = (selected ?? rig.pedals.count - 1) + 1
        rig.pedals.insert(Pedal(kind: kind), at: min(at, rig.pedals.count))
        selected = min(at, rig.pedals.count - 1)
        changed()
    }
    func duplicate() {
        guard let i = selected, rig.pedals.count < Rig.limit else { return }
        rig.pedals.insert(rig.pedals[i].duplicate(), at: i + 1); selected = i + 1; changed()
    }
    func remove() {
        guard let i = selected else { return }
        rig.pedals.remove(at: i)
        selected = rig.pedals.isEmpty ? nil : min(i, rig.pedals.count - 1)
        changed()
    }
    func move(_ step: Int) {
        guard let i = selected, rig.pedals.indices.contains(i + step) else { return }
        rig.pedals.swapAt(i, i + step); selected = i + step; changed()
    }
    /// Drag and drop on the signal path: the module takes the place of the one it was dropped on.
    func move(id: Int32, to target: Int) {
        guard let from = rig.pedals.firstIndex(where: { $0.id == id }), from != target, rig.pedals.indices.contains(target) else { return }
        rig.pedals.insert(rig.pedals.remove(at: from), at: target)
        selected = target
        changed()
    }
    func setMaster(_ db: Double) { rig.master = min(6, max(-60, (db * 2).rounded() / 2)); changed() }
    func toggleBypass() { bypass.toggle(); publish() }

    func load(_ next: Rig) {
        rig = next; dirty = false; bypass = false
        selected = rig.pedals.isEmpty ? nil : 0
        publish()
    }

    // MARK: Files. Presets and impulses come from and go to the Files app.
    func openPreset() { importing = .preset; showImporter = true }
    func savePreset() { exportDocument = PresetDocument(rig: rig) }
    func loadImpulse() {
        guard let i = selected, rig.pedals.indices.contains(i), rig.pedals[i].kind == 4 else { return }
        importing = .impulse; showImporter = true
    }
    func clearImpulse() { guard let i = selected, rig.pedals.indices.contains(i) else { return }; rig.pedals[i].ir = nil; changed() }

    func open(_ url: URL) {
        do { load(try Rig.read(from: url)) } catch { notice = error.localizedDescription }
    }
    func imported(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error): report(error)
        case .success(let url):
            switch importing {
            case .preset: open(url)
            case .impulse:
                guard let i = selected, rig.pedals.indices.contains(i), rig.pedals[i].kind == 4 else { return }
                do { rig.pedals[i].ir = try Impulse.wav(url); changed() } catch { notice = error.localizedDescription }
            }
        }
    }
    func exported(_ result: Result<URL, Error>) {
        exportDocument = nil
        switch result {
        case .failure(let error): report(error)
        case .success(let url):
            dirty = false
            // The preset takes the name chosen in Files, as with the save panel on macOS.
            let name = url.deletingPathExtension().lastPathComponent
            guard !name.isEmpty, name != rig.name else { return }
            let old = rig.name
            rig.name = name
            do { try rig.write(to: url, atomically: false) } catch { rig.name = old }
        }
    }
    private func report(_ error: Error) {
        if (error as? CocoaError)?.code == .userCancelled { return }
        notice = error.localizedDescription
    }

    /// Starts or stops monitoring. Input needs the microphone permission first.
    func toggleMonitor() {
        if audio.running { audio.stop(); return }
        switch AVAudioApplication.shared.recordPermission {
        case .granted: audio.start(rig: rig, bypass: bypass)
        case .undetermined:
            AVAudioApplication.requestRecordPermission { granted in
                DispatchQueue.main.async {
                    if granted { self.audio.start(rig: self.rig, bypass: self.bypass) } else { self.notice = Studio.denied }
                }
            }
        default: notice = Studio.denied
        }
    }
    static let denied = "CrankUp has no access to audio input. Allow it in Settings → Apps → CrankUp → Microphone."
}
