import AppKit
import CoreAudio
import Foundation
import Observation

/// Estado completo del mezclador y las acciones que ofrece la interfaz.
/// Se usa siempre desde el hilo principal.
@Observable
public final class MixerModel {
    // MARK: Lo que ve la interfaz

    public struct DeviceRow: Identifiable, Equatable {
        public let device: OutputDevice
        public var isSelected: Bool
        /// El dispositivo activo que el sistema usa como salida por defecto (el que mueven las teclas).
        public var isPrimary: Bool
        public var volume: Float
        public var isMuted: Bool
        public var id: String { device.uid }

        public init(device: OutputDevice, isSelected: Bool, isPrimary: Bool, volume: Float, isMuted: Bool) {
            self.device = device
            self.isSelected = isSelected
            self.isPrimary = isPrimary
            self.volume = volume
            self.isMuted = isMuted
        }
    }

    public struct InputRow: Identifiable, Equatable {
        public let device: InputDevice
        public var isSelected: Bool
        public var volume: Float
        public var isMuted: Bool
        public var id: String { device.uid }

        public init(device: InputDevice, isSelected: Bool, volume: Float, isMuted: Bool) {
            self.device = device
            self.isSelected = isSelected
            self.volume = volume
            self.isMuted = isMuted
        }
    }

    public struct AppRow: Identifiable, Equatable {
        public let identity: AppIdentity
        public var volume: Float
        public var isMuted: Bool
        public var isActive: Bool
        public var isIgnored: Bool
        /// UID del dispositivo de salida fijado para esta app, o `nil` si sigue la salida general.
        public var outputDeviceUID: String?
        public var id: String { identity.key }

        public init(
            identity: AppIdentity,
            volume: Float,
            isMuted: Bool,
            isActive: Bool,
            isIgnored: Bool,
            outputDeviceUID: String? = nil
        ) {
            self.identity = identity
            self.volume = volume
            self.isMuted = isMuted
            self.isActive = isActive
            self.isIgnored = isIgnored
            self.outputDeviceUID = outputDeviceUID
        }
    }

    public enum AudioAccess: Equatable {
        /// Todavía no ha hecho falta comprobarlo.
        case notChecked
        /// Se está comprobando que el sistema entrega audio.
        case checking
        case granted
        /// No llega audio: falta el permiso de grabación de audio del sistema.
        case missing
    }

    public private(set) var devices: [DeviceRow] = []
    public private(set) var inputDevices: [InputRow] = []
    public private(set) var apps: [AppRow] = []
    public var selectedInput: InputRow? { inputDevices.first(where: \.isSelected) }
    /// Nivel de salida (0…1) de las apps que se están procesando.
    public private(set) var levels: [String: Float] = [:]
    public private(set) var audioAccess: AudioAccess = .notChecked
    public private(set) var lastError: String?

    // MARK: Piezas

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let monitor = ProcessMonitor()
    @ObservationIgnored private let engine = MixerEngine()

    @ObservationIgnored private var available: [OutputDevice] = []
    @ObservationIgnored private var availableInputs: [InputDevice] = []
    @ObservationIgnored private var selectedUIDs: [String] = []

    @ObservationIgnored private var systemListeners: [HALListener] = []
    @ObservationIgnored private var volumeListeners: [AudioObjectID: [HALListener]] = [:]
    @ObservationIgnored private var inputVolumeListeners: [AudioObjectID: [HALListener]] = [:]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    // Teclas de volumen: se sigue al dispositivo principal.
    @ObservationIgnored private var primaryVolumeSeen: Float?
    @ObservationIgnored private var primaryMuteSeen: Bool?
    @ObservationIgnored private var ignorePrimaryChangesUntil = Date.distantPast

    // Actividad reciente y vigilancia del permiso.
    @ObservationIgnored private var lastActive: [String: Date] = [:]
    @ObservationIgnored private var idleSince: [String: Date] = [:]
    @ObservationIgnored private var nextLingerExpiry: Date?
    @ObservationIgnored private var silentSince: [String: Date] = [:]
    @ObservationIgnored private var probeStarted: Date?
    @ObservationIgnored private var signalSeenThisSession = false
    @ObservationIgnored private var isStarted = false

