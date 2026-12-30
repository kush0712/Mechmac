import SwiftUI

struct MenuBarView: View {
    @Bindable var controller: AppController
    var onOpenWindow: () -> Void = {}
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection

            if !controller.hasInputPermission {
                permissionBanner
            } else if let reason = controller.effectiveMuteReason, controller.isEnabled {
                statusRow(text: reason, color: RazerTheme.amber)
            } else if controller.isBluetoothOutput && controller.isEnabled {
                statusRow(text: "Bluetooth headphones add slight delay", color: RazerTheme.amber)
            }

            Divider().overlay(RazerTheme.hairline)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Keyboard sound")
                        .font(.caption)
                        .foregroundStyle(RazerTheme.textSecondary)
                    Spacer()
                    Button("Test") {
                        controller.previewKeystroke()
                    }
                    .buttonStyle(RazerSecondaryButtonStyle(compact: true))
                }

                Picker("Keyboard sound", selection: $controller.selectedPackID) {
                    ForEach(controller.availablePacks) { pack in
                        Text("\(pack.name) · \(pack.switchType)").tag(pack.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                HStack(spacing: 8) {
                    Image(systemName: "speaker.wave.2")
                        .font(.caption)
                        .foregroundStyle(RazerTheme.textSecondary)
                    Slider(value: $controller.masterVolume, in: 0...1.5)
                    Text("\(Int(controller.masterVolume * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(RazerTheme.textSecondary)
                        .frame(width: 36, alignment: .trailing)
                }
            }

            Divider().overlay(RazerTheme.hairline)

            VStack(alignment: .leading, spacing: 9) {
                Toggle("React to typing force", isOn: $controller.forceAwareEnabled)
                    .disabled(!controller.isForceSensorAvailable)

                Toggle("Trackpad tap", isOn: $controller.hapticsEnabled)
                    .disabled(!controller.isHapticsAvailable)

                if controller.hapticsEnabled && controller.isHapticsAvailable {
                    Picker("Tap strength", selection: $controller.hapticIntensity) {
                        ForEach(HapticIntensity.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }

                Toggle("Extra bass thump", isOn: $controller.speakerThumpEnabled)
            }
            .font(.callout)
            .toggleStyle(.switch)
            .controlSize(.small)

            Divider().overlay(RazerTheme.hairline)

            HStack {
                Button("Open Window") {
                    onOpenWindow()
                }
                .buttonStyle(.borderless)
                .font(.caption)

                Spacer()

                Button("Preferences…") {
                    openSettings()
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(RazerTheme.textSecondary)

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(RazerTheme.textSecondary)
            }
        }
        .padding(16)
        .frame(width: 296)
        .background(RazerTheme.canvas)
        .tint(RazerTheme.green)
        .preferredColorScheme(.dark)
    }

    private var headerSection: some View {
        HStack {
            HStack(spacing: 8) {
                Circle()
                    .fill(controller.hasInputPermission && controller.effectiveMuteReason == nil && controller.isEnabled ? RazerTheme.green : RazerTheme.amber)
                    .frame(width: 6, height: 6)
                Text("Mechmac")
                    .font(.headline)
                    .foregroundStyle(RazerTheme.textPrimary)
            }
            Spacer()
            Toggle("On", isOn: $controller.isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    private var permissionBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Allow Mechmac to hear when you type.")
                .font(.caption)
                .foregroundStyle(RazerTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Open Settings") {
                    controller.requestInputPermission()
                    controller.openInputMonitoringSettings()
                }
                .buttonStyle(RazerPrimaryButtonStyle())

                Button("Restart") {
                    controller.relaunchApp()
                }
                .buttonStyle(RazerSecondaryButtonStyle(compact: true))
            }
        }
    }

    private func statusRow(text: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text(text)
                .font(.caption2)
                .foregroundStyle(RazerTheme.textSecondary)
            Spacer()
        }
    }
}
