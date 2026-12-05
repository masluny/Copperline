import SwiftUI

/// Width classes of the window. Regular is the macOS layout (iPad landscape, 13-inch portrait),
/// medium stacks the module editor (11-inch and mini portrait, two-thirds Split View),
/// compact stacks the header and bottom bar too (half and one-third Split View, Slide Over).
enum Fit {
    case compact, medium, regular
    init(width: CGFloat) { self = width >= 960 ? .regular : width >= 640 ? .medium : .compact }
    var margin: CGFloat { self == .compact ? 16 : 28 }
}
private struct FitKey: EnvironmentKey { static let defaultValue = Fit.regular }
extension EnvironmentValues { var fit: Fit { get { self[FitKey.self] } set { self[FitKey.self] = newValue } } }

struct ContentView: View {
    @Environment(Studio.self) private var studio
    @Environment(\.snapshot) private var snapshot

    var body: some View {
        @Bindable var studio = studio
        GeometryReader { geo in
            let fit = Fit(width: geo.size.width)
            VStack(spacing: 0) {
                TopBar()
                workspace(fit, scrolls: fit == .compact || geo.size.height < 700)
                BottomBar()
            }
            .environment(\.fit, fit)
            // On its own view: a file importer and exporter on one view block each other.
            .fileExporter(isPresented: Binding(get: { studio.exportDocument != nil }, set: { if !$0 { studio.exportDocument = nil } }),
                          document: studio.exportDocument, contentType: .crankupPreset, defaultFilename: studio.rig.name) { studio.exported($0) }
        }
        .background(Palette.paper.ignoresSafeArea())
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .onAppear { if !snapshot { Studio.apply(studio.appearance) } }
        .sheet(isPresented: $studio.showPresets) { PresetBrowser().environment(studio).sheetSizing(.page) }
        .sheet(isPresented: $studio.showSettings) { SettingsSheet().environment(studio).sheetSizing(.form) }
        .fileImporter(isPresented: $studio.showImporter, allowedContentTypes: studio.importing.types) { studio.imported($0) }
    }

