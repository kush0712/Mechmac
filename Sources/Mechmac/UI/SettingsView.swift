import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var controller: AppController

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }

            soundFeelTab
                .tabItem { Label("Sound & Feel", systemImage: "waveform") }

            systemTab
                .tabItem { Label("System", systemImage: "info.circle") }
        }
        .frame(width: 460, height: 370)
        .padding(8)
        .background(RazerTheme.canvas)
        .tint(RazerTheme.green)
        .preferredColorScheme(.dark)
    }

    private var generalTab: some View {
        Form {
            Section("Startup & Auto-Mute") {
                Toggle("Open Mechmac when you log in", isOn: $controller.launchAtLogin)
                Toggle("Mute when using an external keyboard", isOn: $controller.autoMuteExternalKeyboard)
                Toggle("Mute during calls (mic active)", isOn: $controller.autoMuteDuringCall)
                Toggle("Mute on Bluetooth headphones", isOn: $controller.autoMuteOnBluetooth)
            }

            Section("Muted Apps") {
                if controller.excludedBundleIDs.isEmpty {
                    Text("No apps muted.")
                        .font(.caption)
                        .foregroundStyle(RazerTheme.textSecondary)
                } else {
                    ForEach(controller.excludedBundleIDs, id: \.self) { bid in
                        HStack {
                            Text(bid)
                                .font(.caption)
                            Spacer()
                            Button("Remove") {
                                controller.toggleExcludedApp(bid)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                        }
                    }
                }

                Button("Add App…") {
                    pickAppToExclude()
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private var soundFeelTab: some View {
        Form {
            Section("Keyboard Sound") {
                Toggle("Play key release sound", isOn: $controller.playKeyUpSounds)
                LabeledContent("Left-to-right sound") {
                    HStack {
                        Slider(value: $controller.stereoWidth, in: 0...1)
                        Text("\(Int(controller.stereoWidth * 100))%")
                            .font(.caption.monospacedDigit())
                            .frame(width: 38, alignment: .trailing)
                    }
                }
                Toggle("Extra bass thump through speakers", isOn: $controller.speakerThumpEnabled)
            }

            Section("Touch & Feel") {
                Toggle("React to typing force", isOn: $controller.forceAwareEnabled)
                    .disabled(!controller.isForceSensorAvailable)

                Toggle("Trackpad tap on keypress", isOn: $controller.hapticsEnabled)
                    .disabled(!controller.isHapticsAvailable)

                if controller.hapticsEnabled {
                    Picker("Tap strength", selection: $controller.hapticIntensity) {
                        ForEach(HapticIntensity.allCases) { level in
                            Text(level.label).tag(level)
                        }
                    }
                }
            }

            Section("Custom Sounds") {
                HStack {
                    Button("Import Sound Pack…") {
                        controller.importSoundPackFolder()
                    }
                    Spacer()
                    Button("Open Packs Folder") {
                        NSWorkspace.shared.open(SoundPackLoader.userPacksDirectory)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private var systemTab: some View {
        Form {
            Section("Status") {
                LabeledContent("Keyboard permission") {
                    Text(controller.hasInputPermission ? "Allowed" : "Needed")
                        .foregroundStyle(controller.hasInputPermission ? RazerTheme.green : RazerTheme.amber)
                }
                LabeledContent("Audio delay") {
                    Text("\(String(format: "%.1f", controller.estimatedBufferLatencyMs)) ms (\(controller.audioBufferFrames) frames)")
                        .font(.body.monospacedDigit())
                }
                LabeledContent("Audio output") {
                    Text(controller.isBluetoothOutput ? "Bluetooth (adds slight delay)" : "Built-in / Wired")
                }
                LabeledContent("Typing force sensor") {
                    Text(controller.isForceSensorAvailable ? "Active" : "Not available")
                        .foregroundStyle(controller.isForceSensorAvailable ? RazerTheme.green : RazerTheme.textSecondary)
                }
                LabeledContent("Trackpad haptics") {
                    Text(controller.isHapticsAvailable ? "Ready" : "Not available")
                        .foregroundStyle(controller.isHapticsAvailable ? RazerTheme.green : RazerTheme.textSecondary)
                }
            }

            Section("Privacy") {
                Text("Mechmac only checks which key was pressed so it can play the matching sound. Nothing is ever saved, logged, or sent online.")
                    .font(.caption)
                    .foregroundStyle(RazerTheme.textSecondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func pickAppToExclude() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK,
           let url = panel.url,
           let bundle = Bundle(url: url),
           let bid = bundle.bundleIdentifier,
           !controller.excludedBundleIDs.contains(bid) {
            controller.toggleExcludedApp(bid)
        }
    }
}