    /// Segundos que una app sigue en la lista tras dejar de sonar.
    private static let lingerSeconds: TimeInterval = 30
    /// Segundos en silencio antes de devolver una cadena al estado de espera.
    private static let rearmAfterSeconds: TimeInterval = 3
    /// Segundos de sonda sin señal, con una app sonando, antes de avisar de que puede faltar el permiso.
    private static let probeTimeout: TimeInterval = 5
    /// Segundos sin señal en una cadena real antes de dudar de un permiso que se daba por bueno.
    private static let silentTapTimeout: TimeInterval = 10

    public init(settings: SettingsStore = SettingsStore()) {
        self.settings = settings
        self.audioAccess = settings.audioAccessConfirmed ? .granted : .notChecked
    }

    /// Rellena la interfaz con datos de ejemplo, sin tocar el audio. Para capturas de pantalla:
    /// el modelo no debe estar arrancado.
    public func showcase(devices: [DeviceRow], inputDevices: [InputRow] = [], apps: [AppRow], levels: [String: Float]) {
        guard !isStarted else { return }
        self.devices = devices
        self.inputDevices = inputDevices
        self.apps = apps
        self.levels = levels
        self.audioAccess = .granted
    }

    // MARK: Ciclo de vida

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        selectedUIDs = settings.selectedDevices

        let devicesChanged: () -> Void = { [weak self] in self?.devicesDidChange() }
        systemListeners = [
            HALListener(HAL.system, PropertyAddress(kAudioHardwarePropertyDevices), handler: devicesChanged),
            HALListener(HAL.system, PropertyAddress(kAudioHardwarePropertyDefaultOutputDevice), handler: devicesChanged),
            HALListener(HAL.system, PropertyAddress(kAudioHardwarePropertyDefaultInputDevice), handler: devicesChanged),
        ].compactMap { $0 }