    @ViewBuilder private func workspace(_ fit: Fit, scrolls: Bool) -> some View {
        let content = VStack(alignment: .leading, spacing: fit == .compact ? 14 : 18) {
            PresetHeader()
            SignalPath()
            if let message = studio.notice ?? studio.audio.problem { Notice(text: message) }
            ModuleEditor()
        }
        .padding(.horizontal, fit.margin).padding(.top, fit == .compact ? 14 : 20).padding(.bottom, fit == .compact ? 14 : 18)
        if scrolls {
            // The editor fills the window when everything fits; otherwise the page scrolls.
            ViewThatFits(in: .vertical) {
                content.frame(maxHeight: .infinity, alignment: .top)
                if snapshot {
                    // Off screen: the top of the scrolled content, as the window first shows it.
                    content.fixedSize(horizontal: false, vertical: true).frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
                } else {
                    ScrollView { content }.scrollBounceBehavior(.basedOnSize)
                }
            }
        } else {
            content.frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

struct TopBar: View {
    @Environment(Studio.self) private var studio
    @Environment(\.fit) private var fit
    var body: some View {
        let running = studio.audio.running
        HStack(spacing: 10) {
            LogoMark().frame(width: 28, height: 19)
            Text("CrankUp").font(.ui(17, .semibold)).tracking(-0.2)
            Spacer()
            Button { studio.showSettings = true } label: {
                if fit == .compact { Image(systemName: "gearshape") } else { Label("Settings", systemImage: "gearshape") }
            }
            .buttonStyle(Pill(kind: .plain)).help("Audio devices and appearance (⌘,)").accessibilityLabel("Settings")
            Button { studio.toggleMonitor() } label: {
                HStack(spacing: 8) {
                    Circle().fill(running ? Palette.onAccent : Palette.accent).frame(width: 8, height: 8)
                    Text(running ? "Monitoring" : fit == .compact ? "Start" : "Start Monitoring")
                }
                .frame(minWidth: fit == .compact ? 0 : 150)
            }
            .buttonStyle(Pill(kind: running ? .primary : .ink))
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(running ? "Stop monitoring" : "Start monitoring")
        }
        .padding(.horizontal, fit.margin)
        .frame(height: 58)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}

/// System, light or dark appearance as three segments; it applies at once.
struct AppearancePicker: View {
    @Environment(Studio.self) private var studio
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Appearance.allCases, id: \.self) { mode in
                Option(mode: mode, selected: studio.appearance == mode) { studio.appearance = mode }
            }
        }
        .padding(3)
        .background(Capsule().fill(Palette.surface))
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
        .fixedSize()
    }
    private struct Option: View {
        let mode: Appearance
        let selected: Bool
        let action: () -> Void
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 7) {
                    Image(systemName: mode.symbol).font(.system(size: 13, weight: .medium))
                    Text(mode.title).font(.ui(14, .semibold))
                }
                .foregroundStyle(selected ? Palette.ink : Palette.ink2)
                .padding(.horizontal, 16).frame(height: 36)
                .background(Capsule().fill(selected ? Palette.well : hover ? Palette.well.opacity(0.5) : .clear))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .accessibilityLabel("\(mode.title) appearance")
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

/// Presets, Open and Save as one segmented control; icons alone when the window is narrow.
struct FileControls: View {
    @Environment(Studio.self) private var studio
    var body: some View {
        ViewThatFits(in: .horizontal) { bar(labels: true); bar(labels: false) }
    }
    private func bar(labels: Bool) -> some View {
        HStack(spacing: 0) {
            Segment(title: "Presets", icon: "square.grid.2x2", label: labels) { studio.showPresets = true }
            Rectangle().fill(Palette.line).frame(width: 1, height: 20)
            Segment(title: "Open", icon: "folder", label: labels) { studio.openPreset() }
            Rectangle().fill(Palette.line).frame(width: 1, height: 20)
            Segment(title: "Save", icon: "square.and.arrow.down", label: labels) { studio.savePreset() }
        }
        .background(Capsule().fill(Palette.surface))
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
        .clipShape(Capsule())
        .fixedSize()
    }
    private struct Segment: View {
        let title: String, icon: String
        let label: Bool
        let action: () -> Void
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 7) {
                    Image(systemName: icon).font(.system(size: 13, weight: .medium))
                    if label { Text(title).font(.ui(14, .semibold)) }
                }
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, label ? 16 : 14).frame(height: 40)
                .background(hover ? Palette.well : .clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .accessibilityLabel(title)
        }
    }
}

struct PresetHeader: View {
    @Environment(Studio.self) private var studio
    @Environment(\.fit) private var fit
    var body: some View {
        if fit == .compact {
            VStack(alignment: .leading, spacing: 12) { title; FileControls() }
        } else {
            HStack(alignment: .center, spacing: 10) { title; Spacer(minLength: 20); FileControls() }
        }
    }
    private var title: some View {
        HStack(spacing: 10) {
            Text(studio.rig.name).font(.ui(fit == .compact ? 28 : 34, .semibold)).tracking(-0.6).lineLimit(1).truncationMode(.tail)
            if studio.dirty {
                Circle().fill(Palette.accent).frame(width: 8, height: 8).padding(.top, 4).accessibilityLabel("Unsaved changes")
            }
        }
    }
}

