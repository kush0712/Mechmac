import SwiftUI

struct ControlWindowView: View {
    @Bindable var controller: AppController
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            headerSection

            if !controller.hasInputPermission {
                permissionStrip
            }

            Divider().overlay(RazerTheme.hairline)

            soundControls

            Divider().overlay(RazerTheme.hairline)

            feelControls

            Divider().overlay(RazerTheme.hairline)

            footerSection
        }
        .padding(.horizontal, 22)
        .padding(.top, 14)
        .padding(.bottom, 18)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        .background(RazerTheme.canvas)
        .tint(RazerTheme.green)
        .preferredColorScheme(.dark)
    }

    private var headerSection: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Mechmac")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(RazerTheme.textPrimary)

                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(RazerTheme.textSecondary)
                }
            }

            Spacer()

            Toggle("On", isOn: $controller.isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    private var statusColor: Color {
        if !controller.isEnabled { return RazerTheme.textSecondary }
        if !controller.hasInputPermission || controller.effectiveMuteReason != nil { return RazerTheme.amber }
        return RazerTheme.green
    }

    private var statusText: String {
        if !controller.hasInputPermission { return "Permission needed" }
        if let reason = controller.effectiveMuteReason { return reason }
        return "Ready — start typing"
    }

    private var permissionStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Allow Mechmac to hear when you type. Nothing is saved or sent anywhere.")
                .font(.callout)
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
                .buttonStyle(RazerSecondaryButtonStyle())
            }
        }
        .padding(14)
        .background(RazerTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(RazerTheme.hairline, lineWidth: 1)
        )
    }

    private var soundControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Keyboard sound")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(RazerTheme.textPrimary)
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
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Volume")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(RazerTheme.textPrimary)
                    Spacer()
                    Text("\(Int(controller.masterVolume * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(RazerTheme.textSecondary)
                }
                Slider(value: $controller.masterVolume, in: 0...1.5)
            }
        }
    }

    private var feelControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            toggleRow(
                title: "React to typing force",
                subtitle: "Louder when you type harder",
                isOn: $controller.forceAwareEnabled,
                disabled: !controller.isForceSensorAvailable
            )

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text("Trackpad tap")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(RazerTheme.textPrimary)
                            if controller.isHapticsAvailable {
                                Button("Test") {
                                    controller.testHapticPulseOnly()
                                }
                                .buttonStyle(RazerSecondaryButtonStyle(compact: true))
                            }
                        }
                        Text("Subtle vibration through the trackpad")
                            .font(.caption)
                            .foregroundStyle(RazerTheme.textSecondary)
                    }
                    Spacer()
                    Toggle("", isOn: $controller.hapticsEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(!controller.isHapticsAvailable)
                }

                if controller.hapticsEnabled && controller.isHapticsAvailable {
                    Picker("Tap strength", selection: $controller.hapticIntensity) {
                        ForEach(HapticIntensity.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }
            }

            toggleRow(
                title: "Extra bass thump",
                subtitle: "Adds a deeper tap through Mac speakers",
                isOn: $controller.speakerThumpEnabled,
                disabled: false
            )
        }
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>, disabled: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(RazerTheme.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(RazerTheme.textSecondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(disabled)
        }
    }

    private var footerSection: some View {
        HStack {
            Button("Preferences…") {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(RazerTheme.textSecondary)

            Spacer()

            Button("Quit") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(RazerTheme.textSecondary)
        }
    }
}
