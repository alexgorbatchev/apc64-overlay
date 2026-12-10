import AppKit
import APC64Kit
import Combine
import LaunchpadKit
import Foundation
import OverlayCore
import SwiftUI

/// Transport abstraction so OverlayModel is unit-testable without real CoreMIDI hardware.
typealias APC64Transport = MIDITransport

@MainActor
final class OverlayModel: ObservableObject {
    @Published private(set) var target = Target()
    @Published private(set) var sequence: TutorSequence? {
        didSet { refreshStepLights() }
    }
    /// The control whose press just satisfied a step; the HUD flashes it green with a check.
    @Published private(set) var acknowledgedControl: String?
    var acknowledgementSeconds: Double = 1.2
    private var acknowledgementReset: Task<Void, Never>?
    @Published private(set) var ownership: ProxyOwnership = .offline
    @Published private(set) var deviceMode: APC64PadMode?
    @Published private(set) var identity: APC64Identity?
    @Published private(set) var globalSettings: APC64GlobalSettings?
    @Published private(set) var cachedProjects: [UInt8: APC64Project] = [:]
    @Published private(set) var heldControls: Set<String> = []
    @Published private(set) var heldNotes: Set<UInt8> = []
    @Published private(set) var currentChord: ChordMatch?
    @Published private(set) var chordTrail: [String] = []
    @Published private(set) var noteCalibration: NoteCalibration?
    @Published private(set) var calibrationPhase: CalibrationPhase = .idle
    @Published private(set) var calibratedHeldPads: Set<String> = []
    @Published private(set) var stripValues: [Int: Double] = [:]
    @Published private(set) var stripLEDModes: [Int: UInt8] = [:]
    @Published private(set) var stripLEDColors: [Int: UInt8] = [:]
    @Published private(set) var oledLines: [Int: String] = [:]
    @Published private(set) var inputPorts: [String] = []
    @Published private(set) var outputPorts: [String] = []
    @Published private(set) var events: [APC64Event] = []
    @Published private(set) var screenMarkers: [ScreenMarker] = []
    @Published private(set) var manualView: ManualView?
    /// LEDs the app lit on the DAW port, by control ID; the device shows them in Session view.
    @Published private(set) var appLEDs: [String: LEDCommand] = [:]
    /// Slot 0 (the live edit buffer, i.e. the loaded project) read since entering Custom view.
    @Published private(set) var customProject: APC64Project?
    /// Custom-view pads held now, resolved from Custom-port notes through `customProject`.
    @Published private(set) var customHeldPads: Set<String> = []
    let screenEnvironment: ScreenEnvironment
    /// The device the HUD shows and device commands target. One device at a time: the only
    /// connected one, else the last one chosen (persisted).
    @Published private(set) var activeDevice: ControllerKind
    let launchpad: LaunchpadDriver
    private var launchpadForwarding: AnyCancellable?
    let apc64Manual: ManualLibrary
    let launchpadManual: ManualLibrary
    /// The active device's user guide.
    var manual: ManualLibrary { activeDevice == .launchpad ? launchpadManual : apc64Manual }
    let uiState: UIStateStore
    private var manualAnchor: (page: Int, highlights: [CGRect], caption: String?)?

    var allHeldControlsForHUD: Set<String> {
        activeHeldControls.union(calibratedHeldPads).union(customHeldPads)
    }

    /// Lights the HUD can mirror with certainty, by control ID. In Session view the device
    /// shows exactly the LEDs the host (this app) sent; in Custom view it shows the loaded
    /// project's rest colours, and pressed colours while a pad is held. Every other view
    /// draws its own pads, which the device never reports, so nothing is mirrored there.
    var apc64DeviceLights: [String: DeviceLight] {
        switch deviceMode {
        case .session?:
            guard ownership == .activeDAW else { return [:] }
            var lights: [String: DeviceLight] = [:]
            for (id, led) in appLEDs {
                guard let mapped = APC64Protocol.controlIDToDAWNote(id) else { continue }
                let (r, g, b) = APC64Palette.rgb(for: led.color)
                let rgb = mapped.isRGB ? [r, g, b] : DeviceLight.singleLEDColor
                lights[id] = DeviceLight(rgb: rgb, behavior: led.behavior, source: .host)
            }
            return lights
        case .custom?:
            guard let project = customProject else { return [:] }
            var lights: [String: DeviceLight] = [:]
            for pad in project.pads {
                let rgb = customHeldPads.contains(pad.controlID) ? pad.pressedRGB : pad.restRGB
                guard rgb.contains(where: { $0 > 0 }) else { continue }
                lights[pad.controlID] = DeviceLight(rgb: rgb, behavior: 6, source: .project)
            }
            return lights
        default:
            return [:]
        }
    }

    /// Resends every LED the app lit. The device wipes host-drawn Session lights whenever it
    /// leaves Session view, so they are redrawn each time it comes back.
    private func repaintAppLEDs() {
        guard ownership == .activeDAW, let transport else { return }
        for (id, led) in appLEDs.sorted(by: { $0.key < $1.key }) {
            if let msg = APC64Protocol.controlLEDMessage(id: id, color: led.color, behavior: led.behavior) {
                _ = transport.sendChannelMIDI(msg, portHint: "DAW")
            }
        }
        stepLights = [:]
        refreshStepLights()
    }

    /// Lights the current drill step on the APC64 so the device points at the same control as
    /// the HUD: presses pulse in the step's colour (white by default), held controls glow
    /// steady orange. When the step changes, the previous controls go back to whatever the
    /// agent lit with `led`, or off.
    private(set) var stepLights: [String: LEDCommand] = [:]

    private func refreshStepLights() {
        var wanted: [String: LEDCommand] = [:]
        if activeDevice == .apc64, ownership == .activeDAW, let step = liveStep {
            let color = step.expectedColor.flatMap(APC64Palette.parseIndex) ?? Self.stepWhite
            for id in step.controls {
                wanted[ControlID.normalize(id) ?? id] = LEDCommand(color: color == 0 ? Self.stepWhite : color, behavior: Self.stepPulse)
            }
            for id in step.hold {
                wanted[ControlID.normalize(id) ?? id] = LEDCommand(color: Self.holdOrange, behavior: 6)
            }
        }
        // Without host control the device ignores lights, and leaving DAW mode clears them.
        guard activeDevice == .apc64, ownership == .activeDAW else {
            stepLights = [:]
            return
        }
        guard wanted != stepLights, let transport else { return }
        for id in stepLights.keys where wanted[id] == nil {
            let restore = appLEDs[id] ?? LEDCommand(color: 0, behavior: 6)
            if let msg = APC64Protocol.controlLEDMessage(id: id, color: restore.color, behavior: restore.behavior) {
                _ = transport.sendChannelMIDI(msg, portHint: "DAW")
            }
        }
        for (id, led) in wanted.sorted(by: { $0.key < $1.key }) where stepLights[id] != led {
            if let msg = APC64Protocol.controlLEDMessage(id: id, color: led.color, behavior: led.behavior) {
                _ = transport.sendChannelMIDI(msg, portHint: "DAW")
            }
        }
        stepLights = wanted
    }

    static let stepWhite: UInt8 = 3
    static let holdOrange: UInt8 = 9
    /// LED behaviour 9: pulse at 1/4 note.
    static let stepPulse: UInt8 = 9