/// The chain as a signal path: IN, modules left to right, OUT.
/// Touch and hold a module for its menu, or drag it onto another module to move it there.
struct SignalPath: View {
    @Environment(Studio.self) private var studio
    @Environment(\.snapshot) private var snapshot
    @Environment(\.fit) private var fit
    @State private var picking = false
    @State private var target: Int32?

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if snapshot { strip.fixedSize().frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).clipped() } else {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) { strip }
                            .onChange(of: studio.selected) { _, index in
                                guard let index, studio.rig.pedals.indices.contains(index) else { return }
                                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(studio.rig.pedals[index].id) }
                            }
                    }
                }
            }
            Rectangle().fill(Palette.line).frame(height: 1)
            toolbar
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private var strip: some View {
        HStack(spacing: 16) {
            Terminal(text: "IN")
            ForEach(Array(studio.rig.pedals.enumerated()), id: \.element.id) { index, pedal in
                ModuleTile(pedal: pedal, index: index, selected: studio.selected == index, target: target == pedal.id) { studio.toggle(index) }
                    .onTapGesture { studio.selected = index }
                    .contextMenu { menu(index, pedal) }
                    .draggable(PedalDrag(id: pedal.id)) { Swatch(type: pedal.type, size: 48) }
                    .dropDestination(for: PedalDrag.self) { items, _ in
                        guard let item = items.first else { return false }
                        studio.move(id: item.id, to: index)
                        return true
                    } isTargeted: { over in
                        if over { target = pedal.id } else if target == pedal.id { target = nil }
                    }
            }
            Button { picking = true } label: {
                VStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 19, weight: .medium))
                    Text("Add Effect").font(.ui(13, .semibold))
                }
                .foregroundStyle(Palette.ink2)
                .frame(width: 104, height: 116)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.paper))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.ink3, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(studio.rig.pedals.count >= Rig.limit)
            .popover(isPresented: $picking, arrowEdge: .top) { EffectPicker { studio.add(kind: $0); picking = false } }
            Terminal(text: "OUT")
        }
        .padding(.horizontal, fit == .compact ? 14 : 20).padding(.vertical, 18)
        .background(alignment: .leading) {
            // The cable: one ink line from input to output through every module.
            Rectangle().fill(Palette.ink).frame(height: 2).padding(.horizontal, 36)
        }
    }

    @ViewBuilder private func menu(_ index: Int, _ pedal: Pedal) -> some View {
        let count = studio.rig.pedals.count
        Button(pedal.enabled ? "Bypass" : "Turn On", systemImage: "power") { studio.toggle(index) }
        Button("Move Earlier", systemImage: "arrow.left") { studio.selected = index; studio.move(-1) }.disabled(index == 0)
        Button("Move Later", systemImage: "arrow.right") { studio.selected = index; studio.move(1) }.disabled(index + 1 >= count)
        Button("Duplicate", systemImage: "plus.square.on.square") { studio.selected = index; studio.duplicate() }.disabled(count >= Rig.limit)
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive) { studio.selected = index; studio.remove() }
    }

    private var toolbar: some View {
        let i = studio.selected
        let count = studio.rig.pedals.count
        let narrow = fit == .compact
        return HStack(spacing: 6) {
            if !narrow {
                Text("Touch and hold a module for more, or drag it to move it.").font(.ui(12.5)).foregroundStyle(Palette.ink3).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { studio.move(-1) } label: { Image(systemName: "arrow.left") }.buttonStyle(Pill(kind: .quiet, compact: true))
                .disabled(i == nil || i == 0).accessibilityLabel("Move earlier")
            Button { studio.move(1) } label: { Image(systemName: "arrow.right") }.buttonStyle(Pill(kind: .quiet, compact: true))
                .disabled(i == nil || i! + 1 >= count).accessibilityLabel("Move later")
            Button { studio.duplicate() } label: { if narrow { Image(systemName: "plus.square.on.square") } else { Text("Duplicate") } }
                .buttonStyle(Pill(kind: .quiet, compact: true))
                .disabled(i == nil || count >= Rig.limit).accessibilityLabel("Duplicate")
            Button { studio.remove() } label: { if narrow { Image(systemName: "trash") } else { Text("Remove") } }
                .buttonStyle(Pill(kind: .quiet, compact: true)).disabled(i == nil)
                .keyboardShortcut(.delete, modifiers: []).accessibilityLabel("Remove")
        }
        .padding(.horizontal, narrow ? 12 : 20).frame(height: 50)
    }
}

struct Terminal: View {
    let text: String
    var body: some View {
        Text(text).font(.mono(10, .bold)).foregroundStyle(Palette.surface)
            .frame(width: 36, height: 36).background(Circle().fill(Palette.ink))
            .accessibilityLabel(text == "IN" ? "Guitar input" : "Output")
    }
}

