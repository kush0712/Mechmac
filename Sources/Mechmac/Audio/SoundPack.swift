import AVFoundation
import Foundation

enum VelocityLayer: String, CaseIterable, Codable, Sendable {
    case soft
    case medium
    case hard
}

struct SoundPackManifest: Codable, Sendable {
    let id: String
    let name: String
    let subtitle: String
    let switchType: String
    let author: String
    let license: String
    /// Relative paths grouped by zone -> "down_soft" / "down_medium" / "down_hard" / "up"
    let zones: [String: [String: [String]]]
}

struct SoundPackDescriptor: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let subtitle: String
    let switchType: String
    let license: String
    let directoryURL: URL
    let isBuiltIn: Bool
    let isMechvibes: Bool
}

struct LoadedSoundBank: Sendable {
    let descriptor: SoundPackDescriptor
    /// Registered flat PCM samples aligned with `RealtimeAudioCore` indices.
    let pcmSamples: [[Float]]
    /// Lookup: zone -> layer -> [sampleIndex]
    let downIndices: [KeyZone: [VelocityLayer: [UInt16]]]
    /// Lookup: zone -> [sampleIndex]
    let upIndices: [KeyZone: [UInt16]]
}

private struct MechvibesConfig: Decodable {
    let id: String?
    let name: String?
    let key_define_type: String?
    let sound: String?
    let includes_numpad: Bool?
    let defines: [String: MechvibesDefine]?
}

private enum MechvibesDefine: Decodable {
    case single(String)
    case slice([Double])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let str = try? c.decode(String.self) {
            self = .single(str)
        } else if let arr = try? c.decode([Double].self), arr.count >= 2 {
            self = .slice(arr)
        } else {
            throw DecodingError.typeMismatch(
                MechvibesDefine.self,
                .init(codingPath: decoder.codingPath, debugDescription: "Invalid Mechvibes define entry")
            )
        }
    }
}

enum SoundPackLoader {
    static let targetSampleRate: Double = 48000.0

