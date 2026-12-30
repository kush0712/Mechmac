import AppKit
import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation
import RealtimeAudioCore

final class AudioEngineManager: @unchecked Sendable {
    private var engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private let mixer: OpaquePointer

    private(set) var actualBufferFrames: UInt32 = 128
    private(set) var isBluetoothOutput: Bool = false
    private(set) var isMicrophoneActive: Bool = false

    var onAudioEnvironmentChanged: (@Sendable () -> Void)?

    private var defaultOutListener: AudioObjectPropertyListenerBlock?
    private var defaultInListener: AudioObjectPropertyListenerBlock?
    private var micRunningListener: AudioObjectPropertyListenerBlock?
    private var observedInputDeviceID: AudioObjectID = kAudioObjectUnknown
    private var sleepObservers: [NSObjectProtocol] = []

    init() {
        guard let ptr = kc_mixer_create(SoundPackLoader.targetSampleRate) else {
            fatalError("Failed to allocate KCAudioMixer")
        }
        self.mixer = ptr
        setupEngine()
        refreshAudioDeviceStates()
        installCoreAudioListeners()
        installSleepWakeObservers()
    }

    deinit {
        for obs in sleepObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        removeCoreAudioListeners()
        engine.stop()
        kc_mixer_destroy(mixer)
    }

    func start() {
        guard !engine.isRunning else { return }
        do {
            engine.prepare()
            applyLowLatencyBufferSize()
            try engine.start()
        } catch {
            NSLog("Mechmac AudioEngine start error: \(error)")
        }
    }

    func stop() {
        if engine.isRunning {
            engine.stop()
        }
    }

    func setMasterGain(_ gain: Float) {
        kc_mixer_set_master_gain(mixer, gain)
    }

    func loadSamples(_ samples: [[Float]]) {
        let wasRunning = engine.isRunning
        if wasRunning { engine.pause() }
        kc_mixer_clear_samples(mixer)
        for (idx, buf) in samples.enumerated() where idx < Int(KC_MAX_BANK_SAMPLES) {
            buf.withUnsafeBufferPointer { ptr in
                guard let base = ptr.baseAddress else { return }
                _ = kc_mixer_register_sample(mixer, UInt16(idx), base, UInt32(buf.count))
            }
        }
        if wasRunning { start() }
    }

    @discardableResult
    func trigger(sampleIndex: UInt16, gain: Float, pitchRatio: Float, pan: Float, thumpGain: Float) -> Bool {
        let ev = KCTriggerEvent(
            sampleIndex: sampleIndex,
            gain: gain,
            pitchRatio: pitchRatio,
            pan: pan,
            thumpGain: thumpGain
        )
        return kc_mixer_enqueue(mixer, ev)
    }

    private func setupEngine() {
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: SoundPackLoader.targetSampleRate,
            channels: 2,
            interleaved: false
        )!

        let mixerPtr = self.mixer
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard abl.count >= 2,
                  let left = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = abl[1].mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            kc_mixer_render(mixerPtr, left, right, frameCount)
            return noErr
        }

        self.sourceNode = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
        applyLowLatencyBufferSize()
    }

    private func applyLowLatencyBufferSize() {
        guard let audioUnit = engine.outputNode.audioUnit else { return }
        var frames: UInt32 = 128
        let size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioUnitSetProperty(
            audioUnit,
            kAudioDevicePropertyBufferFrameSize,
            kAudioUnitScope_Global,
            0,
            &frames,
            size
        )
        var actual: UInt32 = 0
        var actualSize = size
        if AudioUnitGetProperty(
            audioUnit,
            kAudioDevicePropertyBufferFrameSize,
            kAudioUnitScope_Global,
            0,
            &actual,
            &actualSize
        ) == noErr {
            actualBufferFrames = actual
        }
    }

    private func installSleepWakeObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        sleepObservers.append(
            nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.stop()
            }
        )
        sleepObservers.append(
            nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.refreshAudioDeviceStates()
                self?.start()
            }
        )
    }

    private func installCoreAudioListeners() {
        let sysObj = AudioObjectID(kAudioObjectSystemObject)
        var outAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let outBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            DispatchQueue.main.async {
                self.refreshAudioDeviceStates()
                self.engine.stop()
                self.setupEngineIfNeededAfterRouteChange()
                self.onAudioEnvironmentChanged?()
            }
        }
        defaultOutListener = outBlock
        AudioObjectAddPropertyListenerBlock(sysObj, &outAddr, DispatchQueue.main, outBlock)

        var inAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let inBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            DispatchQueue.main.async {
                self.refreshAudioDeviceStates()
                self.onAudioEnvironmentChanged?()
            }
        }
        defaultInListener = inBlock
        AudioObjectAddPropertyListenerBlock(sysObj, &inAddr, DispatchQueue.main, inBlock)
    }

    private func setupEngineIfNeededAfterRouteChange() {
        engine.prepare()
        applyLowLatencyBufferSize()
        try? engine.start()
    }

    private func removeCoreAudioListeners() {
        let sysObj = AudioObjectID(kAudioObjectSystemObject)
        if let outBlock = defaultOutListener {
            var outAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(sysObj, &outAddr, DispatchQueue.main, outBlock)
        }
        if let inBlock = defaultInListener {
            var inAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(sysObj, &inAddr, DispatchQueue.main, inBlock)
        }
        detachMicListener()
    }

    private func detachMicListener() {
        if observedInputDeviceID != kAudioObjectUnknown, let micListener = micRunningListener {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(observedInputDeviceID, &addr, DispatchQueue.main, micListener)
        }
        observedInputDeviceID = kAudioObjectUnknown
        micRunningListener = nil
    }

    func refreshAudioDeviceStates() {
        isBluetoothOutput = queryDefaultOutputIsBluetooth()
        let inDev = queryDefaultInputDevice()
        if inDev != observedInputDeviceID {
            detachMicListener()
            if inDev != kAudioObjectUnknown {
                observedInputDeviceID = inDev
                var addr = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    guard let self else { return }
                    DispatchQueue.main.async {
                        self.isMicrophoneActive = self.queryDeviceIsRunning(self.observedInputDeviceID)
                        self.onAudioEnvironmentChanged?()
                    }
                }
                micRunningListener = block
                AudioObjectAddPropertyListenerBlock(inDev, &addr, DispatchQueue.main, block)
            }
        }
        isMicrophoneActive = queryDeviceIsRunning(inDev)
    }

    private func queryDefaultOutputIsBluetooth() -> Bool {
        var devID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID) == noErr,
              devID != kAudioObjectUnknown else {
            return false
        }

        var transport: UInt32 = 0
        var tSize = UInt32(MemoryLayout<UInt32>.size)
        var tAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(devID, &tAddr, 0, nil, &tSize, &transport) == noErr else {
            return false
        }
        return transport == kAudioDeviceTransportTypeBluetooth ||
               transport == kAudioDeviceTransportTypeBluetoothLE
    }

    private func queryDefaultInputDevice() -> AudioObjectID {
        var devID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID)
        return devID
    }

    private func queryDeviceIsRunning(_ devID: AudioObjectID) -> Bool {
        guard devID != kAudioObjectUnknown else { return false }
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &running) == noErr else {
            return false
        }
        return running != 0
    }
}
