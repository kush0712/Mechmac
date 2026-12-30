import Carbon
import CoreGraphics
import Foundation
import IOKit.hid

final class InputMonitor: @unchecked Sendable {
    var onKeyEvent: (@Sendable (KeyEventInfo) -> Void)?
    var onStatusChanged: (@Sendable () -> Void)?

    private var tapThread: Thread?
    private var tapRunLoop: CFRunLoop?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var secureTimer: Timer?

    private var hidManager: IOHIDManager?
    private var lastModifierFlags: CGEventFlags = []

    private(set) var hasPermission: Bool = false
    private(set) var isSecureInputPaused: Bool = false
    private(set) var isExternalKeyboardActive: Bool = false
    private(set) var isRunning: Bool = false

    private var stereoWidth: Float = 0.42

    init() {
        hasPermission = CGPreflightListenEventAccess()
        isSecureInputPaused = IsSecureEventInputEnabled()
        if !hasPermission {
            DispatchQueue.main.async { [weak self] in
                self?.startPermissionPolling()
            }
        }
    }

    deinit {
        stop()
    }

    private var permissionPollTimer: Timer?

    private func startPermissionPolling() {
        permissionPollTimer?.invalidate()
        permissionPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.refreshPermissionStatus() {
                self.permissionPollTimer?.invalidate()
                self.permissionPollTimer = nil
            }
        }
    }

    func updateStereoWidth(_ width: Float) {
        stereoWidth = max(0, min(1, width))
    }

    @discardableResult
    func refreshPermissionStatus() -> Bool {
        let current = CGPreflightListenEventAccess()
        if current != hasPermission {
            hasPermission = current
            DispatchQueue.main.async { [weak self] in
                self?.onStatusChanged?()
            }
        }
        return current
    }

    func requestPermission() {
        _ = CGRequestListenEventAccess()
        _ = refreshPermissionStatus()
    }

    func start() {
        guard !isRunning else { return }
        guard refreshPermissionStatus() else { return }

        isRunning = true
        let t = Thread { [weak self] in
            self?.runEventTapLoop()
        }
        t.name = "Mechmac.CGEventTap"
        t.qualityOfService = .userInteractive
        tapThread = t
        t.start()

        DispatchQueue.main.async { [weak self] in
            self?.startSecureInputPolling()
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false

        DispatchQueue.main.async { [weak self] in
            self?.secureTimer?.invalidate()
            self?.secureTimer = nil
        }

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let rl = tapRunLoop {
            CFRunLoopStop(rl)
        }
        eventTap = nil
        runLoopSource = nil
        tapRunLoop = nil
        tapThread = nil

        if let mgr = hidManager {
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        hidManager = nil
    }

    private func startSecureInputPolling() {
        secureTimer?.invalidate()
        secureTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            let secure = IsSecureEventInputEnabled()
            if secure != self.isSecureInputPaused {
                self.isSecureInputPaused = secure
                self.onStatusChanged?()
            }
            _ = self.refreshPermissionStatus()
        }
    }

    private func runEventTapLoop() {
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<InputMonitor>.fromOpaque(refcon).takeUnretainedValue()
                monitor.handleCGEvent(type: type, event: event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: selfPtr
        ) else {
            isRunning = false
            DispatchQueue.main.async { [weak self] in
                _ = self?.refreshPermissionStatus()
            }
            return
        }

        guard let currentRL = CFRunLoopGetCurrent() else {
            isRunning = false
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.eventTap = tap
        self.runLoopSource = source
        self.tapRunLoop = currentRL

        CFRunLoopAddSource(currentRL, source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        setupKeyboardOriginWatcher(on: currentRL)

        while isRunning {
            CFRunLoopRunInMode(.defaultMode, 0.5, false)
        }
    }

    /// Passive IOHIDManager watcher that detects whether keystrokes originate from an external keyboard.
    private func setupKeyboardOriginWatcher(on runLoop: CFRunLoop) {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard
        ] as CFDictionary)

        guard IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            return
        }
        self.hidManager = mgr

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(mgr, { context, _, sender, value in
            guard let context, let sender else { return }
            let monitor = Unmanaged<InputMonitor>.fromOpaque(context).takeUnretainedValue()
            let elem = IOHIDValueGetElement(value)
            let usagePage = IOHIDElementGetUsagePage(elem)
            guard usagePage == UInt32(kHIDPage_KeyboardOrKeypad) else { return }

            let dev = unsafeBitCast(sender, to: IOHIDDevice.self)
            let builtIn = (IOHIDDeviceGetProperty(dev, kIOHIDBuiltInKey as CFString) as? Bool) ?? false
            let isExternal = !builtIn
            if isExternal != monitor.isExternalKeyboardActive {
                monitor.isExternalKeyboardActive = isExternal
                DispatchQueue.main.async {
                    monitor.onStatusChanged?()
                }
            }
        }, selfPtr)

        IOHIDManagerScheduleWithRunLoop(mgr, runLoop, CFRunLoopMode.defaultMode.rawValue)
    }

    private func handleCGEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }

        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))

        if type == .keyDown || type == .keyUp {
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
                return
            }
            let info = KeyEventInfo(
                keyCode: keyCode,
                isKeyDown: (type == .keyDown),
                zone: KeyMapper.zone(for: keyCode),
                pan: KeyMapper.pan(for: keyCode, width: stereoWidth)
            )
            onKeyEvent?(info)
            return
        }

        if type == .flagsChanged && KeyMapper.isModifierKey(keyCode) {
            let flags = event.flags
            let isDown: Bool
            if let mapped = KeyMapper.isModifierDown(keyCode: keyCode, flags: flags) {
                isDown = mapped
            } else {
                isDown = flags.rawValue > lastModifierFlags.rawValue
            }
            lastModifierFlags = flags

            let info = KeyEventInfo(
                keyCode: keyCode,
                isKeyDown: isDown,
                zone: .modifier,
                pan: KeyMapper.pan(for: keyCode, width: stereoWidth)
            )
            onKeyEvent?(info)
        }
    }
}
