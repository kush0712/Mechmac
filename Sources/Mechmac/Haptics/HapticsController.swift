import AppKit
import Foundation
import os

enum HapticIntensity: Int, CaseIterable, Codable, Identifiable, Sendable {
    case light = 0
    case medium = 1
    case strong = 2

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .light: return "Light"
        case .medium: return "Medium"
        case .strong: return "Strong"
        }
    }

    var actuationParams: (id: Int32, flags: UInt32, intensity: Float, timeScale: Float) {
        switch self {
        case .light: return (3, 0, 1.0, 1.0)
        case .medium: return (5, 0, 1.5, 1.0)
        case .strong: return (1, 0, 2.0, 1.0)
        }
    }
}

final class HapticsController: @unchecked Sendable {
    private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias MTDeviceGetDeviceIDFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias MTActuatorCreateFromDeviceIDFn = @convention(c) (UInt64) -> Unmanaged<AnyObject>?
    private typealias MTActuatorOpenFn = @convention(c) (AnyObject) -> Int32
    private typealias MTActuatorCloseFn = @convention(c) (AnyObject) -> Int32
    private typealias MTActuatorIsOpenFn = @convention(c) (AnyObject) -> Bool
    private typealias MTActuatorActuateFn = @convention(c) (AnyObject, Int32, UInt32, Float, Float) -> Int32

    private var frameworkHandle: UnsafeMutableRawPointer?
    private var fnCreateList: MTDeviceCreateListFn?
    private var fnGetDeviceID: MTDeviceGetDeviceIDFn?
    private var fnCreateActuator: MTActuatorCreateFromDeviceIDFn?
    private var fnOpen: MTActuatorOpenFn?
    private var fnClose: MTActuatorCloseFn?
    private var fnIsOpen: MTActuatorIsOpenFn?
    private var fnActuate: MTActuatorActuateFn?

    private var actuator: AnyObject?
    private var lock = os_unfair_lock()
    private var lastTriggerNs: UInt64 = 0
    private var wakeObserver: NSObjectProtocol?

    private(set) var isAvailable: Bool = false

    init() {
        loadFramework()
        connectActuator()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reconnect()
        }
    }

    deinit {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        disconnectActuator()
        if let handle = frameworkHandle {
            dlclose(handle)
        }
    }

    private func loadFramework() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_NOW) else { return }
        frameworkHandle = handle

        guard let sCreateList = dlsym(handle, "MTDeviceCreateList"),
              let sGetID = dlsym(handle, "MTDeviceGetDeviceID"),
              let sCreateAct = dlsym(handle, "MTActuatorCreateFromDeviceID"),
              let sOpen = dlsym(handle, "MTActuatorOpen"),
              let sClose = dlsym(handle, "MTActuatorClose"),
              let sIsOpen = dlsym(handle, "MTActuatorIsOpen"),
              let sActuate = dlsym(handle, "MTActuatorActuate") else {
            return
        }

        fnCreateList = unsafeBitCast(sCreateList, to: MTDeviceCreateListFn.self)
        fnGetDeviceID = unsafeBitCast(sGetID, to: MTDeviceGetDeviceIDFn.self)
        fnCreateActuator = unsafeBitCast(sCreateAct, to: MTActuatorCreateFromDeviceIDFn.self)
        fnOpen = unsafeBitCast(sOpen, to: MTActuatorOpenFn.self)
        fnClose = unsafeBitCast(sClose, to: MTActuatorCloseFn.self)
        fnIsOpen = unsafeBitCast(sIsOpen, to: MTActuatorIsOpenFn.self)
        fnActuate = unsafeBitCast(sActuate, to: MTActuatorActuateFn.self)
    }

    func reconnect() {
        disconnectActuator()
        connectActuator()
    }

    private func connectActuator() {
        guard let fnCreateList, let fnGetDeviceID, let fnCreateActuator, let fnOpen else {
            isAvailable = false
            return
        }
        guard let list = fnCreateList()?.takeRetainedValue() as? [AnyObject], !list.isEmpty else {
            isAvailable = false
            return
        }

        for dev in list {
            var devID: UInt64 = 0
            let ptr = Unmanaged.passUnretained(dev).toOpaque()
            guard fnGetDeviceID(ptr, &devID) == 0,
                  let act = fnCreateActuator(devID)?.takeRetainedValue() else {
                continue
            }
            if fnOpen(act) == 0 {
                os_unfair_lock_lock(&lock)
                self.actuator = act
                os_unfair_lock_unlock(&lock)
                isAvailable = true
                return
            }
        }
        isAvailable = false
    }

    private func disconnectActuator() {
        os_unfair_lock_lock(&lock)
        let act = actuator
        actuator = nil
        os_unfair_lock_unlock(&lock)
        if let act, let fnClose {
            _ = fnClose(act)
        }
    }

    /// Fires a rate-limited trackpad Taptic pulse. Returns true if an actuation occurred.
    @discardableResult
    func trigger(intensity: HapticIntensity) -> Bool {
        guard isAvailable, let fnActuate else { return false }

        let now = DispatchTime.now().uptimeNanoseconds
        os_unfair_lock_lock(&lock)
        // Minimum 12 ms cooldown so rapid bursts don't stall the actuator
        guard now - lastTriggerNs >= 12_000_000, let act = actuator else {
            os_unfair_lock_unlock(&lock)
            return false
        }
        lastTriggerNs = now
        os_unfair_lock_unlock(&lock)

        let p = intensity.actuationParams
        if let fnIsOpen, !fnIsOpen(act), let fnOpen {
            _ = fnOpen(act)
        }
        var res = fnActuate(act, p.id, p.flags, p.intensity, p.timeScale)
        if res != 0 {
            reconnect()
            os_unfair_lock_lock(&lock)
            let fresh = actuator
            os_unfair_lock_unlock(&lock)
            if let fresh {
                res = fnActuate(fresh, p.id, p.flags, p.intensity, p.timeScale)
            }
        }
        return res == 0
    }
}