    static var userPacksDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("Mechmac/Packs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func discoverPacks() -> [SoundPackDescriptor] {
        var found: [SoundPackDescriptor] = []

        if let builtInRoot = resolveBuiltInPacksDirectory() {
            found.append(contentsOf: scanDirectory(builtInRoot, isBuiltIn: true))
        }
        found.append(contentsOf: scanDirectory(userPacksDirectory, isBuiltIn: false))

        return found.sorted {
            if $0.isBuiltIn != $1.isBuiltIn { return $0.isBuiltIn }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private static func resolveBuiltInPacksDirectory() -> URL? {
        if let resURL = Bundle.main.resourceURL {
            let direct = resURL.appendingPathComponent("SoundPacks", isDirectory: true)
            if FileManager.default.fileExists(atPath: direct.path) {
                return direct
            }
            let nested = resURL.appendingPathComponent("Mechmac_Mechmac.bundle/SoundPacks", isDirectory: true)
            if FileManager.default.fileExists(atPath: nested.path) {
                return nested
            }
        }
        if Bundle.main.bundleURL.pathExtension != "app" {
            return Bundle.module.url(forResource: "SoundPacks", withExtension: nil)
        }
        return nil
    }

    private static func scanDirectory(_ root: URL, isBuiltIn: Bool) -> [SoundPackDescriptor] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var list: [SoundPackDescriptor] = []
        for dir in entries {
            let manifestURL = dir.appendingPathComponent("pack.json")
            if let data = try? Data(contentsOf: manifestURL),
               let manifest = try? JSONDecoder().decode(SoundPackManifest.self, from: data) {
                list.append(SoundPackDescriptor(
                    id: manifest.id,
                    name: manifest.name,
                    subtitle: manifest.subtitle,
                    switchType: manifest.switchType,
                    license: manifest.license,
                    directoryURL: dir,
                    isBuiltIn: isBuiltIn,
                    isMechvibes: false
                ))
                continue
            }

            let mvURL = dir.appendingPathComponent("config.json")
            if let data = try? Data(contentsOf: mvURL),
               let mv = try? JSONDecoder().decode(MechvibesConfig.self, from: data) {
                let packName = mv.name ?? dir.lastPathComponent
                let packID = "mv-\(mv.id ?? dir.lastPathComponent)"
                list.append(SoundPackDescriptor(
                    id: packID,
                    name: packName,
                    subtitle: "Imported Mechvibes Pack",
                    switchType: "Custom",
                    license: "User Imported",
                    directoryURL: dir,
                    isBuiltIn: isBuiltIn,
                    isMechvibes: true
                ))
            }
        }
        return list
    }

    static func loadPack(_ descriptor: SoundPackDescriptor) throws -> LoadedSoundBank {
        if descriptor.isMechvibes {
            return try loadMechvibesPack(descriptor)
        }
        return try loadNativePack(descriptor)
    }

    private static func loadNativePack(_ descriptor: SoundPackDescriptor) throws -> LoadedSoundBank {
        let manifestURL = descriptor.directoryURL.appendingPathComponent("pack.json")
        let data = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(SoundPackManifest.self, from: data)

        var samples: [[Float]] = []
        var downIndices: [KeyZone: [VelocityLayer: [UInt16]]] = [:]
        var upIndices: [KeyZone: [UInt16]] = [:]

        func appendFile(_ relativePath: String) -> UInt16? {
            guard samples.count < 256 else { return nil }
            let fileURL = descriptor.directoryURL.appendingPathComponent(relativePath)
            guard let pcm = try? decodeMono48k(url: fileURL) else { return nil }
            let idx = UInt16(samples.count)
            samples.append(pcm)
            return idx
        }

        for zone in KeyZone.allCases {
            guard let zoneMap = manifest.zones[zone.rawValue] else { continue }
            var layerMap: [VelocityLayer: [UInt16]] = [:]
            for layer in VelocityLayer.allCases {
                let key = "down_\(layer.rawValue)"
                if let files = zoneMap[key] {
                    layerMap[layer] = files.compactMap { appendFile($0) }
                }
            }
            if !layerMap.isEmpty {
                downIndices[zone] = layerMap
            }
            if let upFiles = zoneMap["up"] {
                upIndices[zone] = upFiles.compactMap { appendFile($0) }
            }
        }

        return LoadedSoundBank(
            descriptor: descriptor,
            pcmSamples: samples,
            downIndices: downIndices,
            upIndices: upIndices
        )
    }

    private static func loadMechvibesPack(_ descriptor: SoundPackDescriptor) throws -> LoadedSoundBank {
        let cfgURL = descriptor.directoryURL.appendingPathComponent("config.json")
        let data = try Data(contentsOf: cfgURL)
        let cfg = try JSONDecoder().decode(MechvibesConfig.self, from: data)

        var samples: [[Float]] = []
        var alphaList: [UInt16] = []
        var spaceList: [UInt16] = []
        var enterList: [UInt16] = []

        var masterPCM: [Float]?
        if let masterName = cfg.sound {
            let masterURL = descriptor.directoryURL.appendingPathComponent(masterName)
            masterPCM = try? decodeMono48k(url: masterURL, trimSilence: false)
        }

        if let defines = cfg.defines {
            // Mechvibes Linux/Windows scancode mapping for common keys: 57=Space, 28=Enter, 14=Backspace
            for (scancode, def) in defines.sorted(by: { $0.key < $1.key }) {
                guard samples.count < 250 else { break }
                var pcm: [Float]?
                switch def {
                case .single(let filename):
                    pcm = try? decodeMono48k(url: descriptor.directoryURL.appendingPathComponent(filename))
                case .slice(let bounds):
                    if let master = masterPCM {
                        let startSample = max(0, Int((bounds[0] / 1000.0) * targetSampleRate))
                        let lenSamples = max(128, Int((bounds[1] / 1000.0) * targetSampleRate))
                        let endSample = min(master.count, startSample + lenSamples)
                        if startSample < endSample {
                            pcm = trimLeadingSilence(Array(master[startSample..<endSample]))
                        }
                    }
                }
                guard let validPCM = pcm, validPCM.count >= 64 else { continue }
                let idx = UInt16(samples.count)
                samples.append(validPCM)
                if scancode == "57" {
                    spaceList.append(idx)
                } else if scancode == "28" || scancode == "14" {
                    enterList.append(idx)
                } else if alphaList.count < 16 {
                    alphaList.append(idx)
                }
            }
        }

        if alphaList.isEmpty && !spaceList.isEmpty { alphaList = spaceList }
        if spaceList.isEmpty { spaceList = alphaList }
        if enterList.isEmpty { enterList = alphaList }

        var downIndices: [KeyZone: [VelocityLayer: [UInt16]]] = [:]
        for zone in KeyZone.allCases {
            let pool: [UInt16]
            switch zone {
            case .space: pool = spaceList
            case .enter, .backspace: pool = enterList
            default: pool = alphaList
            }
            if !pool.isEmpty {
                downIndices[zone] = [.soft: pool, .medium: pool, .hard: pool]
            }
        }

        return LoadedSoundBank(
            descriptor: descriptor,
            pcmSamples: samples,
            downIndices: downIndices,
            upIndices: [:]
        )
    }

    static func decodeMono48k(url: URL, trimSilence: Bool = true) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let srcFormat = file.processingFormat
        let frameCount = AVAudioFrameCount(file.length)
        guard frameCount > 0,
              let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: frameCount) else {
            return []
        }
        try file.read(into: srcBuffer)

        let dstFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetSampleRate,
            channels: 1,
            interleaved: false
        )!

        let ratio = targetSampleRate / srcFormat.sampleRate
        let dstCapacity = AVAudioFrameCount(Double(srcBuffer.frameLength) * ratio + 64)
        guard let converter = AVAudioConverter(from: srcFormat, to: dstFormat),
              let dstBuffer = AVAudioPCMBuffer(pcmFormat: dstFormat, frameCapacity: dstCapacity) else {
            return []
        }

        final class InputState: @unchecked Sendable {
            var consumed = false
            let buffer: AVAudioPCMBuffer
            init(buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        }
        let state = InputState(buffer: srcBuffer)
        var convError: NSError?
        converter.convert(to: dstBuffer, error: &convError) { _, outStatus in
            if state.consumed {
                outStatus.pointee = .endOfStream
                return nil
            }
            state.consumed = true
            outStatus.pointee = .haveData
            return state.buffer
        }
        if let convError { throw convError }

        guard let ch = dstBuffer.floatChannelData?[0] else { return [] }
        let outArray = Array(UnsafeBufferPointer(start: ch, count: Int(dstBuffer.frameLength)))
        return trimSilence ? trimLeadingSilence(outArray) : outArray
    }

    static func trimLeadingSilence(_ samples: [Float], threshold: Float = 0.0025) -> [Float] {
        guard let firstNonSilent = samples.firstIndex(where: { abs($0) >= threshold }) else {
            return samples
        }
        // Keep 6 samples (~0.12ms) before attack for click-free start
        let start = max(0, firstNonSilent - 6)
        return Array(samples[start...])
    }
}
