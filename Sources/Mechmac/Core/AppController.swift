import AppKit
import Foundation
import Observation
import ServiceManagement
import os

@Observable
@MainActor
final class AppController {
    // MARK: - User Settings (persisted to UserDefaults)
    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "kc.enabled")
            syncRunningState()
        }
    }
    var selectedPackID: String {
        didSet {
            UserDefaults.standard.set(selectedPackID, forKey: "kc.packID")
            loadSelectedPack()
        }
    }
    var masterVolume: Double {
        didSet {
            UserDefaults.standard.set(masterVolume, forKey: "kc.volume")
            audioEngine.setMasterGain(Float(masterVolume))
        }
    }
    var playKeyUpSounds: Bool {
        didSet { UserDefaults.standard.set(playKeyUpSounds, forKey: "kc.keyUp") }
    }
    var stereoWidth: Double {
        didSet {
            UserDefaults.standard.set(stereoWidth, forKey: "kc.stereoWidth")
            inputMonitor.updateStereoWidth(Float(stereoWidth))
        }
    }
    var forceAwareEnabled: Bool {
        didSet {
            UserDefaults.standard.set(forceAwareEnabled, forKey: "kc.forceAware")
            syncRunningState()
        }
    }
    var hapticsEnabled: Bool {
        didSet { UserDefaults.standard.set(hapticsEnabled, forKey: "kc.haptics") }
    }
    var hapticIntensity: HapticIntensity {
        didSet { UserDefaults.standard.set(hapticIntensity.rawValue, forKey: "kc.hapticIntensity") }
    }
    var speakerThumpEnabled: Bool {
        didSet { UserDefaults.standard.set(speakerThumpEnabled, forKey: "kc.speakerThumpV2") }
    }
    var autoMuteExternalKeyboard: Bool {
        didSet { UserDefaults.standard.set(autoMuteExternalKeyboard, forKey: "kc.muteExternal") }
    }
    var autoMuteDuringCall: Bool {
        didSet { UserDefaults.standard.set(autoMuteDuringCall, forKey: "kc.muteCall") }
    }
    var autoMuteOnBluetooth: Bool {
        didSet { UserDefaults.standard.set(autoMuteOnBluetooth, forKey: "kc.muteBT") }
    }
    var excludedBundleIDs: [String] {
        didSet { UserDefaults.standard.set(excludedBundleIDs, forKey: "kc.excludedApps") }
    }
    var launchAtLogin: Bool {
        didSet { updateLaunchAtLogin(launchAtLogin) }
    }

    // MARK: - Live State
    private(set) var availablePacks: [SoundPackDescriptor] = []
    private(set) var hasInputPermission: Bool = false
    private(set) var isSecureInputPaused: Bool = false
    private(set) var isExternalKeyboardActive: Bool = false
    private(set) var isBluetoothOutput: Bool = false
    private(set) var isMicrophoneActive: Bool = false
    private(set) var audioBufferFrames: UInt32 = 128
    private(set) var isForceSensorAvailable: Bool = false
    private(set) var isHapticsAvailable: Bool = false
    private(set) var lastDetectedForce: Float = 0.5
    private(set) var frontmostBundleID: String = ""

    // MARK: - Subsystems
    private let audioEngine = AudioEngineManager()
    private let inputMonitor = InputMonitor()
    private let motionSensor = MotionForceSensor()
    private let haptics = HapticsController()

    // Non-actor audio routing state protected by lock for zero-hop CGEventTap calls
    private let router = EventRouter()

    init() {
        let d = UserDefaults.standard
        self.isEnabled = d.object(forKey: "kc.enabled") as? Bool ?? true
        self.selectedPackID = d.string(forKey: "kc.packID") ?? "holy-panda"
        self.masterVolume = d.object(forKey: "kc.volume") as? Double ?? 0.85
        self.playKeyUpSounds = d.object(forKey: "kc.keyUp") as? Bool ?? true
        self.stereoWidth = d.object(forKey: "kc.stereoWidth") as? Double ?? 0.45
        self.forceAwareEnabled = d.object(forKey: "kc.forceAware") as? Bool ?? motionSensor.isAvailable
        self.hapticsEnabled = d.object(forKey: "kc.haptics") as? Bool ?? false
        self.hapticIntensity = HapticIntensity(rawValue: d.integer(forKey: "kc.hapticIntensity")) ?? .light
        self.speakerThumpEnabled = d.object(forKey: "kc.speakerThumpV2") as? Bool ?? false
        self.autoMuteExternalKeyboard = d.object(forKey: "kc.muteExternal") as? Bool ?? true
        self.autoMuteDuringCall = d.object(forKey: "kc.muteCall") as? Bool ?? true
        self.autoMuteOnBluetooth = d.object(forKey: "kc.muteBT") as? Bool ?? false
        self.excludedBundleIDs = d.stringArray(forKey: "kc.excludedApps") ?? []
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)

        self.isForceSensorAvailable = motionSensor.isAvailable
        self.isHapticsAvailable = haptics.isAvailable

        audioEngine.setMasterGain(Float(masterVolume))
        inputMonitor.updateStereoWidth(Float(stereoWidth))

        wireCallbacks()
        refreshPacks()
        loadSelectedPack()
        observeFrontmostApp()
        refreshLiveFlags()
        syncRunningState()
    }

    var effectiveMuteReason: String? {
        if !isEnabled { return "Turned off" }
        if !hasInputPermission { return "Permission needed" }
        if isSecureInputPaused { return "Paused in password field" }
        if autoMuteExternalKeyboard && isExternalKeyboardActive { return "Muted (external keyboard)" }
        if autoMuteDuringCall && isMicrophoneActive { return "Muted during call" }
        if autoMuteOnBluetooth && isBluetoothOutput { return "Muted (Bluetooth)" }
        if excludedBundleIDs.contains(frontmostBundleID) { return "Muted in this app" }
        return nil
    }

    var estimatedBufferLatencyMs: Double {
        (Double(audioBufferFrames) / SoundPackLoader.targetSampleRate) * 1000.0
    }

    func requestInputPermission() {
        inputMonitor.requestPermission()
        refreshLiveFlags()
        syncRunningState()
    }

    func relaunchApp() {
        let appURL = Bundle.main.bundleURL
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        cfg.arguments = ["--relaunching"]
        NSWorkspace.shared.openApplication(at: appURL, configuration: cfg) { _, _ in
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }

    func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    func refreshPacks() {
        availablePacks = SoundPackLoader.discoverPacks()
        if !availablePacks.contains(where: { $0.id == selectedPackID }), let first = availablePacks.first {
            selectedPackID = first.id
        }
    }

    func importSoundPackFolder() {
        let panel = NSOpenPanel()
        panel.title = "Select Mechanical Sound Pack Folder"
        panel.message = "Choose a folder containing a Mechmac pack.json or Mechvibes config.json"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK, let srcURL = panel.url {
            let dstURL = SoundPackLoader.userPacksDirectory.appendingPathComponent(srcURL.lastPathComponent)
            try? FileManager.default.removeItem(at: dstURL)
            do {
                try FileManager.default.copyItem(at: srcURL, to: dstURL)
                refreshPacks()
                if let imported = availablePacks.first(where: { $0.directoryURL == dstURL }) {
                    selectedPackID = imported.id
                }
            } catch {
                NSLog("Mechmac import pack failed: \(error)")
            }
        }
    }

    func previewKeystroke() {
        let event = KeyEventInfo(keyCode: 49, isKeyDown: true, zone: .space, pan: 0)
        router.dispatch(event: event, snapshot: currentRouterConfig())
    }

    func testHapticPulseOnly() {
        // Delay 240ms so the user's trackpad mouse-click finishes before the 3 test taps fire
        let intensity = hapticIntensity
        let hap = haptics
        for offset in [0.24, 0.38, 0.52] {
            DispatchQueue.main.asyncAfter(deadline: .now() + offset) {
                _ = hap.trigger(intensity: intensity)
            }
        }
    }

    func toggleExcludedApp(_ bundleID: String) {
        if let idx = excludedBundleIDs.firstIndex(of: bundleID) {
            excludedBundleIDs.remove(at: idx)
        } else {
            excludedBundleIDs.append(bundleID)
        }
        syncRouterConfig()
    }

    private func loadSelectedPack() {
        guard let desc = availablePacks.first(where: { $0.id == selectedPackID }) ?? availablePacks.first else {
            return
        }
        do {
            let bank = try SoundPackLoader.loadPack(desc)
            audioEngine.loadSamples(bank.pcmSamples)
            router.setSoundBank(bank)
        } catch {
            NSLog("Mechmac failed to load pack \(desc.name): \(error)")
        }
    }

    private func wireCallbacks() {
        router.configure(
            audioEngine: audioEngine,
            motionSensor: motionSensor,
            haptics: haptics,
            onForceSampled: { [weak self] force in
                Task { @MainActor [weak self] in
                    self?.lastDetectedForce = force
                }
            }
        )

        inputMonitor.onKeyEvent = { [weak self] event in
            guard let self else { return }
            self.router.dispatchFromEventThread(event: event)
        }

        inputMonitor.onStatusChanged = { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshLiveFlags()
                self?.syncRunningState()
            }
        }

        audioEngine.onAudioEnvironmentChanged = { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshLiveFlags()
                self?.syncRouterConfig()
            }
        }
    }

    private func observeFrontmostApp() {
        frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor [weak self] in
                self?.frontmostBundleID = app?.bundleIdentifier ?? ""
                self?.syncRouterConfig()
            }
        }
    }

    private func refreshLiveFlags() {
        hasInputPermission = inputMonitor.hasPermission
        isSecureInputPaused = inputMonitor.isSecureInputPaused
        isExternalKeyboardActive = inputMonitor.isExternalKeyboardActive
        isBluetoothOutput = audioEngine.isBluetoothOutput
        isMicrophoneActive = audioEngine.isMicrophoneActive
        audioBufferFrames = audioEngine.actualBufferFrames
        syncRouterConfig()
    }

    private func currentRouterConfig() -> RouterConfig {
        RouterConfig(
            isMuted: effectiveMuteReason != nil,
            playKeyUp: playKeyUpSounds,
            forceAware: forceAwareEnabled && isForceSensorAvailable,
            hapticsEnabled: hapticsEnabled && isHapticsAvailable,
            hapticIntensity: hapticIntensity,
            speakerThumpEnabled: speakerThumpEnabled && !isBluetoothOutput
        )
    }

    private func syncRouterConfig() {
        router.updateConfig(currentRouterConfig())
    }

    private func syncRunningState() {
        syncRouterConfig()
        if isEnabled {
            audioEngine.start()
            if inputMonitor.refreshPermissionStatus() {
                inputMonitor.start()
            }
            if forceAwareEnabled && motionSensor.isAvailable {
                motionSensor.start()
            } else {
                motionSensor.stop()
            }
        } else {
            inputMonitor.stop()
            motionSensor.stop()
            audioEngine.stop()
        }
    }

    private func updateLaunchAtLogin(_ enable: Bool) {
        do {
            if enable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("Mechmac login item error: \(error)")
        }
    }
}

