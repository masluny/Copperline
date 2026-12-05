import AVFoundation
import Foundation
import Observation

/// One port of the audio session: an input the guitar can come from, or an output of the current route.
struct AudioPort: Identifiable, Hashable {
    let id: String          // AVAudioSessionPortDescription.uid, stable while the device stays connected
    let name: String
    let type: AVAudioSession.Port
    let channels: Int

    init(id: String, name: String, type: AVAudioSession.Port, channels: Int) {
        self.id = id; self.name = name; self.type = type; self.channels = max(1, channels)
    }
    /// `channels` overrides the port's own description, which iPadOS fills in only while the port is routed.
    init(_ port: AVAudioSessionPortDescription, channels: Int? = nil) {
        self.init(id: port.uid, name: port.portName, type: port.portType, channels: channels ?? port.channels?.count ?? 1)
    }

    var isBuiltIn: Bool { [.builtInMic, .builtInSpeaker, .builtInReceiver].contains(type) }
    var isWireless: Bool { [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .airPlay].contains(type) }
    var symbol: String {
        switch type {
        case .builtInMic: "mic"
        case .builtInSpeaker, .builtInReceiver: "speaker.wave.2"
        case .headphones, .headsetMic: "headphones"
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: "wave.3.right"
        case .airPlay: "airplayaudio"
        case .HDMI, .displayPort: "display"
        default: "cable.connector"
        }
    }
}

/// Device choices persisted between launches.
struct AudioChoice: Codable, Equatable {
    var inputUID = ""
    var inputChannel = 0
    /// True once the guitar channel was picked by hand; until then it follows the interface's guitar input.
    /// Optional, so settings saved before it existed still decode.
    var channelPicked: Bool? = nil
    var outputPair = 0
    var frames = 64
}

/// Bridge to the RemoteIO host: the audio session, start/stop, graph publication and meters.
/// iPadOS owns the route: the app picks the input, the output follows what is connected.
@Observable final class Audio {
    static let bufferSizes = [16, 32, 64, 128, 256]
    static let feedback = "The built-in microphone would feed back through the speaker. Connect headphones or an audio interface, or choose another input in Settings."
    var inputs: [AudioPort] = []
    var outputs: [AudioPort] = []
    var choice = AudioChoice()
    private(set) var running = false
    var problem: String?
    private(set) var inputDb = -60.0
    private(set) var outputDb = -60.0
    private(set) var rate = 0.0
    private(set) var frames = 0
    private(set) var latencyMs = 0.0
    private(set) var load = 0.0
    private(set) var overruns = 0
    @ObservationIgnored private var uploaded: [Int32: UUID] = [:]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// Channels of each input, learnt while it was the routed input: `availableInputs` alone
    /// reports one channel, or none, for an interface such as the Scarlett Solo.
    @ObservationIgnored private var channelCounts: [String: Int] = [:]

    var inputPort: AudioPort? { inputs.first { $0.id == choice.inputUID } }
    private var session: AVAudioSession { .sharedInstance() }

    init() { observe() }

    /// Measurement mode turns off the voice processing, gain control and noise reduction of the input.
    private func prepareSession() throws {
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
    }

    func refreshDevices() {
        try? prepareSession()
        let available = session.availableInputs ?? []
        // Prefer an interface or guitar adapter over the built-in microphone.
        if !available.contains(where: { $0.uid == choice.inputUID }),
           let pick = available.first(where: { $0.portType != .builtInMic }) ?? available.first {
            choice.inputUID = pick.uid
            choice.channelPicked = nil
        }
        outputs = currentOutputs()
        measure(choice.inputUID)
        inputs = available.map { AudioPort($0, channels: channelCounts[$0.uid]) }
        // Once the channels are known, the guitar channel follows the interface unless it was picked by hand.
        if let port = inputPort, let known = channelCounts[port.id], choice.channelPicked != true || choice.inputChannel >= known {
            choice.inputChannel = Audio.guitarChannel(port)
        }
    }

    /// Learns the channels of an input chosen in Settings, so its channel buttons can show.
    @discardableResult func inspect(_ uid: String) -> AudioPort? {
        measure(uid)
        inputs = (session.availableInputs ?? []).map { AudioPort($0, channels: channelCounts[$0.uid]) }
        return inputs.first { $0.id == uid }
    }

    /// Routes the input, opens all of its channels and notes how many there are. While monitoring
    /// runs, the route is never changed: only the input in use is read.
    private func measure(_ uid: String) {
        guard !uid.isEmpty, AVAudioApplication.shared.recordPermission == .granted else { return }
        if !running {
            guard let port = session.availableInputs?.first(where: { $0.uid == uid }) else { return }
            try? session.setPreferredInput(port)
            guard (try? session.setActive(true)) != nil else { return }
            if session.isInputAvailable { try? session.setPreferredInputNumberOfChannels(session.maximumInputNumberOfChannels) }
        }
        if let routed = session.currentRoute.inputs.first, routed.uid == uid {
            channelCounts[uid] = max(1, routed.channels?.count ?? 0, session.inputNumberOfChannels, session.maximumInputNumberOfChannels)
        }
        outputs = currentOutputs()
        if !running { deactivate() }
    }

    private func currentOutputs() -> [AudioPort] {
        session.currentRoute.outputs.enumerated().map { i, port in
            AudioPort(port, channels: i == 0 ? max(port.channels?.count ?? 0, session.maximumOutputNumberOfChannels) : nil)
        }
    }

