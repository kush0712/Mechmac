import Foundation
import IOKit
import IOKit.hid
import os

final class MotionForceSensor: @unchecked Sendable {
    private struct Sample {
        var timestampNs: UInt64 = 0
        var deltaG: Double = 0
    }

    private var lock = os_unfair_lock()
    private var ring = [Sample](repeating: Sample(), count: 64)
    private var head: Int = 0
    private var hapticBlankUntilNs: UInt64 = 0

    private var baselineX: Double = 0
    private var baselineY: Double = 0
    private var baselineZ: Double = -1.0
    private var initializedBaseline = false

    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private var hidManager: IOHIDManager?
    private var reportBuffers: [UnsafeMutablePointer<UInt8>] = []

    private(set) var isAvailable: Bool = false
    private var isRunning: Bool = false

    init() {
        probeAvailability()
    }

    deinit {
        stop()
    }

    func probeAvailability() {
        var iter: io_iterator_t = 0
        let matchDict = IOServiceMatching("AppleSPUHIDDriver")
        if IOServiceGetMatchingServices(kIOMainPortDefault, matchDict, &iter) == KERN_SUCCESS {
            let first = IOIteratorNext(iter)
            isAvailable = (first != 0)
            if first != 0 { IOObjectRelease(first) }
            IOObjectRelease(iter)
        } else {
            isAvailable = false
        }
    }

    func start() {
        guard isAvailable, !isRunning else { return }
        isRunning = true

        let t = Thread { [weak self] in
            self?.runSensorLoop()
        }
        t.name = "Mechmac.MotionForceSensor"
        t.qualityOfService = .userInteractive
        self.thread = t
        t.start()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        if let rl = runLoop {
            CFRunLoopStop(rl)
        }
        runLoop = nil
        thread = nil
        if let mgr = hidManager {
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        hidManager = nil
        for buf in reportBuffers {
            buf.deallocate()
        }
        reportBuffers.removeAll()
    }

    func notifyHapticFired() {
        let now = DispatchTime.now().uptimeNanoseconds
        os_unfair_lock_lock(&lock)
        // Blank 25 ms after trackpad buzz so actuator shake does not inflate force reading
        hapticBlankUntilNs = now + 25_000_000
        os_unfair_lock_unlock(&lock)
    }

    /// Reads peak chassis acceleration over the last `lookbackMs` and normalizes to [0.0, 1.0].
    func recentForceNormalized(lookbackMs: UInt64 = 14) -> Float {
        let now = DispatchTime.now().uptimeNanoseconds
        let windowStart = now > (lookbackMs * 1_000_000) ? (now - lookbackMs * 1_000_000) : 0

        os_unfair_lock_lock(&lock)
        var peak: Double = 0
        for s in ring where s.timestampNs >= windowStart && s.timestampNs <= now {
            if s.deltaG > peak { peak = s.deltaG }
        }
        os_unfair_lock_unlock(&lock)

        // Typical light tap on MacBook Air M4 aluminum deck ~0.015g, heavy strike ~0.18g+
        let minG = 0.010
        let maxG = 0.160
        let norm = (peak - minG) / (maxG - minG)
        return Float(max(0.0, min(1.0, norm)))
    }

    private func runSensorLoop() {
        wakeSPUDrivers()

        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [
            kIOHIDPrimaryUsagePageKey: 0xFF00,
            kIOHIDPrimaryUsageKey: 3
        ] as CFDictionary)

        guard IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            isRunning = false
            return
        }
        self.hidManager = mgr

        let devices = (IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>) ?? []
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let currentRL = CFRunLoopGetCurrent() else {
            isRunning = false
            return
        }
        self.runLoop = currentRL

        var attachedCount = 0
        for dev in devices {
            let prod = (IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String) ?? "?"
            // Skip "Apple Internal Keyboard / Trackpad" usage-3 pseudo-device; match raw SPU IMU
            if prod != "?" && !prod.localizedCaseInsensitiveContains("SPU") {
                continue
            }
            if IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess {
                let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 256)
                reportBuffers.append(buf)
                IOHIDDeviceRegisterInputReportCallback(dev, buf, 256, { context, _, _, _, _, report, len in
                    guard let context, len >= 18 else { return }
                    let sensor = Unmanaged<MotionForceSensor>.fromOpaque(context).takeUnretainedValue()
                    sensor.handleReport(report: report, length: len)
                }, selfPtr)
                IOHIDDeviceScheduleWithRunLoop(dev, currentRL, CFRunLoopMode.defaultMode.rawValue)
                attachedCount += 1
            }
        }

        if attachedCount == 0 {
            isAvailable = false
            isRunning = false
            return
        }

        while isRunning {
            CFRunLoopRunInMode(.defaultMode, 0.5, false)
        }
    }

    private func wakeSPUDrivers() {
        var iter: io_iterator_t = 0
        let matchDict = IOServiceMatching("AppleSPUHIDDriver")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matchDict, &iter) == KERN_SUCCESS else {
            return
        }
        while case let svc = IOIteratorNext(iter), svc != 0 {
            _ = IORegistryEntrySetCFProperty(svc, "SensorPropertyReportingState" as CFString, 1 as CFNumber)
            _ = IORegistryEntrySetCFProperty(svc, "SensorPropertyPowerState" as CFString, 1 as CFNumber)
            _ = IORegistryEntrySetCFProperty(svc, "ReportInterval" as CFString, 1250 as CFNumber)
            IOObjectRelease(svc)
        }
        IOObjectRelease(iter)
    }

    private func handleReport(report: UnsafeMutablePointer<UInt8>, length: CFIndex) {
        let raw = UnsafeRawPointer(report)
        let x = Double(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: 6, as: Int32.self))) / 65536.0
        let y = Double(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: 10, as: Int32.self))) / 65536.0
        let z = Double(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: 14, as: Int32.self))) / 65536.0

        if !initializedBaseline {
            baselineX = x
            baselineY = y
            baselineZ = z
            initializedBaseline = true
            return
        }

        let alpha = 0.05
        baselineX += alpha * (x - baselineX)
        baselineY += alpha * (y - baselineY)
        baselineZ += alpha * (z - baselineZ)

        let dx = x - baselineX
        let dy = y - baselineY
        let dz = z - baselineZ
        let deltaG = sqrt(dx * dx + dy * dy + dz * dz)

        let now = DispatchTime.now().uptimeNanoseconds
        os_unfair_lock_lock(&lock)
        if now >= hapticBlankUntilNs {
            ring[head] = Sample(timestampNs: now, deltaG: deltaG)
            head = (head + 1) & (ring.count - 1)
        }
        os_unfair_lock_unlock(&lock)
    }
}
