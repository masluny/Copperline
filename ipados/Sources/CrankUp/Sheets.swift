import AVKit
import SwiftUI

/// Rows for choosing from a list, drawn with the app's own shapes.
struct ChoiceRow<Content: View>: View {
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Circle().strokeBorder(selected ? Palette.accent : Palette.ink3, lineWidth: selected ? 5 : 1.5).frame(width: 16, height: 16)
                content()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? Palette.raised : hover ? Palette.well : .clear))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? Palette.ink : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct Chips: View {
    let options: [String]
    let selected: Int
    let pick: (Int) -> Void
    @Environment(\.snapshot) private var snapshot
    var body: some View {
        if snapshot { row.fixedSize().frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).clipped() } else {
            ScrollView(.horizontal, showsIndicators: false) { row }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }
    private var row: some View {
        HStack(spacing: 6) {
            ForEach(options.indices, id: \.self) { i in
                Button(options[i]) { pick(i) }
                    .font(.mono(12.5, .semibold))
                    .foregroundStyle(i == selected ? Palette.onInk : Palette.ink)
                    .padding(.horizontal, 14).frame(height: 34)
                    .background(Capsule().fill(i == selected ? Palette.ink : Palette.surface))
                    .overlay(Capsule().strokeBorder(i == selected ? Palette.ink : Palette.line, lineWidth: 1))
                    .contentShape(Capsule())
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(i == selected ? .isSelected : [])
            }
        }
    }
}

struct SheetFrame<Body: View, Footer: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: () -> Body
    @ViewBuilder let footer: () -> Footer
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Caps(subtitle)
                Text(title).font(.ui(28, .semibold)).tracking(-0.4)
            }
            .padding(.horizontal, 24).padding(.top, 26).padding(.bottom, 18)
            content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            HStack(spacing: 10) { footer() }
                .padding(.horizontal, 24).frame(height: 72)
                .background(Palette.surface)
                .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        }
        .background(Palette.paper)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
    }
}

struct PresetBrowser: View {
    @Environment(Studio.self) private var studio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.snapshot) private var snapshot
    var initialBank: String? = nil
    @State private var bank = 0
    @State private var tone: Int?
    @State private var choosingFile = false

    var body: some View {
        let catalog = Catalog.shared
        SheetFrame(title: "Presets", subtitle: "\(catalog.tones.filter { !$0.pedals.isEmpty }.count) tones in \(catalog.banks.count - 1) banks") {
            GeometryReader { geo in
                if geo.size.width >= 600 {
                    HStack(alignment: .top, spacing: 16) {
                        bankList.frame(width: 220)
                        scroll(tones)
                    }
                    .padding(.horizontal, 20)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Chips(options: catalog.banks, selected: bank) { pickBank($0) }.padding(.horizontal, 20)
                        scroll(tones).padding(.horizontal, 20)
                    }
                }
            }
        } footer: {
            Button("Open File…") { choosingFile = true }.buttonStyle(Pill(kind: .quiet))
            Spacer()
            Button("Cancel") { dismiss() }.buttonStyle(Pill(kind: .plain)).keyboardShortcut(.cancelAction)
            Button("Load Preset") { choose() }.buttonStyle(Pill(kind: .ink)).keyboardShortcut(.defaultAction).disabled(tone == nil)
        }
        .onAppear {
            if let name = initialBank, let b = catalog.banks.firstIndex(of: name) { bank = b; tone = catalog.tones(in: name).first }
            else if let current = studio.factoryIndex, let b = catalog.banks.firstIndex(of: catalog.tones[current].bank) { bank = b; tone = current }
            else { tone = catalog.tones(in: catalog.banks[0]).first }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.crankupPreset]) { result in
            switch result {
            case .success(let url): studio.open(url); dismiss()
            case .failure(let error): if (error as? CocoaError)?.code != .userCancelled { studio.notice = error.localizedDescription; dismiss() }
            }
        }
    }

    private func pickBank(_ b: Int) { bank = b; tone = Catalog.shared.tones(in: Catalog.shared.banks[b]).first }

    @ViewBuilder private func scroll<V: View>(_ content: V) -> some View {
        if snapshot { content } else { ScrollView { content } }
    }

    private var bankList: some View {
        let catalog = Catalog.shared
        return scroll(VStack(alignment: .leading, spacing: 2) {
            ForEach(catalog.banks.indices, id: \.self) { b in
                Button { pickBank(b) } label: {
                    HStack {
                        Text(catalog.banks[b]).font(.ui(14, b == bank ? .semibold : .regular))
                        Spacer()
                        Text("\(catalog.tones(in: catalog.banks[b]).count)").font(.mono(11.5)).foregroundStyle(Palette.accent)
                    }
                    .padding(.horizontal, 12).frame(height: 40)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(b == bank ? Palette.raised : .clear))
                    .overlay(alignment: .leading) { if b == bank { Rectangle().fill(Palette.accent).frame(width: 3, height: 18) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(b == bank ? .isSelected : [])
            }
        })
    }

    private var tones: some View {
        let catalog = Catalog.shared
        return VStack(spacing: 8) {
            ForEach(catalog.tones(in: catalog.banks[bank]), id: \.self) { t in
                let item = catalog.tones[t]
                Button { tone = t } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.name).font(.ui(15.5, .semibold))
                        Text(item.hint).font(.ui(13)).foregroundStyle(Palette.ink2).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 4) {
                            ForEach(Array(item.pedals.enumerated()), id: \.offset) { _, p in
                                Swatch(type: catalog.effects[p.kind], size: 20)
                            }
                        }
                        .padding(.top, 2)
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(t == tone ? Palette.raised : Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(t == tone ? Palette.ink : Palette.line, lineWidth: t == tone ? 1.5 : 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture(count: 2).onEnded { tone = t; choose() })
                .accessibilityAddTraits(t == tone ? .isSelected : [])
                .accessibilityAction(named: "Load Preset") { tone = t; choose() }
            }
        }
        .padding(.bottom, 12)
    }

    private func choose() {
        guard let t = tone else { return }
        studio.load(Rig.factory(t))
        dismiss()
    }
}