private struct RouterConfig: Sendable {
    var isMuted: Bool = false
    var playKeyUp: Bool = true
    var forceAware: Bool = false
    var hapticsEnabled: Bool = false
    var hapticIntensity: HapticIntensity = .light
    var speakerThumpEnabled: Bool = true
}

/// Lock-protected real-time keystroke -> audio/haptics dispatcher safe for CGEventTap's thread.
private final class EventRouter: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var config = RouterConfig()
    private var bank: LoadedSoundBank?
    private var lastIndexByBucket: [String: UInt16] = [:]

    private weak var audioEngine: AudioEngineManager?
    private weak var motionSensor: MotionForceSensor?
    private weak var haptics: HapticsController?
    private var onForceSampled: (@Sendable (Float) -> Void)?

    func configure(
        audioEngine: AudioEngineManager,
        motionSensor: MotionForceSensor,
        haptics: HapticsController,
        onForceSampled: @escaping @Sendable (Float) -> Void
    ) {
        os_unfair_lock_lock(&lock)
        self.audioEngine = audioEngine
        self.motionSensor = motionSensor
        self.haptics = haptics
        self.onForceSampled = onForceSampled
        os_unfair_lock_unlock(&lock)
    }

    func updateConfig(_ newConfig: RouterConfig) {
        os_unfair_lock_lock(&lock)
        self.config = newConfig
        os_unfair_lock_unlock(&lock)
    }

    func setSoundBank(_ newBank: LoadedSoundBank) {
        os_unfair_lock_lock(&lock)
        self.bank = newBank
        self.lastIndexByBucket.removeAll()
        os_unfair_lock_unlock(&lock)
    }

    func dispatchFromEventThread(event: KeyEventInfo) {
        os_unfair_lock_lock(&lock)
        let cfg = config
        os_unfair_lock_unlock(&lock)
        dispatch(event: event, snapshot: cfg)
    }

    func dispatch(event: KeyEventInfo, snapshot cfg: RouterConfig) {
        if cfg.isMuted { return }
        if !event.isKeyDown && !cfg.playKeyUp { return }

        os_unfair_lock_lock(&lock)
        let currentBank = bank
        let eng = audioEngine
        let sensor = motionSensor
        let hap = haptics
        let forceCb = onForceSampled
        os_unfair_lock_unlock(&lock)

        guard let currentBank, let eng else { return }

        let force: Float
        if event.isKeyDown && cfg.forceAware, let sensor {
            force = sensor.recentForceNormalized(lookbackMs: 14)
            forceCb?(force)
        } else {
            force = 0.55
        }

        let layer: VelocityLayer
        if force < 0.30 {
            layer = .soft
        } else if force < 0.72 {
            layer = .medium
        } else {
            layer = .hard
        }

        guard let sampleIdx = pickSampleIndex(
            bank: currentBank,
            zone: event.zone,
            isKeyDown: event.isKeyDown,
            layer: layer
        ) else {
            return
        }

        // Subtle natural variation that preserves real switch timbre
        let forcePitchTilt: Float = event.isKeyDown ? ((force - 0.5) * 0.03) : 0.0
        let pitchJitter = Float.random(in: 0.986...1.016) + forcePitchTilt
        let gainJitter = Float.random(in: 0.94...1.05)
        let velocityGain: Float = event.isKeyDown ? (0.54 + 0.58 * force) : 0.78
        let thumpGain: Float = (event.isKeyDown && cfg.speakerThumpEnabled) ? (0.30 + 0.60 * force) : 0.0

        eng.trigger(
            sampleIndex: sampleIdx,
            gain: velocityGain * gainJitter,
            pitchRatio: pitchJitter,
            pan: event.pan,
            thumpGain: thumpGain
        )

        if event.isKeyDown && cfg.hapticsEnabled, let hap {
            if hap.trigger(intensity: cfg.hapticIntensity) {
                sensor?.notifyHapticFired()
            }
        }
    }

    private func pickSampleIndex(
        bank: LoadedSoundBank,
        zone: KeyZone,
        isKeyDown: Bool,
        layer: VelocityLayer
    ) -> UInt16? {
        let pool: [UInt16]
        let bucketKey: String

        if isKeyDown {
            let zoneMap = bank.downIndices[zone] ?? bank.downIndices[.alpha]
            let candidates = zoneMap?[layer] ?? zoneMap?[.medium] ?? zoneMap?[.soft] ?? zoneMap?[.hard] ?? []
            pool = candidates
            bucketKey = "d_\(zone.rawValue)_\(layer.rawValue)"
        } else {
            let candidates = bank.upIndices[zone] ?? bank.upIndices[.alpha] ?? []
            pool = candidates
            bucketKey = "u_\(zone.rawValue)"
        }

        guard !pool.isEmpty else { return nil }
        if pool.count == 1 { return pool[0] }

        os_unfair_lock_lock(&lock)
        let last = lastIndexByBucket[bucketKey]
        let filtered = pool.filter { $0 != last }
        let chosen = (filtered.isEmpty ? pool : filtered).randomElement() ?? pool[0]
        lastIndexByBucket[bucketKey] = chosen
        os_unfair_lock_unlock(&lock)

        return chosen
    }
}