    /// Scarlett Solo 3rd gen and most two-input interfaces put the instrument jack on input 2.
    static func guitarChannel(_ port: AudioPort) -> Int { port.channels > 1 && port.name.localizedCaseInsensitiveContains("solo") ? 1 : 0 }

    @discardableResult func start(rig: Rig, bypass: Bool) -> Bool {
        stop()
        refreshDevices()
        do {
            try prepareSession()
            if let port = session.availableInputs?.first(where: { $0.uid == choice.inputUID }) { try session.setPreferredInput(port) }
            try session.setPreferredSampleRate(48000)
            try session.setActive(true)
            try session.setPreferredIOBufferDuration(Double(choice.frames) / session.sampleRate)
            // Every channel of the interface, so the guitar can be on any of them.
            if session.isInputAvailable { try? session.setPreferredInputNumberOfChannels(session.maximumInputNumberOfChannels) }
            if choice.outputPair > 0 { try? session.setPreferredOutputNumberOfChannels(session.maximumOutputNumberOfChannels) }
        } catch {
            problem = "iPadOS did not open the audio session. \(error.localizedDescription)"
            deactivate()
            return false
        }
        outputs = currentOutputs()
        let route = session.currentRoute
        let input = session.isInputAvailable ? route.inputs.first : nil
        #if !targetEnvironment(simulator)
        if input?.portType == .builtInMic && route.outputs.contains(where: { $0.portType == .builtInSpeaker }) {
            problem = Audio.feedback
            deactivate()
            return false
        }
        #endif
        let inputChannels = input == nil ? 0 : session.inputNumberOfChannels
        let outputChannels = max(1, session.outputNumberOfChannels)
        let channel = min(choice.inputChannel, max(0, inputChannels - 1))
        let pair = choice.outputPair * 2 + 1 < outputChannels ? choice.outputPair * 2 : 0
        uploaded.removeAll()
        publish(rig: rig, bypass: bypass)
        guard crank_start(Int32(inputChannels), Int32(channel), Int32(outputChannels), Int32(pair), session.sampleRate) == 1 else {
            problem = String(cString: crank_error())
            deactivate()
            return false
        }
        running = true
        rate = session.sampleRate
        frames = Int((session.ioBufferDuration * rate).rounded())
        // Converters and buffers of the route, both ways.
        latencyMs = (session.outputLatency + session.ioBufferDuration + (input == nil ? 0 : session.inputLatency + session.ioBufferDuration)) * 1000
        if input == nil { problem = "No input: connect an audio interface or a guitar adapter." }
        else if outputs.contains(where: \.isWireless) { problem = "Bluetooth and AirPlay add a long delay. Use wired headphones or your interface's headphone output for playing." }
        else { problem = nil }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
        return true
    }

    func stop() {
        timer?.invalidate(); timer = nil
        let wasRunning = running
        crank_stop()
        running = false
        inputDb = -60; outputDb = -60; load = 0
        if wasRunning { deactivate() }
    }

    private func deactivate() { try? session.setActive(false, options: .notifyOthersOnDeactivation) }

    /// Sends the chain to the engine. Impulses are uploaded only when they change.
    func publish(rig: Rig, bypass: Bool) {
        var specs: [CrankSpec] = []
        var active = Set<Int32>()
        for p in rig.pedals {
            active.insert(p.id)
            if uploaded[p.id] != p.ir?.token {
                if let ir = p.ir { _ = ir.data.withUnsafeBufferPointer { crank_impulse(p.id, $0.baseAddress, Int32($0.count), Int32(ir.rate)) } }
                else { _ = crank_impulse(p.id, nil, 0, 0) }
                uploaded[p.id] = p.ir?.token
            }
            let v = p.values + [0, 0, 0, 0]
            specs.append(CrankSpec(id: p.id, kind: Int32(p.kind), enabled: p.enabled ? 1 : 0, a: Float(v[0]), b: Float(v[1]), c: Float(v[2]), d: Float(v[3])))
        }
        uploaded = uploaded.filter { active.contains($0.key) }
        if crank_graph(specs, Int32(specs.count), 0, Float(rig.master), bypass ? 1 : 0) != 1 { problem = String(cString: crank_error()) }
    }

    private func tick() {
        var m = CrankMetrics()
        crank_metrics(&m)
        // Peak hold falling 4 dB per tick, like the Windows and macOS meters.
        func db(_ v: Float) -> Double { 20 * log10(max(0.001, Double(v))) }
        inputDb = max(inputDb - 4, db(m.inputPeak)); outputDb = max(outputDb - 4, db(m.outputPeak))
        if m.frames > 0 { frames = Int(m.frames) }
        load = Double(m.load); overruns = Int(m.overruns)
    }

    // MARK: Session events

    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            self?.routeChanged(note)
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began, self.running else { return }
            self.stop()
            self.problem = "Monitoring stopped for a call, Siri or another app. Start it again when you're ready."
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let was = self.running
            self.stop()
            if was { self.problem = "iPadOS restarted its audio services. Start monitoring again." }
        })
    }

    private func routeChanged(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        switch reason {
        case .oldDeviceUnavailable:
            // Stop rather than let a full-gain chain jump to the built-in speaker.
            if running {
                stop()
                problem = "The audio device was disconnected, so monitoring stopped. Reconnect it and start again."
            }
            refreshDevices()
        case .newDeviceAvailable:
            refreshDevices()
        default:
            break
        }
    }
}