/// The AirPlay and Bluetooth route button of iPadOS.
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = UIColor(Palette.ink)
        view.activeTintColor = UIColor(Palette.accent)
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

/// Audio input, output and appearance. Appearance applies at once; Apply confirms the audio choice.
/// iPadOS decides the output route, so outputs are shown, not chosen.
struct SettingsSheet: View {
    @Environment(Studio.self) private var studio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.snapshot) private var snapshot
    @State private var choice = AudioChoice()

    var body: some View {
        let audio = studio.audio
        let input = audio.inputs.first { $0.id == choice.inputUID }
        SheetFrame(title: "Settings", subtitle: "CrankUp") {
            let body = VStack(alignment: .leading, spacing: 22) {
                section("Appearance") { AppearancePicker() }
                Rectangle().fill(Palette.line).frame(height: 1)
                section("Guitar input") {
                    if audio.inputs.isEmpty {
                        note("No audio input. Connect an audio interface or a guitar adapter.")
                    }
                    if !snapshot && AVAudioApplication.shared.recordPermission == .denied {
                        note("iPadOS shows the inputs of your interface only once CrankUp may use audio input. Allow it in Settings → Apps → CrankUp → Microphone.")
                    }
                    ForEach(audio.inputs) { port in
                        ChoiceRow(selected: port.id == choice.inputUID, action: {
                            choice.inputUID = port.id
                            choice.channelPicked = nil
                            choice.inputChannel = Audio.guitarChannel(audio.inspect(port.id) ?? port)
                        }) { device(port, noun: "input") }
                        // Channel choice sits right under the selected device.
                        if port.id == choice.inputUID, port.channels > 1 {
                            Chips(options: (1...min(port.channels, 16)).map { "IN \($0)" }, selected: choice.inputChannel) {
                                choice.inputChannel = $0
                                choice.channelPicked = true
                            }
                            .padding(.leading, 42).padding(.vertical, 4)
                        }
                    }
                }
                section("Output") {
                    ForEach(audio.outputs) { port in
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.accent).frame(width: 16)
                            device(port, noun: "output")
                        }
                        .padding(.horizontal, 14).frame(minHeight: 48)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.raised))
                        if port.channels > 2 {
                            Chips(options: stride(from: 0, to: min(port.channels, 16) - 1, by: 2).map { "\($0 + 1)/\($0 + 2)" }, selected: choice.outputPair) { choice.outputPair = $0 }
                                .padding(.leading, 42).padding(.vertical, 4)
                        }
                        // iPadOS gives the whole output to an interface with outputs; an app cannot move it
                        // to the iPad speaker while the interface's input is in use.
                        if [.usbAudio, .lineOut].contains(port.type) {
                            note("While \(port.name) is connected, iPadOS plays through it, not the iPad speaker. Plug headphones or powered speakers into its outputs.")
                                .padding(.leading, 42).padding(.vertical, 4)
                        }
                    }
                    HStack(spacing: 12) {
                        Group {
                            if snapshot { Image(systemName: "airplayaudio").font(.system(size: 17)) } else { RoutePicker() }
                        }
                        .frame(width: 40, height: 40)
                        note("Sound goes to the interface or headphones you connect. The route button lists AirPlay and Bluetooth.")
                    }
                    .padding(.top, 4)
                }
                section("Buffer") {
                    HStack(spacing: 10) {
                        Chips(options: Audio.bufferSizes.map { "\($0)" }, selected: Audio.bufferSizes.firstIndex(of: choice.frames) ?? 2) { choice.frames = Audio.bufferSizes[$0] }
                            .fixedSize(horizontal: true, vertical: false)
                        InfoButton(text: advice(input: input, outputs: audio.outputs), help: "Latency tips")
                    }
                    if audio.running {
                        Text(String(format: "Now %.1f kHz · %d samples · %.1f ms round trip", audio.rate / 1000, audio.frames, audio.latencyMs))
                            .font(.mono(12)).foregroundStyle(Palette.accent).padding(.top, 6)
                    }
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 20)
            if snapshot { body } else { ScrollView { body } }
        } footer: {
            Button("Refresh") { audio.refreshDevices(); if audio.inputs.first(where: { $0.id == choice.inputUID }) == nil { choice = audio.choice } }
                .buttonStyle(Pill(kind: .quiet))
            Spacer()
            Button("Cancel") { dismiss() }.buttonStyle(Pill(kind: .plain)).keyboardShortcut(.cancelAction)
            Button("Apply") { apply() }.buttonStyle(Pill(kind: .ink)).keyboardShortcut(.defaultAction)
        }
        .onAppear {
            guard !snapshot else { choice = audio.choice; return }
            audio.refreshDevices()
            choice = audio.choice
            // The channels of an interface are visible only with audio input allowed, so ask here.
            if AVAudioApplication.shared.recordPermission == .undetermined {
                AVAudioApplication.requestRecordPermission { granted in
                    DispatchQueue.main.async {
                        guard granted else { return }
                        audio.refreshDevices()
                        choice = audio.choice
                    }
                }
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) { Caps(title).padding(.bottom, 4); content() }
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.ui(13)).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
    }
    private func device(_ port: AudioPort, noun: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: port.symbol).font(.system(size: 14)).foregroundStyle(Palette.ink2).frame(width: 20)
            Text(port.name).font(.ui(14, .medium)).lineLimit(1)
            Spacer(minLength: 8)
            Text("\(port.channels) \(noun)\(port.channels == 1 ? "" : "s")").font(.mono(11.5)).foregroundStyle(Palette.accent)
        }
        .frame(maxWidth: .infinity)
    }
    private func advice(input: AudioPort?, outputs: [AudioPort]) -> String {
        if outputs.contains(where: \.isWireless) {
            return "Bluetooth and AirPlay add a delay you can hear while playing. Use wired headphones or the headphone output of your interface."
        }
        guard let input else { return "Connect an audio interface or a guitar adapter for the guitar input." }
        if input.type == .builtInMic {
            return "The built-in microphone hears the room, not your pickups. For an electric guitar, connect an audio interface or a guitar adapter and listen on headphones."
        }
        if outputs.contains(where: { $0.type == input.type }) {
            return "Input and output on one interface give the shortest path. Start at 32 or 64 samples and go higher if you hear crackles. Turn off Direct Monitor on the interface to hear only the processed guitar."
        }
        return "Smaller buffers lower the delay; larger ones stop crackles. iPadOS rounds the buffer to what the hardware supports, and Settings shows the size it chose while monitoring."
    }
    private func apply() {
        let audio = studio.audio
        let restart = audio.running
        audio.choice = choice
        studio.persist()
        dismiss()
        if restart { audio.start(rig: studio.rig, bypass: studio.bypass) }
    }
}