    /// Applies a pad-view change, whether the device reported it or the app requested it.
    private func enterDeviceMode(_ mode: APC64PadMode, requestedByHost: Bool) {
        let previous = deviceMode
        deviceMode = mode
        if previous != mode {
            calibratedHeldPads.removeAll()
            customHeldPads.removeAll()
        }
        switch mode {
        case .session:
            repaintAppLEDs()
            if requestedByHost {
                // A requested view is not reported back, so repaint once more after the
                // device has finished switching.
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    self?.repaintAppLEDs()
                }
            }
        case .custom:
            customProject = nil
            if ownership == .activeDAW {
                Task { [weak self] in
                    guard let self else { return }
                    _ = await self.readProjectRaw(slot: 0)
                }
            }
        default:
            break
        }
    }

    /// Custom-view pads are identified by the note and channel their project record sends;
    /// a note matching more than one pad is not shown, since the pressed pad is unknowable.
    private func customPad(note: UInt8, channel: UInt8) -> String? {
        guard deviceMode == .custom, let project = customProject else { return nil }
        let matches = project.pads.filter { $0.midiNote == Int(note) && $0.channel == channel }
        return matches.count == 1 ? matches[0].controlID : nil
    }

    /// The step the user should act on; nil once every step of the drill is done, so the HUD
    /// stops highlighting the last control.
    var liveStep: SequenceStep? {
        sequence?.isFinished == true ? nil : sequence?.currentStep
    }

    var activeHoldControls: [String] {
        liveStep?.hold ?? []
    }

    var activePrimaryControls: [String] {
        if let step = liveStep {
            return step.controls
        }
        if sequence?.isFinished == true { return [] }
        return target.id == "none" ? [] : [target.id]
    }

    var activeExpectedColor: String? {
        liveStep?.expectedColor
    }

    var activeExpectedOled: String? {
        liveStep?.expectedOled
    }

    var activeExpectedText: String? {
        liveStep?.expectedText
    }

    var sourceCount: Int { inputPorts.count }
    var destinationCount: Int { outputPorts.count }
    var isConnected: Bool { !inputPorts.isEmpty || !outputPorts.isEmpty }
    var dawModeActive: Bool { ownership == .activeDAW }

    let runtimeDirectory: URL
    let backupsDirectory: URL
    private let autoClaimDAW: Bool
    private let persistsCalibration: Bool
    private var server: SocketServer?
    private var midi: MIDIObserver?
    var transport: APC64Transport?
    var sysexTimeoutSeconds: Double = 1.5
    var standalonePollSeconds: Double = 2
    private var standalonePoll: Task<Void, Never>?

    private var nextSeq = 1
    private var streamSubscribers: [SocketStreamClient] = []
    private var identityWaiters: [CheckedContinuation<APC64Identity?, Never>] = []
    private var globalWaiters: [CheckedContinuation<APC64GlobalSettings?, Never>] = []
    private var projectWaiters: [UInt8: [CheckedContinuation<APC64Project?, Never>]] = [:]

    init(
        startServices: Bool = true,
        autoClaimDAW: Bool = true,
        runtimeDirectory: URL? = nil,
        backupsDirectory: URL? = nil,
        screenEnvironment: ScreenEnvironment? = nil,
        manual: ManualLibrary? = nil,
        launchpadManual: ManualLibrary? = nil,
        uiState: UIStateStore? = nil,
        launchpad: LaunchpadDriver? = nil
    ) {
        self.screenEnvironment = screenEnvironment ?? SystemScreenEnvironment()
        self.apc64Manual = manual ?? ManualLibrary(directory: RuntimePaths.manualDirectory(), source: APC64Device.userGuide)
        self.launchpadManual = launchpadManual ?? ManualLibrary(directory: RuntimePaths.manualDirectory(), source: LaunchpadDevice.userGuide)
        // Only the running app persists layout; models built for tests stay in memory.
        let store = uiState ?? (startServices ? UIStateStore(url: UIStateStore.defaultURL()) : .memory())
        self.uiState = store
        self.activeDevice = store.state.activeDevice.flatMap(ControllerKind.init(rawValue:)) ?? .apc64
        self.launchpad = launchpad ?? LaunchpadDriver(startServices: startServices)
        self.runtimeDirectory = runtimeDirectory ?? RuntimePaths.directory()
        // Calibration is saved only by the running app or a model given its own directory, so
        // tests never overwrite the user's saved layout.
        self.persistsCalibration = startServices || runtimeDirectory != nil
        self.backupsDirectory = backupsDirectory ?? RuntimePaths.backupsDirectory()
        self.autoClaimDAW = autoClaimDAW
        self.launchpad.session = self
        // The HUD observes this model; republish the Launchpad driver's changes through it.
        launchpadForwarding = self.launchpad.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        if startServices {
            loadSavedCalibration()
        }
        guard startServices else { return }

        let observer = MIDIObserver(
            selection: APC64Device.portSelection,
            onMessage: { [weak self] source, isDAWPort, bytes in
                guard let message = APC64Device.decode(bytes, isDAWPort: isDAWPort) else { return }
                let incoming = MIDIIncoming(source: source, isDAWPort: isDAWPort, message: message)
                Task { @MainActor in
                    self?.ingest(incoming)
                }
            },
            onPortsChanged: { [weak self] sources, destinations in
                Task { @MainActor in
                    self?.updatePorts(sources: sources, destinations: destinations)
                }
            }
        )
        midi = observer
        transport = observer
        observer.start()

        server = SocketServer(path: self.runtimeDirectory.appendingPathComponent("control.sock")) { [weak self] line in
            guard let self else { return .once(.error("overlay unavailable")) }
            return await self.handleSocketLine(line)
        }
        server?.start()
    }

    var socketPath: String {
        runtimeDirectory.appendingPathComponent("control.sock").path
    }

    func shutdown() {
        for sub in streamSubscribers {
            sub.close()
        }
        streamSubscribers.removeAll()
        if ownership == .activeDAW {
            _ = transport?.sendSysEx(APC64Protocol.dawModeDisable, portHint: "DAW")
            ownership = isConnected ? .passive : .offline
        }
        launchpad.stop()
        server?.stop()
        midi?.stop()
    }

    func updatePorts(sources: [String], destinations: [String]) {
        let wasConnected = isConnected
        inputPorts = sources
        outputPorts = destinations

        if !isConnected {
            stopStandalonePolling()
            ownership = .offline
            heldControls.removeAll()
            forgetDeviceViewState()
            selectConnectedDevice()
            return
        }

        if !wasConnected {
            // Query identity on first connect (read-only, non-disruptive)
            _ = transport?.sendSysEx(APC64Protocol.identityRequest, portHint: "DAW")
            // Only the active device is taken over; an inactive APC64 stays standalone.
            if autoClaimDAW && !destinations.isEmpty && activeDevice == .apc64 {
                claimDAWMode()
            } else {
                ownership = .passive
            }
        } else if ownership == .offline {
            ownership = .passive
        }
        selectConnectedDevice()
    }

    @discardableResult
    func claimDAWMode() -> Bool {
        guard let transport, isConnected || !(transport is MIDIObserver) else { return false }
        let ok = transport.sendSysEx(APC64Protocol.dawModeEnable, portHint: "DAW")
        if ok {
            ownership = .activeDAW
            _ = transport.sendSysEx(APC64Protocol.identityRequest, portHint: "DAW")
            // A Standalone device accepts the claim silently; its Global Settings reply says so.
            _ = transport.sendSysEx(APC64Protocol.globalSettingsReadRequest(), portHint: "DAW")
            appendEvent(source: "Proxy", kind: "ownership", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Claimed DAW host mode")
        }
        return ok
    }

    static let standaloneGuideTitle = "Switch the APC64 to Ableton Live mode"
    static let standaloneGuideInstruction = "Hold SHIFT and press CUSTOM to open the Global menu, then press the leftmost lit pad in row 3 (Device Mode: Ableton Live)"
    static let standaloneError = "the APC64 is in Standalone mode and ignores host control; switch Device Mode to Ableton Live (hold SHIFT, press CUSTOM, then the leftmost lit pad in row 3)"

    /// Reacts to the device's Device Mode: a claimed APC64 in Standalone shows the switch on the
    /// HUD and is polled until it reads Ableton Live, then claimed again.
    private func applyDeviceModeSetting(_ settings: APC64GlobalSettings) {
        guard activeDevice == .apc64, isConnected else { return }
        let standalone = settings.deviceMode != 0
        if standalone, ownership == .activeDAW {
            ownership = .standalone
            forgetDeviceViewState()
            deviceMode = nil
            appendEvent(source: "Proxy", kind: "ownership", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "APC64 is in Standalone mode; waiting for Ableton Live mode")
            showStandaloneGuide()
            startStandalonePolling()
        } else if !standalone, ownership == .standalone {
            stopStandalonePolling()
            if sequence?.title == Self.standaloneGuideTitle {
                sequence = nil
                syncTargetFromSequence()
            }
            claimDAWMode()
        }
    }

    private func showStandaloneGuide() {
        let step = SequenceStep(
            index: 1,
            instruction: Self.standaloneGuideInstruction,
            action: "press",
            hold: ["shift"],
            controls: ["custom", "pad:3,1"],
            expectedColor: nil,
            expectedOled: nil,
            expectedText: nil,
            completed: false,
            observed: false
        )
        sequence = TutorSequence(title: Self.standaloneGuideTitle, autoAdvance: false, currentIndex: 0, steps: [step])
        syncTargetFromSequence()
    }

    private func startStandalonePolling() {
        standalonePoll?.cancel()
        standalonePoll = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64((self?.standalonePollSeconds ?? 2) * 1_000_000_000))
                guard let self, !Task.isCancelled, self.ownership == .standalone else { return }
                _ = self.transport?.sendSysEx(APC64Protocol.globalSettingsReadRequest(), portHint: "DAW")
            }
        }
    }

    private func stopStandalonePolling() {
        standalonePoll?.cancel()
        standalonePoll = nil
    }

    /// Hardware output does nothing on a Standalone APC64, so commands say why instead of `ok`.
    private var standaloneBlock: Response? {
        ownership == .standalone ? .error(Self.standaloneError) : nil
    }

    @discardableResult
    func releaseDAWMode() -> Bool {
        guard let transport else { return false }
        let ok = transport.sendSysEx(APC64Protocol.dawModeDisable, portHint: "DAW")
        stopStandalonePolling()
        ownership = isConnected ? .passive : .offline
        heldControls.removeAll()
        forgetDeviceViewState()
        appendEvent(source: "Proxy", kind: "ownership", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Released DAW host mode")
        return ok
    }

    /// Leaving DAW mode or losing the device drops every host-drawn light, and the loaded
    /// project may change before the next connection.
    private func forgetDeviceViewState() {
        appLEDs.removeAll()
        customProject = nil
        customHeldPads.removeAll()
        calibratedHeldPads.removeAll()
    }

    func ingest(_ incoming: MIDIIncoming) {
        let src = shortPortName(incoming.source)
        // While another device is active, the APC64 only answers its own requests.
        if activeDevice != .apc64 {
            switch incoming.message {
            case .identityReply, .globalSettingsReply, .projectReply:
                break
            default:
                return
            }
        }
        switch incoming.message {
        case .controlPress(let id, let velocity):
            heldControls.insert(id)
            let label = FaceplateLayout.control(for: id)?.displayName ?? id.uppercased()
            appendEvent(source: src, kind: "press", controlId: id, channel: nil, note: nil, controller: nil, value: Int(velocity), mode: nil, message: "\(label) pressed")
            checkSequenceObservation(triggeredControl: id, modeControl: nil)

        case .controlRelease(let id):
            heldControls.remove(id)
            let label = FaceplateLayout.control(for: id)?.displayName ?? id.uppercased()
            appendEvent(source: src, kind: "release", controlId: id, channel: nil, note: nil, controller: nil, value: 0, mode: nil, message: "\(label) released")

        case .stripValue(let stripIndex, let controlID, let value14Bit):
            let norm = Double(value14Bit) / 16383.0
            stripValues[stripIndex] = norm
            let pct = Int((norm * 100.0).rounded())
            appendEvent(source: src, kind: "strip", controlId: controlID, channel: stripIndex, note: nil, controller: nil, value: Int(value14Bit), mode: nil, message: "STRIP \(stripIndex) = \(pct)%")
            checkSequenceObservation(triggeredControl: controlID, modeControl: nil)

        case .encoderTurn(let delta):
            let dir = delta >= 0 ? "+\(delta)" : "\(delta)"
            appendEvent(source: src, kind: "encoder", controlId: "encoder", channel: nil, note: nil, controller: 90, value: delta, mode: nil, message: "ENCODER \(dir)")
            checkSequenceObservation(triggeredControl: "encoder", modeControl: nil)

        case .noteOn(let ch, let note, let vel):
            let noteLabel = MIDINote.name(note)
            heldNotes.insert(note)
            updateChordState()
            var mappedPad: String?
            if src == "Custom" {
                mappedPad = customPad(note: note, channel: ch)
                if let mappedPad { customHeldPads.insert(mappedPad) }
            } else {
                mappedPad = handleIncomingNoteOnForCalibrationAndPads(note)
            }
            appendEvent(source: src, kind: "note-on", controlId: mappedPad, channel: Int(ch), note: Int(note), controller: nil, value: Int(vel), mode: nil, message: "Note On \(noteLabel) (\(note)) ch\(ch) v\(vel)")
            if let mappedPad {
                checkSequenceObservation(triggeredControl: mappedPad, modeControl: nil)
            }

        case .noteOff(let ch, let note, let vel):
            let noteLabel = MIDINote.name(note)
            heldNotes.remove(note)
            updateChordState()
            var releasedPad: String?
            if src == "Custom" {
                releasedPad = customPad(note: note, channel: ch)
                if let releasedPad { customHeldPads.remove(releasedPad) }
            } else if let cal = noteCalibration {
                let pads = cal.pads(forNote: note)
                pads.forEach { calibratedHeldPads.remove($0) }
                releasedPad = isNoteView ? pads.first : nil
            }
            appendEvent(source: src, kind: "note-off", controlId: releasedPad, channel: Int(ch), note: Int(note), controller: nil, value: Int(vel), mode: nil, message: "Note Off \(noteLabel) (\(note)) ch\(ch)")

        case .polyAftertouch(let ch, let note, let pressure):
            let noteLabel = MIDINote.name(note)
            appendEvent(source: src, kind: "aftertouch", controlId: nil, channel: Int(ch), note: Int(note), controller: nil, value: Int(pressure), mode: nil, message: "AT \(noteLabel) ch\(ch) p\(pressure)")

        case .controlChange(let ch, let cc, let val):
            appendEvent(source: src, kind: "cc", controlId: nil, channel: Int(ch), note: nil, controller: Int(cc), value: Int(val), mode: nil, message: "CC \(cc)=\(val) ch\(ch)")

        case .pitchBend(let ch, let val):
            appendEvent(source: src, kind: "pitch-bend", controlId: nil, channel: Int(ch), note: nil, controller: nil, value: Int(val), mode: nil, message: "Bend ch\(ch) \(val)")

        case .padModeReport(let mode):
            enterDeviceMode(mode, requestedByHost: false)
            appendEvent(source: src, kind: "mode", controlId: mode.controlID, channel: nil, note: nil, controller: nil, value: Int(mode.rawValue), mode: mode.cliName, message: "MODE → \(mode.displayName)")
            checkSequenceObservation(triggeredControl: mode.controlID, modeControl: mode.controlID)

        case .identityReply(let id):
            identity = id
            let waiters = identityWaiters
            identityWaiters.removeAll()
            waiters.forEach { $0.resume(returning: id) }
            appendEvent(source: src, kind: "identity", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Identity FW \(id.firmware)")

        case .globalSettingsReply(let settings):
            globalSettings = settings
            let waiters = globalWaiters
            globalWaiters.removeAll()
            waiters.forEach { $0.resume(returning: settings) }
            if ownership != .standalone {
                appendEvent(source: src, kind: "global", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Global settings (\(settings.deviceModeName), LED \(settings.ledPercent)%)")
            }
            applyDeviceModeSetting(settings)

        case .projectReply(let project):
            cachedProjects[project.slot] = project
            if project.slot == 0, deviceMode == .custom {
                customProject = project
            }
            let waiters = projectWaiters.removeValue(forKey: project.slot) ?? []
            waiters.forEach { $0.resume(returning: project) }
            appendEvent(source: src, kind: "project", controlId: nil, channel: nil, note: nil, controller: nil, value: Int(project.slot), mode: nil, message: "Project slot \(project.slot) loaded")

        case .rawSysEx(let bytes):
            appendEvent(source: src, kind: "sysex", controlId: nil, channel: nil, note: nil, controller: nil, value: bytes.count, mode: nil, message: "SysEx (\(bytes.count) B)")

        case .otherMIDI(let status, let d1, let d2):
            appendEvent(source: src, kind: "midi", controlId: nil, channel: nil, note: nil, controller: nil, value: Int(d2), mode: nil, message: String(format: "MIDI 0x%02X %d %d", status, d1, d2))
        }
    }

    private func shortPortName(_ name: String) -> String {
        if name.localizedCaseInsensitiveContains("DAW") { return "DAW" }
        if name.localizedCaseInsensitiveContains("Notes") { return "Notes" }
        if name.localizedCaseInsensitiveContains("Custom") { return "Custom" }
        if name.localizedCaseInsensitiveContains("MIDI") { return "MIDI" }
        return name
    }

    private func handleManual(_ command: ManualCommand) throws -> Response {
        switch command {
        case .status:
            var status = manual.statusJSON()
            if let manualView { status["showing"] = manualView.jsonObject() }
            return .json(status)
        case .fetch:
            return .error("manual fetch runs asynchronously")
        case .search(let query, let limit):
            let hits = try manual.search(query, limit: limit)
            guard !hits.isEmpty else { return .plain("no matches for \"\(query)\"") }
            return .plain(hits.map { "p.\($0.page) (\($0.matches)×): \($0.snippet)" }.joined(separator: "\n"))
        case .text(let page):
            return .plain(try manual.text(page: page))
        case .image(let page, let spec, let scale, let out):
            let boxes = try manual.highlights(spec, onPage: page)
            let image = try manual.render(page: page, scale: CGFloat(scale), highlights: boxes)
            let url = out.map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) }
                ?? manual.rendersDirectory.appendingPathComponent("page-\(page).png")
            try manual.writePNG(image, to: url)
            return .json([
                "page": page,
                "path": url.path,
                "width": image.width,
                "height": image.height,
                "scale": scale,
                "highlights": boxes.map(ScreenPointerJSON.rect),
            ])
        case .show(let page, let spec, let caption):
            let boxes = try manual.highlights(spec, onPage: page)
            manualAnchor = (page, boxes, caption)
            try presentManual(page: page)
            return .json(manualView?.jsonObject() ?? [:])
        case .hide:
            hideManual(byUser: false)
            return .ok
        }
    }

    /// Renders `page` into the viewer. The page an agent asked for (the anchor) keeps its
    /// highlights and caption when the user flips back to it.
    private func presentManual(page: Int) throws {
        let anchored = manualAnchor?.page == page
        let boxes = anchored ? manualAnchor?.highlights ?? [] : []
        manualView = ManualView(
            page: page,
            caption: anchored ? manualAnchor?.caption : nil,
            highlights: boxes,
            pageSize: try manual.pageSize(page),
            image: try manual.render(page: page, scale: 2, highlights: boxes)
        )
        uiState.update {
            $0.manualOpen = true
            $0.manualPage = page
            $0.manualPages = ($0.manualPages ?? [:]).merging([activeDevice.rawValue: page]) { _, new in new }
        }
    }

    /// Flips the open viewer by `delta` pages (keyboard), clamped to the guide, and reports
    /// the new page to `events`/`watch`.
    func turnManualPage(by delta: Int) {
        guard let current = manualView?.page, let count = manual.document?.pageCount else { return }
        let next = min(max(current + delta, 1), count)
        guard next != current, (try? presentManual(page: next)) != nil else { return }
        appendEvent(source: "HUD", kind: "manual-page", controlId: nil, channel: nil, note: nil, controller: nil, value: next, mode: nil, message: "Manual turned to page \(next) by user")
    }

    /// HUD button: closes the viewer, or opens it at the last viewed page (page 1 the first
    /// time), downloading the guide first if needed.
    func toggleManualByUser() async {
        if manualView != nil {
            hideManual(byUser: true)
            return
        }
        if manual.document == nil {
            do {
                try await manual.fetch(from: nil)
            } catch {
                appendEvent(source: "HUD", kind: "manual-error", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Manual download failed: \(error.localizedDescription)")
                return
            }
        }
        let page = min(max(savedManualPage ?? 1, 1), manual.document?.pageCount ?? 1)
        guard (try? presentManual(page: page)) != nil else { return }
        appendEvent(source: "HUD", kind: "manual-opened", controlId: nil, channel: nil, note: nil, controller: nil, value: page, mode: nil, message: "Manual opened at page \(page) by user")
    }

    /// Reopens the viewer at the saved page when it was open at the last quit.
    func restoreSavedManual() {
        guard uiState.state.manualOpen, let page = savedManualPage, manual.document != nil else { return }
        if (try? presentManual(page: page)) == nil {
            uiState.update { $0.manualOpen = false }
        }
    }

    /// Closes the manual viewer. A close by the user is reported to `events`/`watch`.
    func hideManual(byUser: Bool) {
        guard let page = manualView?.page else { return }
        manualView = nil
        manualAnchor = nil
        uiState.update { $0.manualOpen = false }
        if byUser {
            appendEvent(
                source: "HUD",
                kind: "manual-closed",
                controlId: nil,
                channel: nil,
                note: nil,
                controller: nil,
                value: page,
                mode: nil,
                message: "Manual page \(page) closed by user"
            )
        }
    }

    /// Hides a whole screen marker (the user clicked it) and reports it to `events`/`watch`
    /// subscribers. The marker stays in `screenMarkers` with `hidden` set.
    func hideScreenMarker(number: Int) {
        guard let index = screenMarkers.firstIndex(where: { $0.number == number }),
              !screenMarkers[index].hidden else { return }
        screenMarkers[index].hidden = true
        appendEvent(
            source: "HUD",
            kind: "marker-hidden",
            controlId: nil,
            channel: nil,
            note: nil,
            controller: nil,
            value: number,
            mode: nil,
            message: "Screen marker \(number) hidden by click"
        )
    }

    private func appendEvent(
        source: String,
        kind: String,
        controlId: String?,
        channel: Int?,
        note: Int?,
        controller: Int?,
        value: Int?,
        mode: String?,
        message: String
    ) {
        let event = APC64Event(
            seq: nextSeq,
            time: Date(),
            source: source,
            kind: kind,
            controlId: controlId,
            channel: channel,
            note: note,
            controller: controller,
            value: value,
            mode: mode,
            message: message
        )
        nextSeq += 1
        events.insert(event, at: 0)
        if events.count > 200 {
            events = Array(events.prefix(200))
        }
        broadcastStreamEvent(event)
    }

    private func encodeEventLine(_ event: APC64Event) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: event.jsonObject(), options: [.sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    private func broadcastStreamEvent(_ event: APC64Event) {
        guard !streamSubscribers.isEmpty else { return }
        let line = encodeEventLine(event)
        streamSubscribers.removeAll { client in
            !client.sendLine(line)
        }
    }

    private func updateChordState() {
        let match = ChordRecognizer.recognize(heldNotes)
        currentChord = match
        if let symbol = match?.symbol, chordTrail.first != symbol {
            chordTrail.insert(symbol, at: 0)
            if chordTrail.count > 6 {
                chordTrail = Array(chordTrail.prefix(6))
            }
        }
    }

    private func handleIncomingNoteOnForCalibrationAndPads(_ note: UInt8) -> String? {
        switch calibrationPhase {
        case .waitingBottomLeft:
            calibrationPhase = .waitingTopRight(bottomLeftNote: note)
            showCalibrationStep(pad: "pad:1,8", tap: 2, of: 2, instruction: "Tap the top-right pad", captured: note)
            return "pad:8,1"
        case .waitingTopRight(let bl):
            guard note > bl else { return nil }
            let cal = NoteCalibration(bottomLeftNote: bl, topRightNote: note)
            if cal.layoutGuess == "linear-assumed" {
                // The corners fit no even grid, so this is an in-key (scale) layout: measure it.
                calibrationPhase = .waitingBottomRow(topRightNote: note, notes: [bl])
                showCalibrationStep(pad: "pad:8,2", tap: 3, of: 10, instruction: "In-key layout: tap the bottom row, left to right", captured: note)
            } else {
                finishCalibration(cal)
            }
            return "pad:1,8"
        case .waitingBottomRow(let topRight, var notes):
            guard let last = notes.last, note > last else { return nil }
            notes.append(note)
            if notes.count == 8 {
                calibrationPhase = .waitingAboveBottomLeft(topRightNote: topRight, bottomRow: notes)
                showCalibrationStep(pad: "pad:7,1", tap: 10, of: 10, instruction: "Tap the pad above the bottom-left one", captured: note)
            } else {
                calibrationPhase = .waitingBottomRow(topRightNote: topRight, notes: notes)
                showCalibrationStep(pad: "pad:8,\(notes.count + 1)", tap: notes.count + 2, of: 10, instruction: "Tap the next pad in the bottom row", captured: note)
            }
            return "pad:8,\(notes.count)"
        case .waitingAboveBottomLeft(let topRight, let bottomRow):
            if let cal = NoteCalibration(bottomRow: bottomRow, aboveBottomLeftNote: note, topRightNote: topRight) {
                finishCalibration(cal)
            } else {
                // A missed or out-of-order tap: start over rather than keep a wrong map.
                appendEvent(source: "Proxy", kind: "calibration", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Calibration taps did not fit one layout; starting again")
                calibrationPhase = .waitingBottomLeft
                showCalibrationStep(pad: "pad:8,1", tap: 1, of: 2, instruction: "Those taps did not fit one layout. Start again: tap the bottom-left pad", captured: nil)
            }
            return "pad:7,1"
        case .idle:
            // The calibrated layout describes Note view only; Chord and Step notes, or notes
            // arriving while the view is unknown, cannot be placed on a pad with certainty.
            guard isNoteView, let cal = noteCalibration else { return nil }
            let pads = cal.pads(forNote: note)
            for p in pads {
                calibratedHeldPads.insert(p)
            }
            // In-key layouts repeat notes across rows, and the note cannot say which copy was
            // played; prefer the pad the current step asks for so the drill can advance.
            let wanted = liveStep?.controls ?? []
            return pads.first(where: { wanted.contains($0) }) ?? pads.first
        }
    }

    private func showCalibrationStep(pad: String, tap: Int, of total: Int, instruction: String, captured: UInt8?) {
        let step = SequenceStep(
            index: 1,
            instruction: "Calibration \(tap)/\(total): \(instruction)",
            action: "press",
            hold: [],
            controls: [pad],
            expectedColor: "cyan",
            expectedOled: nil,
            expectedText: captured.map { "Last tap: \(MIDINote.name($0)) (\($0))" } ?? "Tap pads in Note view",
            completed: false,
            observed: false
        )
        sequence = TutorSequence(title: "Note Calibration", autoAdvance: false, currentIndex: 0, steps: [step])
        syncTargetFromSequence()
    }

    private func finishCalibration(_ cal: NoteCalibration) {
        noteCalibration = cal
        saveCalibration(cal)
        calibrationPhase = .idle
        sequence = nil
        target = Target()
        appendEvent(source: "Proxy", kind: "calibration", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Calibrated Note view (\(cal.layoutGuess))")
    }

    private var calibrationFileURL: URL {
        runtimeDirectory.appendingPathComponent("note-calibration.json")
    }

    private func loadSavedCalibration() {
        guard let data = try? Data(contentsOf: calibrationFileURL),
              let cal = try? JSONDecoder().decode(NoteCalibration.self, from: data) else {
            return
        }
        noteCalibration = cal
    }

    private func saveCalibration(_ cal: NoteCalibration) {
        guard persistsCalibration else { return }
        if let data = try? JSONEncoder().encode(cal) {
            try? data.write(to: calibrationFileURL)
        }
    }

    private func clearSavedCalibration() {
        guard persistsCalibration else { return }
        try? FileManager.default.removeItem(at: calibrationFileURL)
    }

    func handleSocketLine(_ line: String) async -> SocketReply {
        if let routed = routeDeviceCommand(line) {
            return .once(routed)
        }
        switch Command.parse(line, catalog: activeCatalog) {
        case .failure(let error):
            return .once(.error(error.localizedDescription))
        case .success(.watch(let sinceSeq, let maxCount)):
            let backfill: [String]
            if let sinceSeq {
                backfill = events.filter { $0.seq > sinceSeq }.reversed().map { encodeEventLine($0) }
            } else {
                backfill = []
            }
            return .stream(initialLines: backfill, maxEvents: maxCount) { [weak self] client in
                self?.streamSubscribers.append(client)
            }
        case .success:
            return .once(await handleAsync(line))
        }
    }

    /// Synchronous handler for commands that don't require awaiting a hardware SysEx reply.
    func handle(_ line: String) -> Response {
        if let routed = routeDeviceCommand(line) {
            return routed
        }
        switch Command.parse(line, catalog: activeCatalog) {
        case .failure(let error):
            return .error(error.localizedDescription)
        case .success(let command):
            return handleSync(command)
        }
    }

    func handleAsync(_ line: String) async -> Response {
        if let routed = routeDeviceCommand(line) {
            return routed
        }
        switch Command.parse(line, catalog: activeCatalog) {
        case .failure(let error):
            return .error(error.localizedDescription)
        case .success(let command):
            switch command {
            case .identity:
                return await queryIdentity()
            case .globalSettings:
                return await queryGlobalSettings()
            case .globalSet(let pairs):
                return await guardedGlobalSet(pairs)
            case .project(let slot):
                return await queryProject(slot: slot)
            case .projectPad(let slot, let padID, let patch):
                return await guardedProjectPad(slot: slot, padID: padID, patch: patch)
            case .projectStrip(let slot, let strip, let patch):
                return await guardedProjectStrip(slot: slot, strip: strip, patch: patch)
            case .backup(let allSlots):
                return await runBackup(allSlots: allSlots)
            case .manual(.fetch(let path)):
                do {
                    try await manual.fetch(from: path)
                    return .json(manual.statusJSON())
                } catch {
                    return .error(error.localizedDescription)
                }
            default:
                return handleSync(command)
            }
        }
    }

    private func handleSync(_ command: Command) -> Response {
        switch command {
        case .highlight(let id, let instruction):
            guard let normalized = activeCatalog.normalize(id) else { return .error("unknown control ID: \(id)") }
            sequence = nil
            target = Target(id: normalized, instruction: instruction ?? activeCatalog.instruction(for: normalized))
            return .ok

        case .show(let step):
            let seq = TutorSequence(title: step.instruction, autoAdvance: false, currentIndex: 0, steps: [step])
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .seqStart(let title, let autoAdvance):
            let seq = TutorSequence(title: title, autoAdvance: autoAdvance, currentIndex: 0, steps: [])
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .seqAdd(var step):
            var seq = sequence ?? TutorSequence(title: "GUIDED SEQUENCE", autoAdvance: false, currentIndex: 0, steps: [])
            step.index = seq.steps.count + 1
            seq.steps.append(step)
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .seqReplace(let oneBasedIndex, var step):
            guard var seq = sequence else { return .error("no active sequence") }
            let idx = oneBasedIndex - 1
            guard seq.steps.indices.contains(idx) else {
                return .error("step out of range (1..\(seq.steps.count))")
            }
            step.index = oneBasedIndex
            step.completed = seq.steps[idx].completed
            seq.steps[idx] = step
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .seqRemove(let oneBasedIndex):
            guard var seq = sequence else { return .error("no active sequence") }
            let idx = oneBasedIndex - 1
            guard seq.steps.indices.contains(idx) else {
                return .error("step out of range (1..\(seq.steps.count))")
            }
            seq.steps.remove(at: idx)
            if seq.steps.isEmpty {
                sequence = nil
                syncTargetFromSequence()
                return .ok
            }
            seq.renumber()
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .step(let oneBasedIndex):
            guard var seq = sequence else { return .error("no active sequence") }
            let idx = oneBasedIndex - 1
            guard seq.steps.indices.contains(idx) else {
                return .error("step out of range (1..\(seq.steps.count))")
            }
            for i in 0..<idx {
                seq.steps[i].completed = true
            }
            seq.currentIndex = idx
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .nextStep:
            guard var seq = sequence else { return .error("no active sequence") }
            if seq.steps.indices.contains(seq.currentIndex) {
                seq.steps[seq.currentIndex].completed = true
            }
            if seq.currentIndex + 1 < seq.steps.count {
                seq.currentIndex += 1
            }
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .prevStep:
            guard var seq = sequence else { return .error("no active sequence") }
            if seq.currentIndex > 0 {
                seq.currentIndex -= 1
                seq.steps[seq.currentIndex].completed = false
            }
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .clear:
            sequence = nil
            target = Target()
            screenMarkers = []
            hideManual(byUser: false)
            return .ok

        case .manual(let command):
            do {
                return try handleManual(command)
            } catch {
                return .error(error.localizedDescription)
            }

        case .point(let request):
            let number = request.add ? (screenMarkers.last?.number ?? 0) + 1 : 1
            if request.add && screenMarkers.count >= PointerResolution.maxMarkers {
                return .error("at most \(PointerResolution.maxMarkers) screen markers; run `point clear` first")
            }
            switch PointerResolution.resolve(request, number: number, environment: screenEnvironment, catalog: activeCatalog) {
            case .failure(let err):
                return .error(err.localizedDescription)
            case .success(let marker):
                screenMarkers = request.add ? screenMarkers + [marker] : [marker]
                return .json(["screenMarkers": screenMarkers.map { $0.jsonObject() }])
            }

        case .pointClear:
            screenMarkers = []
            return .ok

        case .windows(let query):
            var list = screenEnvironment.windows()
            if let query {
                if let id = Int(query) {
                    list = list.filter { $0.id == id }
                } else {
                    list = list.filter { $0.owner.lowercased().contains(query.lowercased()) }
                }
            }
            return .json(list.map { $0.jsonObject(scale: screenEnvironment.screen(bestFor: $0.bounds)?.scale) })

        case .target:
            return .json(["id": target.id, "instruction": target.instruction])

        case .state, .status:
            return .json(stateJSON())

        case .events(let sinceSeq):
            let filtered: [APC64Event]
            if let sinceSeq {
                filtered = events.filter { $0.seq > sinceSeq }.reversed()
            } else {
                filtered = Array(events.prefix(50).reversed())
            }
            return .json([
                "latestSeq": nextSeq - 1,
                "events": filtered.map { $0.jsonObject() },
            ])

        case .activity:
            return .json(Array(events.prefix(20)).map { $0.jsonObject() })

        case .claim:
            guard claimDAWMode() else { return .error("no APC64 DAW destination connected") }
            return .ok

        case .release:
            _ = releaseDAWMode()
            return .ok

        case .mode(let mode):
            if let blocked = standaloneBlock { return blocked }
            guard let transport, transport.sendSysEx(APC64Protocol.padModeRequest(mode), portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            // Hardware obeys pad-mode request without echoing it back, so update local state
            enterDeviceMode(mode, requestedByHost: true)
            appendEvent(source: "Proxy", kind: "mode", controlId: mode.controlID, channel: nil, note: nil, controller: nil, value: Int(mode.rawValue), mode: mode.cliName, message: "MODE → \(mode.displayName)")
            return .ok

        case .oled(let row, let text):
            if let blocked = standaloneBlock { return blocked }
            guard let transport, transport.sendSysEx(APC64Protocol.oledText(row: row, text: text), portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            oledLines[Int(row)] = String(text.prefix(14))
            return .ok

        case .oledColor(let color):
            if let blocked = standaloneBlock { return blocked }
            guard let transport, transport.sendChannelMIDI(APC64Protocol.oledBacklight(color: color), portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            return .ok

        case .led(let controlID, let color, let behavior):
            if let blocked = standaloneBlock { return blocked }
            let resolvedID = ControlID.normalize(controlID) ?? controlID
            guard let msg = APC64Protocol.controlLEDMessage(id: resolvedID, color: color, behavior: behavior) else {
                return .error("control has no addressable DAW LED: \(controlID)")
            }
            guard let transport, transport.sendChannelMIDI(msg, portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            if color == 0 {
                appLEDs[resolvedID] = nil
            } else {
                appLEDs[resolvedID] = LEDCommand(color: color, behavior: behavior)
            }
            return .ok

        case .ledClear:
            if let blocked = standaloneBlock { return blocked }
            guard let transport else { return .error("no APC64 DAW destination connected") }
            var sentAny = false
            for note: UInt8 in 0...126 {
                if transport.sendChannelMIDI([0x90, note, 0x00], portHint: "DAW") {
                    sentAny = true
                }
            }
            if sentAny { appLEDs.removeAll() }
            return sentAny ? .ok : .error("no APC64 DAW destination connected")

        case .stripLED(let strip, let mode, let color, let value):
            if let blocked = standaloneBlock { return blocked }
            guard let transport else { return .error("no APC64 DAW destination connected") }
            guard let modeMsg = APC64Protocol.stripLEDModeMessage(strip: strip, mode: mode),
                  transport.sendChannelMIDI(modeMsg, portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            stripLEDModes[strip] = mode
            if let color, let colorMsg = APC64Protocol.stripLEDColorMessage(strip: strip, color: color) {
                _ = transport.sendChannelMIDI(colorMsg, portHint: "DAW")
                stripLEDColors[strip] = color
            }
            if let value, let posMsg = APC64Protocol.stripPositionMessage(strip: strip, value14Bit: value) {
                _ = transport.sendChannelMIDI(posMsg, portHint: "DAW")
                stripValues[strip] = Double(value) / 16383.0
            }
            return .ok

        case .writeGlobalHex(let rawBytes):
            let settings = APC64GlobalSettings(rawBytes: rawBytes)
            guard let transport, transport.sendSysEx(APC64Protocol.encodeGlobalSettings(settings), portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            globalSettings = settings
            return .ok

        case .writeProjectHex(let slot, let rawBytes):
            let project = APC64Project(slot: slot, rawBytes: rawBytes)
            guard let transport, transport.sendSysEx(APC64Protocol.encodeProject(project), portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            cachedProjects[slot] = project
            return .ok

        case .rawMIDI(let bytes, let portHint):
            guard let transport, transport.sendChannelMIDI(bytes, portHint: portHint) else {
                return .error("no APC64 destination connected")
            }
            return .ok

        case .rawSysEx(let bytes):
            guard let transport, transport.sendSysEx(bytes, portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            return .ok

        case .calibrateStart:
            calibrationPhase = .waitingBottomLeft
            calibratedHeldPads.removeAll()
            showCalibrationStep(pad: "pad:8,1", tap: 1, of: 2, instruction: "Tap the bottom-left pad in Note view", captured: nil)
            return .json(["phase": "waiting-bottom-left"])

        case .calibrateSet(let bl, let tr):
            let cal = NoteCalibration(bottomLeftNote: bl, topRightNote: tr)
            noteCalibration = cal
            calibrationPhase = .idle
            saveCalibration(cal)
            return .json(cal.jsonObject())

        case .calibrateClear:
            noteCalibration = nil
            calibrationPhase = .idle
            calibratedHeldPads.removeAll()
            clearSavedCalibration()
            return .ok

        case .watch:
            return .error("watch requires streaming socket connection")

        case .identity, .globalSettings, .globalSet, .project, .projectPad, .projectStrip, .backup:
            return .error("async query required")
        }
    }

    private func writeBackupFile(label: String, bytes: [UInt8]) -> URL? {
        try? FileManager.default.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = backupsDirectory.appendingPathComponent("\(stamp)-\(label).bin")
        do {
            try Data(bytes).write(to: url)
            return url
        } catch {
            return nil
        }
    }

    private func readGlobalSettingsRaw() async -> APC64GlobalSettings? {
        guard let transport, transport.sendSysEx(APC64Protocol.globalSettingsReadRequest(), portHint: "DAW") else {
            return nil
        }
        return await awaitWithTimeout(seconds: sysexTimeoutSeconds) { continuation in
            self.globalWaiters.append(continuation)
        } onTimeout: {
            let pending = self.globalWaiters
            self.globalWaiters.removeAll()
            pending.forEach { $0.resume(returning: nil) }
        }
    }

    private func readProjectRaw(slot: UInt8) async -> APC64Project? {
        guard let transport, transport.sendSysEx(APC64Protocol.projectReadRequest(slot: slot), portHint: "DAW") else {
            return nil
        }
        return await awaitWithTimeout(seconds: sysexTimeoutSeconds) { continuation in
            self.projectWaiters[slot, default: []].append(continuation)
        } onTimeout: {
            let pending = self.projectWaiters.removeValue(forKey: slot) ?? []
            pending.forEach { $0.resume(returning: nil) }
        }
    }

    private func guardedGlobalSet(_ pairs: [KeyValuePair]) async -> Response {
        guard let transport else { return .error("no APC64 DAW destination connected") }
        guard let original = await readGlobalSettingsRaw() else {
            return .error("failed to read current global settings before write")
        }
        var updated = original
        for pair in pairs {
            if case .failure(let err) = updated.applySetting(key: pair.key, value: pair.value) {
                return .error(err.localizedDescription)
            }
        }
        guard let backupURL = writeBackupFile(label: "global", bytes: original.rawBytes) else {
            return .error("failed to write global settings backup before write")
        }

        guard transport.sendSysEx(APC64Protocol.encodeGlobalSettings(updated), portHint: "DAW") else {
            return .error("failed to send global settings SysEx")
        }
        guard let readBack = await readGlobalSettingsRaw() else {
            _ = transport.sendSysEx(APC64Protocol.encodeGlobalSettings(original), portHint: "DAW")
            return .error("read-back timed out; rolled back global settings from \(backupURL.path)")
        }
        guard readBack.rawBytes == updated.rawBytes else {
            _ = transport.sendSysEx(APC64Protocol.encodeGlobalSettings(original), portHint: "DAW")
            return .error("read-back verification mismatch; rolled back global settings from \(backupURL.path)")
        }

        globalSettings = readBack
        var obj = readBack.jsonObject()
        obj["backupPath"] = backupURL.path
        obj["verified"] = true
        return .json(obj)
    }

    private func guardedProjectPad(slot: UInt8, padID: String, patch: ProjectPadPatch) async -> Response {
        guard let mapped = APC64Protocol.controlIDToDAWNote(padID), mapped.note < 64 else {
            return .error("invalid pad ID: \(padID)")
        }
        return await guardedProjectMutation(slot: slot) { project in
            project.patchPad(hardwareIndex: Int(mapped.note), patch: patch)
        }
    }

    private func guardedProjectStrip(slot: UInt8, strip: Int, patch: ProjectStripPatch) async -> Response {
        await guardedProjectMutation(slot: slot) { project in
            project.patchStrip(stripNumber: strip, patch: patch)
        }
    }

    private func guardedProjectMutation(slot: UInt8, mutate: (inout APC64Project) -> Void) async -> Response {
        guard let transport else { return .error("no APC64 DAW destination connected") }
        guard let original = await readProjectRaw(slot: slot) else {
            return .error("failed to read project slot \(slot) before write")
        }
        guard let backupURL = writeBackupFile(label: "project-slot-\(slot)", bytes: original.rawBytes) else {
            return .error("failed to write project slot \(slot) backup before write")
        }

        var updated = original
        mutate(&updated)

        guard transport.sendSysEx(APC64Protocol.encodeProject(updated), portHint: "DAW") else {
            return .error("failed to send project slot \(slot) SysEx")
        }
        guard let readBack = await readProjectRaw(slot: slot) else {
            _ = transport.sendSysEx(APC64Protocol.encodeProject(original), portHint: "DAW")
            return .error("read-back timed out; rolled back project slot \(slot) from \(backupURL.path)")
        }
        guard readBack.rawBytes == updated.rawBytes else {
            _ = transport.sendSysEx(APC64Protocol.encodeProject(original), portHint: "DAW")
            return .error("read-back verification mismatch; rolled back project slot \(slot) from \(backupURL.path)")
        }

        cachedProjects[slot] = readBack
        var obj = readBack.jsonObject()
        obj["backupPath"] = backupURL.path
        obj["verified"] = true
        return .json(obj)
    }

    private func runBackup(allSlots: Bool) async -> Response {
        var saved: [String: String] = [:]
        if let gs = await readGlobalSettingsRaw(), let url = writeBackupFile(label: "global", bytes: gs.rawBytes) {
            saved["global"] = url.path
        }
        let slots: [UInt8] = allSlots ? Array(0...24) : [0]
        for slot in slots {
            if let proj = await readProjectRaw(slot: slot),
               let url = writeBackupFile(label: "project-slot-\(slot)", bytes: proj.rawBytes) {
                saved["slot:\(slot)"] = url.path
            }
        }
        guard !saved.isEmpty else {
            return .error("backup failed: no replies from APC64")
        }
        return .json(["backups": saved, "count": saved.count])
    }

    private func queryIdentity() async -> Response {
        guard let transport, transport.sendSysEx(APC64Protocol.identityRequest, portHint: "DAW") else {
            if let cached = identity {
                return .json(["firmware": cached.firmware, "serial": cached.serial, "cached": true])
            }
            return .error("no APC64 DAW destination connected")
        }
        let reply = await awaitWithTimeout(seconds: 1.5) { continuation in
            self.identityWaiters.append(continuation)
        } onTimeout: {
            let pending = self.identityWaiters
            self.identityWaiters.removeAll()
            pending.forEach { $0.resume(returning: nil) }
        }
        if let reply {
            return .json(["firmware": reply.firmware, "serial": reply.serial, "cached": false])
        }
        return .error("timed out waiting for APC64 identity reply")
    }

    private func queryGlobalSettings() async -> Response {
        guard let transport, transport.sendSysEx(APC64Protocol.globalSettingsReadRequest(), portHint: "DAW") else {
            if let cached = globalSettings {
                var obj = cached.jsonObject()
                obj["cached"] = true
                return .json(obj)
            }
            return .error("no APC64 DAW destination connected")
        }
        let reply = await awaitWithTimeout(seconds: 1.5) { continuation in
            self.globalWaiters.append(continuation)
        } onTimeout: {
            let pending = self.globalWaiters
            self.globalWaiters.removeAll()
            pending.forEach { $0.resume(returning: nil) }
        }
        if let reply {
            var obj = reply.jsonObject()
            obj["cached"] = false
            return .json(obj)
        }
        return .error("timed out waiting for APC64 global settings reply")
    }

    private func queryProject(slot: UInt8) async -> Response {
        guard let transport, transport.sendSysEx(APC64Protocol.projectReadRequest(slot: slot), portHint: "DAW") else {
            if let cached = cachedProjects[slot] {
                var obj = cached.jsonObject()
                obj["cached"] = true
                return .json(obj)
            }
            return .error("no APC64 DAW destination connected")
        }
        let reply = await awaitWithTimeout(seconds: 2.0) { continuation in
            self.projectWaiters[slot, default: []].append(continuation)
        } onTimeout: {
            let pending = self.projectWaiters.removeValue(forKey: slot) ?? []
            pending.forEach { $0.resume(returning: nil) }
        }
        if let reply {
            var obj = reply.jsonObject()
            obj["cached"] = false
            return .json(obj)
        }
        return .error("timed out waiting for APC64 project slot \(slot) reply")
    }

    private func awaitWithTimeout<T>(
        seconds: Double,
        register: @escaping (CheckedContinuation<T?, Never>) -> Void,
        onTimeout: @escaping @MainActor () -> Void
    ) async -> T? {
        await withCheckedContinuation { continuation in
            register(continuation)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                onTimeout()
            }
        }
    }

    private func syncTargetFromSequence() {
        defer { refreshStepLights() }
        if let sequence, sequence.isFinished {
            target = Target(id: "none", instruction: "Done: \(sequence.title)")
            return
        }
        guard let step = sequence?.currentStep else {
            target = Target()
            return
        }
        let primaryID = step.controls.first ?? step.hold.first ?? "none"
        target = Target(id: primaryID, instruction: step.instruction)
    }

    private func checkSequenceObservation(triggeredControl: String?, modeControl: String?) {
        guard var seq = sequence, seq.steps.indices.contains(seq.currentIndex) else { return }
        let step = seq.steps[seq.currentIndex]
        let holdsSatisfied = step.hold.allSatisfy { activeHeldControls.contains($0) }
        guard holdsSatisfied else { return }

        let matched: Bool
        if step.controls.isEmpty {
            matched = !step.hold.isEmpty
        } else if let triggeredControl, step.controls.contains(triggeredControl) {
            matched = true
        } else if let modeControl, step.controls.contains(modeControl) {
            matched = true
        } else {
            matched = false
        }

        guard matched else { return }
        acknowledge(triggeredControl.flatMap { step.controls.contains($0) ? $0 : nil } ?? modeControl ?? step.controls.first ?? step.hold.first)
        seq.steps[seq.currentIndex].observed = true
        if seq.autoAdvance {
            seq.steps[seq.currentIndex].completed = true
            if seq.currentIndex + 1 < seq.steps.count {
                seq.currentIndex += 1
            }
        }
        sequence = seq
        syncTargetFromSequence()
    }

    private func acknowledge(_ control: String?) {
        acknowledgedControl = control
        acknowledgementReset?.cancel()
        let seconds = acknowledgementSeconds
        acknowledgementReset = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.acknowledgedControl = nil
        }
    }

    func apc64StateJSON() -> [String: Any] {
        var stripDict: [String: Double] = [:]
        for (k, v) in stripValues {
            stripDict["\(k)"] = (v * 1000).rounded() / 1000
        }
        var oledDict: [String: String] = [:]
        for (k, v) in oledLines {
            oledDict["\(k)"] = v
        }
        var obj: [String: Any] = [
            "connected": isConnected,
            "ownership": ownership.rawValue,
            "dawModeActive": dawModeActive,
            "currentMode": deviceMode?.cliName ?? "unknown",
            "shiftHeld": heldControls.contains("shift"),
            "heldControls": Array(allHeldControlsForHUD).sorted(),
            "heldNotes": heldNotes.map(Int.init).sorted(),
            "chordTrail": chordTrail,
            "stripValues": stripDict,
            "oledLines": oledDict,
            "target": ["id": target.id, "instruction": target.instruction],
            "sourceCount": sourceCount,
            "destinationCount": destinationCount,
            "inputPorts": inputPorts,
            "outputPorts": outputPorts,
            "latestSeq": nextSeq - 1,
            "recentEvents": Array(events.prefix(20)).map { $0.jsonObject() },
        ]
        if let currentChord {
            obj["currentChord"] = currentChord.jsonObject()
        }
        if let noteCalibration {
            obj["noteCalibration"] = noteCalibration.jsonObject()
        }
        if let sequence {
            obj["sequence"] = sequence.jsonObject()
        }
        if !screenMarkers.isEmpty {
            obj["screenMarkers"] = screenMarkers.map { $0.jsonObject() }
        }
        if let manualView {
            obj["manualPage"] = manualView.jsonObject()
        }
        let lights = deviceLights
        if !lights.isEmpty {
            obj["deviceLights"] = lights.mapValues { light -> [String: Any] in
                ["rgb": light.hex, "behavior": Int(light.behavior), "source": light.source.rawValue]
            }
        }
        if let identity {
            obj["firmware"] = identity.firmware
            obj["serial"] = identity.serial
        }
        if let globalSettings {
            obj["globalSettings"] = globalSettings.jsonObject()
        }
        return obj
    }
}


// MARK: - Active device

extension OverlayModel {
    /// Control IDs and colours of the active device.
    var activeCatalog: DeviceCatalog {
        activeDevice == .launchpad ? LaunchpadDevice.catalog : APC64Device.catalog
    }

    /// Faceplate of the active device.
    var activeFaceplate: FaceplateGeometry {
        activeDevice == .launchpad ? LaunchpadDevice.faceplate : APC64Faceplate()
    }

    /// Controls physically held on the active device (Note-view calibration adds pads separately).
    var activeHeldControls: Set<String> {
        activeDevice == .launchpad ? launchpad.heldControls : heldControls
    }

    /// Whether the active device is showing a Note layout, where calibrated pad mapping applies.
    var isNoteView: Bool {
        activeDevice == .launchpad ? launchpad.layout == .note : deviceMode == .note
    }

    /// The active device's last viewed guide page. Layout files written before per-device
    /// pages existed recorded APC64 pages only, so their single page applies to the APC64.
    var savedManualPage: Int? {
        uiState.state.manualPages?[activeDevice.rawValue] ?? (activeDevice == .apc64 ? uiState.state.manualPage : nil)
    }

    var activeIsConnected: Bool {
        activeDevice == .launchpad ? launchpad.isConnected : isConnected
    }

    /// Lights the HUD mirrors for the active device.
    var deviceLights: [String: DeviceLight] {
        activeDevice == .launchpad ? launchpad.deviceLights : apc64DeviceLights
    }

    func stateJSON() -> [String: Any] {
        var obj = apc64StateJSON()
        obj["device"] = activeDevice.rawValue
        guard activeDevice == .launchpad else { return obj }
        for key in ["dawModeActive", "stripValues", "oledLines", "serial", "globalSettings", "sourceCount", "destinationCount", "firmware"] {
            obj[key] = nil
        }
        obj.merge(launchpad.stateJSON()) { _, new in new }
        obj["heldControls"] = Array(allHeldControlsForHUD).sorted()
        obj["shiftHeld"] = launchpad.heldControls.contains("shift")
        return obj
    }

    /// Handles `device` and, while the Launchpad is active, its device commands. Returns
    /// `nil` for commands the shared parser handles.
    func routeDeviceCommand(_ line: String) -> Response? {
        let args = Command.arguments(from: line)
        guard let name = args.first else { return nil }
        if name == "device" {
            return handleDeviceCommand(Array(args.dropFirst()))
        }
        guard activeDevice == .launchpad else { return nil }
        if LaunchpadCommand.apc64Only.contains(name) {
            return .error("\(name) is an APC64 command; the active device is the Launchpad Pro MK3 (run `device apc64` to switch)")
        }
        switch LaunchpadCommand.parse(args) {
        case .failure(let error)?:
            return .error(error.localizedDescription)
        case .success(let command)?:
            return launchpad.handle(command)
        case nil:
            return nil
        }
    }

    private func handleDeviceCommand(_ args: [String]) -> Response {
        guard !args.isEmpty else {
            return .json([
                "device": activeDevice.rawValue,
                "devices": ControllerKind.allCases.map { kind -> [String: Any] in
                    ["device": kind.rawValue, "name": kind.displayName, "connected": isConnected(kind)]
                },
            ])
        }
        guard args.count == 1, let kind = ControllerKind.parse(args[0]) else {
            return .error("usage: device [apc64|launchpad]")
        }
        switchDevice(to: kind, byUser: true)
        return .json(["device": activeDevice.rawValue, "connected": activeIsConnected])
    }

    func isConnected(_ kind: ControllerKind) -> Bool {
        kind == .launchpad ? launchpad.isConnected : isConnected
    }

    /// Makes `kind` the active device: the previous one is released back to standalone use,
    /// device-specific cues and the manual page close, and the new one is taken over when it
    /// is the APC64 (the Launchpad stays observe-only until `claim`).
    func switchDevice(to kind: ControllerKind, byUser: Bool) {
        guard kind != activeDevice else {
            if byUser { uiState.update { $0.activeDevice = kind.rawValue } }
            return
        }
        switch activeDevice {
        case .apc64:
            if ownership == .activeDAW || ownership == .standalone { releaseDAWMode() }
        case .launchpad:
            launchpad.release()
        }
        activeDevice = kind
        sequence = nil
        target = Target()
        heldNotes.removeAll()
        currentChord = nil
        calibratedHeldPads.removeAll()
        hideManual(byUser: false)
        if byUser {
            uiState.update { $0.activeDevice = kind.rawValue }
        }
        if kind == .apc64, autoClaimDAW, isConnected, ownership != .activeDAW {
            claimDAWMode()
        }
        appendEvent(source: "Proxy", kind: "device", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: kind.rawValue, message: "Device → \(kind.shortName)")
    }

    /// One device at a time: when the active device is not connected and the other one is,
    /// switch to it. With both (or neither) connected the current choice stands.
    func selectConnectedDevice() {
        let other: ControllerKind = activeDevice == .apc64 ? .launchpad : .apc64
        if !isConnected(activeDevice), isConnected(other) {
            switchDevice(to: other, byUser: false)
        }
    }
}

extension OverlayModel: ControllerSessionHooks {
    func recordEvent(source: String, kind: String, controlId: String?, channel: Int?, note: Int?, controller: Int?, value: Int?, mode: String?, message: String) {
        guard activeDevice == .launchpad || kind == "ownership" else { return }
        appendEvent(source: source, kind: kind, controlId: controlId, channel: channel, note: note, controller: controller, value: value, mode: mode, message: message)
    }

    func musicalNoteOn(_ note: UInt8) -> String? {
        guard activeDevice == .launchpad else { return nil }
        heldNotes.insert(note)
        updateChordState()
        return handleIncomingNoteOnForCalibrationAndPads(note)
    }

    func musicalNoteOff(_ note: UInt8) -> String? {
        guard activeDevice == .launchpad else { return nil }
        heldNotes.remove(note)
        updateChordState()
        guard let cal = noteCalibration else { return nil }
        let pads = cal.pads(forNote: note)
        pads.forEach { calibratedHeldPads.remove($0) }
        return isNoteView ? pads.first : nil
    }

    func observe(control: String?, modeControl: String?) {
        guard activeDevice == .launchpad else { return }
        checkSequenceObservation(triggeredControl: control, modeControl: modeControl)
    }

    func deviceConnectionChanged() {
        selectConnectedDevice()
    }
}

// MARK: - HUD summary

/// What the HUD's device panel and status badge show for the active device.
struct HUDDeviceInfo: Equatable {
    enum Status: Equatable {
        case offline, observing, hosting
    }

    var name: String
    var modeName: String?
    var modeControlID: String?
    var ownershipLabel: String
    var status: Status
    var ports: String
    var firmware: String?
}

extension OverlayModel {
    var hudDeviceInfo: HUDDeviceInfo {
        switch activeDevice {
        case .apc64:
            let status: HUDDeviceInfo.Status = ownership == .offline ? .offline : (ownership == .activeDAW ? .hosting : .observing)
            return HUDDeviceInfo(
                name: "APC64",
                modeName: deviceMode?.displayName,
                modeControlID: deviceMode?.controlID,
                ownershipLabel: ownership.badgeLabel,
                status: status,
                ports: "\(sourceCount) IN · \(destinationCount) OUT",
                firmware: identity?.firmware
            )
        case .launchpad:
            let lp = launchpad
            let label: String
            let status: HUDDeviceInfo.Status
            if !lp.isConnected {
                label = "OFFLINE"
                status = .offline
            } else if lp.isProgrammer {
                label = "PROGRAMMER"
                status = .hosting
            } else if lp.ownership == .daw {
                label = "DAW MODE"
                status = .hosting
            } else {
                label = "OBSERVING"
                status = .observing
            }
            return HUDDeviceInfo(
                name: "LAUNCHPAD PRO",
                modeName: lp.layout.map { $0.cliName.replacingOccurrences(of: "-", with: " ").uppercased() },
                modeControlID: lp.layout?.modeButton,
                ownershipLabel: label,
                status: status,
                ports: "\(lp.inputPorts.count) IN · \(lp.outputPorts.count) OUT",
                firmware: lp.firmware
            )
        }
    }
}