struct ModuleTile: View {
    let pedal: Pedal
    let index: Int
    let selected: Bool
    var target = false
    let toggle: () -> Void
    var body: some View {
        let type = pedal.type
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Swatch(type: type, size: 32).opacity(pedal.enabled ? 1 : 0.45)
                Spacer()
                PowerButton(on: pedal.enabled, action: toggle)
                    .accessibilityLabel("\(type.name) \(pedal.enabled ? "on" : "bypassed")")
            }
            Spacer(minLength: 6)
            Group {
                Text(type.name).font(.ui(14, .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                // Position and group share one size, weight and baseline.
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "%02d", index + 1))
                    Text(type.group.uppercased()).lineLimit(1)
                }
                .font(.mono(11, .semibold)).foregroundStyle(Palette.accent)
                .padding(.top, 4)
            }
            .opacity(pedal.enabled ? 1 : 0.5)
        }
        .padding(12)
        .frame(width: 132, height: 116)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selected ? Palette.raised : Palette.paper))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(target ? Palette.accent : selected ? Palette.ink : Palette.line, lineWidth: target || selected ? 2 : 1))
        .shadow(color: Palette.shadow.opacity(selected ? 0.14 : 0), radius: 10, y: 5)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(index + 1). \(type.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Round on/off switch for one module, like a footswitch on the tile. It takes touches
/// in a 44-point square around the 28-point circle.
struct PowerButton: View {
    let on: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: "power").font(.system(size: 12, weight: .bold))
                .foregroundStyle(on ? Palette.onAccent : hover ? Palette.ink : Palette.ink3)
                .frame(width: 28, height: 28)
                .background(Circle().fill(on ? Palette.accent : hover ? Palette.well : .clear))
                .overlay(Circle().strokeBorder(on ? Palette.accent : hover ? Palette.ink2 : Palette.ink3, lineWidth: 1.5))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-8)
        .onHover { hover = $0 }
        .help(on ? "Bypass this effect" : "Turn this effect on")
    }
}