/// Effects grouped in signal-chain order.
struct EffectPicker: View {
    let pick: (Int) -> Void
    @Environment(\.snapshot) private var snapshot
    var body: some View {
        let catalog = Catalog.shared
        let list = VStack(alignment: .leading, spacing: 2) {
            Caps("Add effect").padding(.horizontal, 10).padding(.bottom, 6)
            ForEach(catalog.menuOrder, id: \.self) { k in
                let type = catalog.effects[k]
                Button { pick(k) } label: {
                    HStack(spacing: 12) {
                        Swatch(type: type, size: 26)
                        Text(type.name).font(.ui(15, .medium))
                        Spacer(minLength: 24)
                        Text(type.group.uppercased()).font(.mono(10.5)).foregroundStyle(Palette.accent)
                    }
                    .padding(.horizontal, 10).frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(HoverRow())
            }
        }
        .padding(12)
        Group { if snapshot { list } else { ScrollView { list } } }
            .frame(width: 330)
            .frame(height: snapshot ? nil : 620)
            .background(Palette.paper)
            .foregroundStyle(Palette.ink)
            .presentationBackground(Palette.paper)
    }
}

struct HoverRow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { RowBody(configuration: configuration) }
    private struct RowBody: View {
        let configuration: ButtonStyle.Configuration
        @State private var hover = false
        var body: some View {
            configuration.label.foregroundStyle(Palette.ink)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hover || configuration.isPressed ? Palette.well : .clear))
                .onHover { hover = $0 }
        }
    }
}
