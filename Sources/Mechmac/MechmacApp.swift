import AppKit
import Foundation
import RealtimeAudioCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var onShowControlWindow: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let nc = DistributedNotificationCenter.default()
        nc.addObserver(
            forName: Notification.Name("io.kushagra.Mechmac.reopen"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onShowControlWindow?()
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.onShowControlWindow?()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        onShowControlWindow?()
        return true
    }
}

@main
struct MechmacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var controller: AppController
    @Environment(\.openWindow) private var openWindow

    init() {
        if CommandLine.arguments.contains("--self-test") {
            SelfTest.runAll()
            exit(0)
        }

        // Single-instance check: focus existing instance instead of creating duplicate menu bar icons
        if let bid = Bundle.main.bundleIdentifier,
           !CommandLine.arguments.contains("--relaunching") {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                DistributedNotificationCenter.default().postNotificationName(
                    Notification.Name("io.kushagra.Mechmac.reopen"),
                    object: nil,
                    userInfo: nil,
                    deliverImmediately: true
                )
                exit(0)
            }
        }

        NSApplication.shared.setActivationPolicy(.accessory)
        _controller = State(initialValue: AppController())
    }

    var body: some Scene {
        Window("Mechmac", id: "control") {
            ControlWindowView(controller: controller)
                .onAppear {
                    wireReopenHandler()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)

        MenuBarExtra {
            MenuBarView(controller: controller, onOpenWindow: showControlWindow)
        } label: {
            Image(systemName: controller.effectiveMuteReason == nil ? "command.square.fill" : "command.square")
                .onAppear {
                    wireReopenHandler()
                }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(controller: controller)
        }
    }

    private func wireReopenHandler() {
        appDelegate.onShowControlWindow = { [self] in
            showControlWindow()
        }
    }

    private func showControlWindow() {
        openWindow(id: "control")
        NSApp.activate(ignoringOtherApps: true)
    }
}

private enum SelfTest {
    static func runAll() {
        guard let mixer = kc_mixer_create(48000.0) else {
            fatalError("Failed to create KCAudioMixer")
        }
        defer { kc_mixer_destroy(mixer) }

        let impulse: [Float] = (0..<480).map { i in
            sin(Float(i) * 0.1) * exp(-Float(i) / 120.0)
        }
        impulse.withUnsafeBufferPointer { ptr in
            precondition(kc_mixer_register_sample(mixer, 0, ptr.baseAddress, UInt32(impulse.count)) == 0)
        }

        for i in 0..<36 {
            let pan = Float(i % 3 - 1) * 0.5
            precondition(
                kc_mixer_enqueue(
                    mixer,
                    KCTriggerEvent(sampleIndex: 0, gain: 0.8, pitchRatio: 1.0, pan: pan, thumpGain: 0.5)
                )
            )
        }

        var left = [Float](repeating: 0, count: 128)
        var right = [Float](repeating: 0, count: 128)
        kc_mixer_render(mixer, &left, &right, 128)

        precondition(kc_mixer_active_voices(mixer) <= UInt32(KC_MAX_VOICES))
        precondition(left.contains { abs($0) > 0.01 })
        precondition(left.allSatisfy { !$0.isNaN && abs($0) <= 1.0 })
        precondition(right.allSatisfy { !$0.isNaN && abs($0) <= 1.0 })

        precondition(KeyMapper.zone(for: 49) == .space)
        precondition(KeyMapper.zone(for: 36) == .enter)
        precondition(KeyMapper.zone(for: 51) == .backspace)
        precondition(KeyMapper.zone(for: 55) == .modifier)
        precondition(KeyMapper.zone(for: 0) == .alpha)
        precondition(KeyMapper.pan(for: 0, width: 0.5) < 0)
        precondition(KeyMapper.pan(for: 37, width: 0.5) > 0)

        let packs = SoundPackLoader.discoverPacks()
        precondition(packs.count >= 9, "Expected >= 9 built-in sound packs, got \(packs.count)")
        for pack in packs where pack.isBuiltIn {
            do {
                let bank = try SoundPackLoader.loadPack(pack)
                precondition(!bank.pcmSamples.isEmpty)
                precondition(bank.downIndices[.alpha]?[.medium] != nil)
                precondition(bank.downIndices[.space]?[.medium] != nil)
            } catch {
                fatalError("Failed loading built-in pack \(pack.id): \(error)")
            }
        }

        print("Mechmac self-test passed: mixer, key mapper, and \(packs.count) sound packs verified.")
    }
}