        // Tras el reposo los dispositivos agregados pueden quedar parados: se rehacen las cadenas.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.engine.apply([])
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.devicesDidChange()
            }
        }

        engine.onError = { [weak self] _, message in self?.lastError = message }
        monitor.onChange = { [weak self] in self?.recompute() }
        monitor.start()

        devicesDidChange()

        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func shutdown() {
        timer?.invalidate()
        timer = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        monitor.stop()
        systemListeners.removeAll()
        volumeListeners.removeAll()
        inputVolumeListeners.removeAll()
        engine.shutdown()
        isStarted = false
    }

    // MARK: Acciones sobre dispositivos

    /// Cambia la salida a este único dispositivo, como el menú Sonido del sistema.
    public func selectOnly(_ uid: String) {
        guard let device = available.first(where: { $0.uid == uid }) else { return }
        selectedUIDs = [uid]
        makeDefault(device)
        selectionDidChange()
    }

    /// Añade o quita un dispositivo del conjunto por el que suena todo a la vez.
    public func toggleSelection(_ uid: String) {
        guard available.contains(where: { $0.uid == uid }) else { return }
        if let index = selectedUIDs.firstIndex(of: uid) {
            guard selectedUIDs.count > 1 else { return }   // siempre queda al menos uno
            selectedUIDs.remove(at: index)
            if index == 0, let next = available.first(where: { $0.uid == selectedUIDs[0] }) {
                makeDefault(next)
            }
        } else {
            selectedUIDs.append(uid)
        }
        selectionDidChange()
    }

    public func setDeviceVolume(_ uid: String, _ value: Float) {
        guard let device = available.first(where: { $0.uid == uid }) else { return }
        writeVolume(VolumeMath.clamp(value), to: device)
        recompute()
    }

    public func setDeviceMuted(_ uid: String, _ muted: Bool) {
        guard let device = available.first(where: { $0.uid == uid }) else { return }
        writeMute(muted, to: device)
        recompute()
    }

    /// Volumen general: el del dispositivo activo que más alto está.
    public var masterVolume: Float {
        VolumeMath.master(of: devices.filter(\.isSelected).map(\.volume))
    }

    /// Mueve todos los dispositivos activos a la vez, conservando la diferencia entre ellos.
    public func setMasterVolume(_ value: Float) {
        let delta = VolumeMath.clamp(value) - masterVolume
        guard abs(delta) > VolumeMath.epsilon else { return }
        for device in selectedDevices {
            writeVolume(VolumeMath.clamp(volume(of: device) + delta), to: device)
        }
        recompute()
    }

    // MARK: Acciones sobre dispositivos de entrada

    /// Cambia el micrófono por defecto del sistema.
    public func selectInput(_ uid: String) {
        guard let device = availableInputs.first(where: { $0.uid == uid }) else { return }
        do {
            try Devices.setDefaultInput(device.id)
        } catch {
            lastError = String(describing: error)
        }
        recompute()
    }

    public func setInputVolume(_ uid: String, _ value: Float) {
        guard let device = availableInputs.first(where: { $0.uid == uid }), device.hasHardwareVolume else { return }
        do {
            try Devices.setVolume(device.id, VolumeMath.clamp(value), scope: kAudioObjectPropertyScopeInput)
        } catch {
            lastError = String(describing: error)
        }
        recompute()
    }

    public func setInputMuted(_ uid: String, _ muted: Bool) {
        guard let device = availableInputs.first(where: { $0.uid == uid }), device.hasHardwareMute else { return }
        do {
            try Devices.setMuted(device.id, muted, scope: kAudioObjectPropertyScopeInput)
        } catch {
            lastError = String(describing: error)
        }
        recompute()
    }

    // MARK: Acciones sobre aplicaciones

    public func setAppVolume(_ key: String, _ value: Float) {
        var volumes = settings.appVolumes
        let clamped = VolumeMath.clamp(value)
        volumes[key] = VolumeMath.isUnity(clamped) ? nil : clamped
        settings.appVolumes = volumes
        recompute()
    }

    public func setAppMuted(_ key: String, _ muted: Bool) {
        var set = settings.mutedApps
        if muted { set.insert(key) } else { set.remove(key) }
        settings.mutedApps = set
        recompute()
    }

    /// Una app ignorada no se toca nunca: suena por la vía normal del sistema.
    public func setAppIgnored(_ key: String, _ ignored: Bool) {
        var set = settings.ignoredApps
        if ignored { set.insert(key) } else { set.remove(key) }
        settings.ignoredApps = set
        recompute()
    }

    /// Fija un dispositivo de salida concreto para esta app, o `nil` para seguir la salida general.
    public func setAppOutput(_ key: String, _ deviceUID: String?) {
        var outputs = settings.appOutputs
        outputs[key] = deviceUID
        settings.appOutputs = outputs
        recompute()
    }

    /// Actualiza los medidores de nivel. La interfaz la llama solo mientras está visible.
    public func refreshLevels() {
        let peaks = engine.takePeaks()
        var updated: [String: Float] = [:]
        for (key, peak) in peaks {
            // Caída suave para que el medidor no parpadee.
            let previous = levels[key] ?? 0
            updated[key] = max(min(peak, 1), previous * 0.8)
        }
        if updated != levels { levels = updated }
    }

    /// Vuelve a comprobar el permiso de audio tras un aviso de que falta.
    public func retryAudioAccess() {
        settings.audioAccessConfirmed = false
        audioAccess = .notChecked
        probeStarted = nil
        silentSince.removeAll()
        recompute()
    }

    /// Resumen del estado interno, para diagnóstico.
    public func diagnostics() -> [String] {
        var lines = ["acceso=\(audioAccess) seleccion=\(selectedUIDs)"]
        for (key, status) in engine.statuses().sorted(by: { $0.key < $1.key }) {
            lines.append("cadena \(key): sonda=\(status.isProbe) frames=\(status.framesRendered) picoEntrada=\(status.inputPeak)")
        }
        if let lastError { lines.append("último error: \(lastError)") }
        return lines
    }

    // MARK: Dispositivos: estado interno

    private var selectedDevices: [OutputDevice] {
        selectedUIDs.compactMap { uid in available.first { $0.uid == uid } }
    }

    private func devicesDidChange() {
        available = Devices.allOutputs()
        availableInputs = Devices.allInputs()

        let alive = Set(available.map(\.id))
        for id in volumeListeners.keys where !alive.contains(id) {
            volumeListeners[id] = nil
        }
        for device in available where volumeListeners[device.id] == nil {
            let uid = device.uid
            volumeListeners[device.id] = Devices.volumeListeners(device.id) { [weak self] in
                self?.volumeDidChange(uid: uid)
            }
        }

        let aliveInputs = Set(availableInputs.map(\.id))
        for id in inputVolumeListeners.keys where !aliveInputs.contains(id) {
            inputVolumeListeners[id] = nil
        }
        for device in availableInputs where inputVolumeListeners[device.id] == nil {
            inputVolumeListeners[device.id] = Devices.volumeListeners(
                device.id, scope: kAudioObjectPropertyScopeInput
            ) { [weak self] in
                self?.recompute()
            }
        }

        reconcileSelection()
        selectionDidChange()
    }

    /// Ajusta la selección a los dispositivos presentes y a la salida por defecto del sistema.
    private func reconcileSelection() {
        let present = Set(available.map(\.uid))
        var selection = selectedUIDs.filter(present.contains)
        let defaultUID = Devices.defaultOutputID().flatMap { id in available.first { $0.id == id }?.uid }

        if let defaultUID {
            if let index = selection.firstIndex(of: defaultUID) {
                selection.remove(at: index)
                selection.insert(defaultUID, at: 0)
            } else {
                // El sistema ha cambiado de salida por su cuenta (p. ej. al conectar unos auriculares).
                selection = [defaultUID]
            }
        } else if selection.isEmpty, let first = available.first {
            selection = [first.uid]
        }
        selectedUIDs = selection
    }

    /// Las teclas de volumen mueven la salida por defecto del sistema. Si entre los activos hay
    /// algún dispositivo con volumen propio, se usa ese como principal para que las teclas funcionen.
    private func preferPrimaryWithHardwareVolume() {
        let selected = selectedDevices
        guard let primary = selected.first, !primary.hasHardwareVolume,
              let better = selected.first(where: \.hasHardwareVolume) else { return }
        selectedUIDs.removeAll { $0 == better.uid }
        selectedUIDs.insert(better.uid, at: 0)
        makeDefault(better)
    }

    private func selectionDidChange() {
        preferPrimaryWithHardwareVolume()
        if settings.selectedDevices != selectedUIDs {
            settings.selectedDevices = selectedUIDs
        }
        if let primary = selectedDevices.first {
            primaryVolumeSeen = volume(of: primary)
            primaryMuteSeen = isMuted(primary)
        } else {
            primaryVolumeSeen = nil
            primaryMuteSeen = nil
        }
        recompute()
    }

    private func makeDefault(_ device: OutputDevice) {
        do {
            try Devices.setDefaultOutput(device.id)
        } catch {
            lastError = String(describing: error)
        }
    }

    // MARK: Volumen de dispositivos

    private func volume(of device: OutputDevice) -> Float {
        if device.hasHardwareVolume, let value = Devices.volume(device.id) { return value }
        return settings.softwareVolumes[device.uid] ?? 1
    }

    private func isMuted(_ device: OutputDevice) -> Bool {
        if device.hasHardwareMute, let muted = Devices.isMuted(device.id) { return muted }
        return settings.softwareMutedDevices.contains(device.uid)
    }

    private func writeVolume(_ value: Float, to device: OutputDevice) {
        if device.uid == selectedUIDs.first {
            // Cambio hecho desde la app: no debe propagarse como si fueran las teclas.
            ignorePrimaryChangesUntil = Date().addingTimeInterval(0.4)
            primaryVolumeSeen = value
        }
        if device.hasHardwareVolume {
            do { try Devices.setVolume(device.id, value) } catch { lastError = String(describing: error) }
        } else {
            var volumes = settings.softwareVolumes
            volumes[device.uid] = VolumeMath.isUnity(value) ? nil : value
            settings.softwareVolumes = volumes
        }
    }

    private func writeMute(_ muted: Bool, to device: OutputDevice) {
        if device.uid == selectedUIDs.first {
            ignorePrimaryChangesUntil = Date().addingTimeInterval(0.4)
            primaryMuteSeen = muted
        }
        if device.hasHardwareMute {
            do { try Devices.setMuted(device.id, muted) } catch { lastError = String(describing: error) }
        } else {
            var set = settings.softwareMutedDevices
            if muted { set.insert(device.uid) } else { set.remove(device.uid) }
            settings.softwareMutedDevices = set
        }
    }

    /// Ganancia por software que hay que aplicar a lo que se reemite hacia este dispositivo.
    private func softwareGain(for device: OutputDevice) -> Float {
        var gain: Float = 1
        if !device.hasHardwareVolume {
            gain = VolumeMath.gain(forSlider: settings.softwareVolumes[device.uid] ?? 1)
        }
        if !device.hasHardwareMute, settings.softwareMutedDevices.contains(device.uid) {
            gain = 0
        }
        return gain
    }

    /// El volumen de un dispositivo ha cambiado. Si es el principal y no lo ha cambiado la app,
    /// han sido las teclas (o el sistema): se aplica la misma variación al resto de activos.
    private func volumeDidChange(uid: String) {
        defer { recompute() }
        guard uid == selectedUIDs.first, let primary = selectedDevices.first else { return }

        let newVolume = volume(of: primary)
        let newMute = isMuted(primary)
        let previousVolume = primaryVolumeSeen
        let previousMute = primaryMuteSeen
        primaryVolumeSeen = newVolume
        primaryMuteSeen = newMute

        guard Date() >= ignorePrimaryChangesUntil else { return }
        let others = selectedDevices.dropFirst()
        guard !others.isEmpty else { return }

        if let previousVolume, abs(newVolume - previousVolume) > VolumeMath.epsilon {
            let delta = newVolume - previousVolume
            for device in others {
                writeVolume(VolumeMath.clamp(volume(of: device) + delta), to: device)
            }
        }
        if let previousMute, previousMute != newMute {
            for device in others {
                writeMute(newMute, to: device)
            }
        }
    }

    // MARK: Recalcular todo

    private func recompute() {
        guard isStarted else { return }
        let now = Date()
        let selected = selectedDevices
        let primaryUID = selectedUIDs.first

        // Dispositivos: primero los activos, en su orden; luego el resto por nombre.
        let rows = available.map { device in
            DeviceRow(
                device: device,
                isSelected: selectedUIDs.contains(device.uid),
                isPrimary: device.uid == primaryUID,
                volume: volume(of: device),
                isMuted: isMuted(device)
            )
        }
        let sorted = rows.sorted { a, b in
            let ia = selectedUIDs.firstIndex(of: a.id) ?? Int.max
            let ib = selectedUIDs.firstIndex(of: b.id) ?? Int.max
            if ia != ib { return ia < ib }
            return a.device.name.localizedCaseInsensitiveCompare(b.device.name) == .orderedAscending
        }
        if sorted != devices { devices = sorted }

        // Dispositivos de entrada (micrófonos).
        let defaultInputID = Devices.defaultInputID()
        let inputRows = availableInputs
            .map { device in
                InputRow(
                    device: device,
                    isSelected: device.id == defaultInputID,
                    volume: device.hasHardwareVolume
                        ? (Devices.volume(device.id, scope: kAudioObjectPropertyScopeInput) ?? 1)
                        : 1,
                    isMuted: device.hasHardwareMute
                        ? (Devices.isMuted(device.id, scope: kAudioObjectPropertyScopeInput) ?? false)
                        : false
                )
            }
            .sorted { $0.device.name.localizedCaseInsensitiveCompare($1.device.name) == .orderedAscending }
        if inputRows != inputDevices { inputDevices = inputRows }

        // Aplicaciones.
        let volumes = settings.appVolumes
        let savedOutputs = settings.appOutputs
        let muted = settings.mutedApps
        let ignored = settings.ignoredApps
        let groups = monitor.groups
        for group in groups {
            if group.isActive {
                lastActive[group.id] = now
                idleSince[group.id] = nil
            } else if idleSince[group.id] == nil {
                idleSince[group.id] = now
            }
        }
        let aliveKeys = Set(groups.map(\.id))
        lastActive = lastActive.filter { aliveKeys.contains($0.key) }
        idleSince = idleSince.filter { aliveKeys.contains($0.key) }

        func isRecent(_ key: String) -> Bool {
            guard let date = lastActive[key] else { return false }
            return now.timeIntervalSince(date) < Self.lingerSeconds
        }
        func customOutputDevice(for key: String) -> OutputDevice? {
            guard let uid = savedOutputs[key] else { return nil }
            return available.first { $0.uid == uid }
        }
        func hasCustomVolumeOrMute(_ key: String) -> Bool {
            muted.contains(key) || !VolumeMath.isUnity(volumes[key] ?? 1)
        }
        func isCustom(_ key: String) -> Bool {
            hasCustomVolumeOrMute(key) || customOutputDevice(for: key) != nil
        }

        let appRows = groups
            .filter { $0.isActive || isRecent($0.id) || isCustom($0.id) || ignored.contains($0.id) }
            .map { group in
                AppRow(
                    identity: group.identity,
                    volume: volumes[group.id] ?? 1,
                    isMuted: muted.contains(group.id),
                    isActive: group.isActive,
                    isIgnored: ignored.contains(group.id),
                    outputDeviceUID: customOutputDevice(for: group.id)?.uid
                )
            }
            .sorted { $0.identity.name.localizedCaseInsensitiveCompare($1.identity.name) == .orderedAscending }
        if appRows != apps { apps = appRows }

        // Cuándo toca volver a mirar: al caducar la app que lleva más tiempo callada.
        nextLingerExpiry = groups
            .filter { !$0.isActive && isRecent($0.id) }
            .compactMap { lastActive[$0.id]?.addingTimeInterval(Self.lingerSeconds) }
            .min()

        // Cadenas de audio: solo para lo que hay que modificar.
        let deviceGains = Dictionary(
            available.map { ($0.uid, softwareGain(for: $0)) }, uniquingKeysWith: { first, _ in first }
        )

        var specs: [PipelineSpec] = []
        if !selected.isEmpty {
            for group in groups where !ignored.contains(group.id) {
                guard let outputs = Self.resolveOutputs(
                    customDevice: customOutputDevice(for: group.id),
                    selected: selected,
                    processDevice: processOutputDevice(for: group),
                    hasCustomVolumeOrMute: hasCustomVolumeOrMute(group.id),
                    isActiveOrRecent: group.isActive || isRecent(group.id),
                    deviceGains: deviceGains
                ) else { continue }
                specs.append(PipelineSpec(
                    key: group.id,
                    name: group.identity.name,
                    processObjects: group.processObjects,
                    outputs: outputs,
                    appGain: muted.contains(group.id) ? 0 : VolumeMath.gain(forSlider: volumes[group.id] ?? 1),
                    deviceGains: outputs.map { deviceGains[$0.uid] ?? 1 }
                ))
            }
        }

        engine.apply(guardedByAudioAccess(specs, groups: groups, now: now))
    }

    /// Decide a qué dispositivos debe enviarse el audio de una app y si hace falta interceptarla.
    /// Devuelve `nil` si la app puede sonar por la vía normal de macOS sin tocarla.
    public static func resolveOutputs(
        customDevice: OutputDevice?,
        selected: [OutputDevice],
        processDevice: OutputDevice?,
        hasCustomVolumeOrMute: Bool,
        isActiveOrRecent: Bool,
        deviceGains: [String: Float]
    ) -> [OutputDevice]? {
        guard !selected.isEmpty else { return nil }

        if let customDevice {
            let naturalDevice = processDevice ?? selected[0]
            let needsRedirect = customDevice.uid != naturalDevice.uid
            let needsSoftwareGain = (deviceGains[customDevice.uid] ?? 1) != 1
            if needsRedirect || hasCustomVolumeOrMute || needsSoftwareGain {
                return [customDevice]
            }
            return nil
        }

        let everythingNeedsProcessing = selected.count > 1 || selected.contains { (deviceGains[$0.uid] ?? 1) != 1 }
        guard hasCustomVolumeOrMute || (everythingNeedsProcessing && isActiveOrRecent) else { return nil }
        if selected.count == 1 {
            return [processDevice ?? selected[0]]
        }
        return selected
    }

    /// Con un solo dispositivo activo se respeta la salida que haya elegido la propia app, si es una sola.
    private func processOutputDevice(for group: AppGroup) -> OutputDevice? {
        var used = Set<AudioObjectID>()
        for object in group.processObjects {
            used.formUnion(AudioProcesses.outputDevices(object))
        }
        let known = available.filter { used.contains($0.id) }
        return known.count == 1 ? known[0] : nil
    }

    // MARK: Permiso de audio

    /// Hasta que no se confirma que el sistema entrega audio no se silencia ninguna app:
    /// las cadenas se montan como sondas, que solo escuchan. En cuanto una oye algo, pasan a ser reales.
    private func guardedByAudioAccess(_ specs: [PipelineSpec], groups: [AppGroup], now: Date) -> [PipelineSpec] {
        guard !settings.audioAccessConfirmed else { return specs }
        guard !specs.isEmpty else {
            probeStarted = nil
            if audioAccess == .checking { audioAccess = .notChecked }
            return []
        }
        let activeKeys = Set(groups.filter(\.isActive).map(\.id))
        if specs.contains(where: { activeKeys.contains($0.key) }) {
            if probeStarted == nil { probeStarted = now }
        } else {
            probeStarted = nil
        }
        if audioAccess == .notChecked { audioAccess = .checking }
        return specs.map { spec in
            var probe = spec
            probe.isProbe = true
            return probe
        }
    }

    // MARK: Tareas periódicas

    /// Vuelve a mirar ahora mismo qué apps suenan. Para cuando se abre el mezclador.
    public func refreshNow() {
        monitor.refresh()
    }

    private func tick() {
        // Red de seguridad: macOS no siempre avisa cuando una app empieza o deja de sonar.
        monitor.refresh()
        let now = Date()
        let statuses = engine.statuses()
        let active = Set(monitor.groups.filter(\.isActive).map(\.id))

        if statuses.values.contains(where: { $0.inputPeak > 0 }) {
            signalSeenThisSession = true
        }

        if !settings.audioAccessConfirmed {
            // Fase de comprobación: en cuanto la sonda oye algo, el permiso está concedido.
            if statuses.values.contains(where: { $0.isProbe && $0.inputPeak > 0 }) {
                settings.audioAccessConfirmed = true
                audioAccess = .granted
                probeStarted = nil
                recompute()
                return
            }
            if let started = probeStarted, now.timeIntervalSince(started) > Self.probeTimeout, audioAccess != .missing {
                audioAccess = .missing
            }
        } else if !signalSeenThisSession {
            // Permiso dado por bueno de otra sesión: si una app suena y no llega nada, ya no lo tenemos.
            for (key, status) in statuses where !status.isProbe {
                if active.contains(key), status.framesRendered > 0, status.inputPeak == 0 {
                    if let since = silentSince[key] {
                        if now.timeIntervalSince(since) > Self.silentTapTimeout {
                            settings.audioAccessConfirmed = false
                            audioAccess = .notChecked
                            silentSince.removeAll()
                            recompute()
                            return
                        }
                    } else {
                        silentSince[key] = now
                    }
                } else {
                    silentSince[key] = nil
                }
            }
        }

        // Cadenas cuya app lleva un rato callada: se devuelven al estado de espera.
        let idle = idleSince.filter { now.timeIntervalSince($0.value) > Self.rearmAfterSeconds }.map(\.key)
        engine.rearmIdle(keys: idle.filter { statuses[$0] != nil })

        // Las apps que dejaron de sonar hace rato salen de la lista.
        if let expiry = nextLingerExpiry, now >= expiry {
            recompute()
        }
    }
}
