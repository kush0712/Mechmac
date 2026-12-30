import Foundation
import Testing
@testable import Mechmac
import RealtimeAudioCore

@Test func ringBufferAndMixerVoices() {
    guard let mixer = kc_mixer_create(48000.0) else {
        Issue.record("Failed to create mixer")
        return
    }
    defer { kc_mixer_destroy(mixer) }

    let impulse: [Float] = (0..<480).map { i in
        sin(Float(i) * 0.1) * exp(-Float(i) / 120.0)
    }
    impulse.withUnsafeBufferPointer { ptr in
        #expect(kc_mixer_register_sample(mixer, 0, ptr.baseAddress, UInt32(impulse.count)) == 0)
    }

    // Enqueue 36 simultaneous hits (> 32 voice cap) to verify voice stealing stays stable
    for i in 0..<36 {
        let pan = Float(i % 3 - 1) * 0.5
        let ok = kc_mixer_enqueue(
            mixer,
            KCTriggerEvent(sampleIndex: 0, gain: 0.8, pitchRatio: 1.0, pan: pan, thumpGain: 0.5)
        )
        #expect(ok)
    }

    var left = [Float](repeating: 0, count: 128)
    var right = [Float](repeating: 0, count: 128)
    kc_mixer_render(mixer, &left, &right, 128)

    #expect(kc_mixer_active_voices(mixer) <= UInt32(KC_MAX_VOICES))
    #expect(left.contains { abs($0) > 0.01 })
    #expect(left.allSatisfy { !$0.isNaN && abs($0) <= 1.0 })
    #expect(right.allSatisfy { !$0.isNaN && abs($0) <= 1.0 })
}

@Test func keyMapperZonesAndPanning() {
    #expect(KeyMapper.zone(for: 49) == .space)
    #expect(KeyMapper.zone(for: 36) == .enter)
    #expect(KeyMapper.zone(for: 51) == .backspace)
    #expect(KeyMapper.zone(for: 55) == .modifier)
    #expect(KeyMapper.zone(for: 0) == .alpha)

    // Left-side 'A' (0) pans left, right-side 'L' (37) pans right
    #expect(KeyMapper.pan(for: 0, width: 0.5) < 0)
    #expect(KeyMapper.pan(for: 37, width: 0.5) > 0)
}

@Test func builtInSoundPacksLoadCleanly() throws {
    let packs = SoundPackLoader.discoverPacks()
    #expect(packs.count >= 9)
    for pack in packs where pack.isBuiltIn {
        let bank = try SoundPackLoader.loadPack(pack)
        #expect(!bank.pcmSamples.isEmpty)
        #expect(bank.downIndices[.alpha]?[.medium] != nil)
        #expect(bank.downIndices[.space]?[.medium] != nil)
    }
}