struct Notice: View {
    @Environment(Studio.self) private var studio
    let text: String
    var body: some View {
        HStack(spacing: 10) {
            Text(text).font(.ui(13.5)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
            Spacer()
            Button { studio.notice = nil; studio.audio.problem = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(Pill(kind: .quiet, compact: true)).accessibilityLabel("Dismiss")
        }
        .padding(.leading, 13).padding(.trailing, 6).padding(.vertical, 4)
        .fixedSize(horizontal: false, vertical: true)
        .background(alignment: .leading) { Rectangle().fill(Palette.accent).frame(width: 3) }
        .background(Palette.accentSoft)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// The selected module. Regular: identity and on/off on the left, its controls on the right,
/// as on macOS. Medium and compact: identity on top, controls below.
struct ModuleEditor: View {
    @Environment(Studio.self) private var studio
    @Environment(\.fit) private var fit
    var body: some View {
        Group {
            if let i = studio.selected, let pedal = studio.current {
                if fit == .regular { wide(i, pedal) } else { stacked(i, pedal) }
            } else {
                VStack(spacing: 8) {
                    Text("The chain is empty").font(.ui(19, .semibold))
                    Text("Tap Add Effect on the signal path to add the first effect.").font(.ui(14)).foregroundStyle(Palette.ink2)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 230, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private func wide(_ i: Int, _ pedal: Pedal) -> some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    identity(pedal, size: 46)
                    Spacer(minLength: 8)
                    InfoButton(text: pedal.type.about).id(pedal.kind)
                }
                power(i, pedal).padding(.top, 4)
                if pedal.kind == 4 { impulse(pedal, row: false) }
                Spacer(minLength: 0)
            }
            .frame(width: 300, alignment: .leading)
            .padding(24)
            Rectangle().fill(Palette.line).frame(width: 1).padding(.vertical, 22)
            knobs(i, pedal)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 20)
        }
    }

    private func stacked(_ i: Int, _ pedal: Pedal) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                identity(pedal, size: fit == .compact ? 40 : 46)
                InfoButton(text: pedal.type.about).id(pedal.kind)
                Spacer(minLength: 8)
                if fit == .medium { power(i, pedal) }
            }
            if fit == .compact { power(i, pedal) }
            if pedal.kind == 4 { impulse(pedal, row: fit == .medium) }
            Rectangle().fill(Palette.line).frame(height: 1)
            knobs(i, pedal).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(fit == .compact ? 18 : 24)
    }

    private func identity(_ pedal: Pedal, size: CGFloat) -> some View {
        HStack(spacing: 14) {
            Swatch(type: pedal.type, size: size)
            VStack(alignment: .leading, spacing: 3) {
                Caps(pedal.type.group)
                Text(pedal.type.name).font(.ui(fit == .compact ? 23 : 26, .semibold)).tracking(-0.4).lineLimit(1)
            }
        }
    }

    private func power(_ i: Int, _ pedal: Pedal) -> some View {
        Switch(on: pedal.enabled, label: pedal.enabled ? "On" : "Bypassed") { studio.toggle(i) }
    }

    @ViewBuilder private func impulse(_ pedal: Pedal, row: Bool) -> some View {
        let label = VStack(alignment: .leading, spacing: 6) {
            Caps("Impulse response")
            Text(pedal.ir?.name ?? "Built-in 4×12 cabinet").font(.ui(13.5, .medium)).lineLimit(1)
        }
        let buttons = HStack {
            Button("Load IR WAV…") { studio.loadImpulse() }.buttonStyle(Pill(kind: .plain, compact: true))
            if pedal.ir != nil { Button("Built-in") { studio.clearImpulse() }.buttonStyle(Pill(kind: .quiet, compact: true)) }
        }
        if row {
            HStack(spacing: 16) { label; Spacer(minLength: 8); buttons }
        } else {
            VStack(alignment: .leading, spacing: 10) { label; buttons }
        }
    }

    /// One row of knobs when it fits, otherwise two columns.
    private func knobs(_ i: Int, _ pedal: Pedal) -> some View {
        let dials = Array(pedal.type.dials.enumerated())
        let knob = { (d: Int, dial: Dial) in Knob(dial: dial, value: pedal.values[d]) { studio.set(i, dial: d, to: $0) } }
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(dials, id: \.offset) { knob($0.offset, $0.element) }
            }
            LazyVGrid(columns: [GridItem(.fixed(112), spacing: 14), GridItem(.fixed(112), spacing: 14)], spacing: 18) {
                ForEach(dials, id: \.offset) { knob($0.offset, $0.element) }
            }
            .fixedSize()
        }
    }
}

struct BottomBar: View {
    @Environment(Studio.self) private var studio
    @Environment(\.fit) private var fit
    var body: some View {
        let audio = studio.audio
        Group {
            if fit == .compact {
                VStack(spacing: 14) {
                    HStack(spacing: 20) {
                        Meter(label: "Input", db: audio.inputDb)
                        Meter(label: "Output", db: audio.outputDb)
                    }
                    HStack(spacing: 20) { master; bypass }
                }
                .padding(.horizontal, fit.margin).padding(.vertical, 14)
            } else {
                HStack(spacing: fit == .regular ? 26 : 20) {
                    Meter(label: "Input", db: audio.inputDb).frame(minWidth: 120, maxWidth: 200)
                    Meter(label: "Output", db: audio.outputDb).frame(minWidth: 120, maxWidth: 200)
                    master.frame(minWidth: 150, maxWidth: 220)
                    Spacer(minLength: 10)
                    bypass
                }
                .padding(.horizontal, fit.margin)
                .frame(height: 74)
            }
        }
        .background(Palette.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private var master: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Caps("Master")
                Spacer()
                Text(String(format: "%.1f dB", studio.rig.master).replacingOccurrences(of: "-", with: "−"))
                    .font(.mono(11.5)).foregroundStyle(Palette.accent)
            }
            Fader(value: studio.rig.master, range: -60...6) { studio.setMaster($0) }
        }
    }

    private var bypass: some View {
        Button { studio.toggleBypass() } label: { Text(studio.bypass ? "Bypass On" : "Bypass") }
            .buttonStyle(Pill(kind: studio.bypass ? .ink : .plain))
            .help("Compare the chain with your dry guitar")
    }
}
