import SwiftUI

struct SidebarView: View {
    @ObservedObject var appState: AppState
    @State private var showVoiceChatWarning = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Session Timer
                GroupBox("Session Timer") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(appState.formattedTimer)
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 4)

                        HStack(spacing: 8) {
                            Button(appState.isTimerRunning ? "Pause" : "Start") {
                                appState.toggleTimer()
                            }
                            .buttonStyle(.borderedProminent)
                            .frame(maxWidth: .infinity)

                            Button("Reset") {
                                appState.resetTimer()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(6)
                }

                // Local Scratchpad
                GroupBox("Scratchpad") {
                    VStack(alignment: .leading, spacing: 6) {
                        TextEditor(text: $appState.scratchpad)
                            .font(.system(size: 13))
                            .frame(minHeight: 150)
                            .scrollContentBackground(.hidden)
                            .padding(4)
                            .background(Color(nsColor: .textBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 6))

                        HStack {
                            Text("Saved locally on this Mac")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if !appState.scratchpad.isEmpty {
                                Button("Clear") {
                                    appState.scratchpad = ""
                                }
                                .font(.subheadline)
                                .buttonStyle(.link)
                            }
                        }
                    }
                    .padding(6)
                }

                // Window & Comfort Controls
                GroupBox("Window & Comfort") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Always on Top", isOn: $appState.alwaysOnTop)
                        Toggle("Mute Audio", isOn: $appState.isMuted)
                        Toggle("Mute Embedded Audio", isOn: $appState.muteEmbeddedAudio)
                        Toggle("Keep Active (No App Nap)", isOn: $appState.preventAppNap)
                        Toggle("Turn Alerts (Action Needed!)", isOn: $appState.turnAlertsEnabled)
                        Toggle("Enable Voice Chat", isOn: Binding(
                            get: { appState.voiceChatEnabled },
                            set: { newValue in
                                if newValue {
                                    if !appState.voiceChatEnabled { showVoiceChatWarning = true }
                                } else {
                                    appState.voiceChatEnabled = false
                                }
                            }
                        ))
                        Text("Optional. Off by default to prevent the Local Network prompt.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        Divider()

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Volume")
                                Spacer()
                                Text(appState.isMuted ? "Muted" : "\(Int((appState.volume * 100).rounded()))%")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .font(.subheadline)
                            Slider(value: $appState.volume, in: 0.0...1.0, step: 0.05)
                                .accessibilityLabel("Volume")
                                .disabled(appState.isMuted)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Opacity")
                                Spacer()
                                Text("\(Int((appState.windowOpacity * 100).rounded()))%")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .font(.subheadline)
                            Slider(value: $appState.windowOpacity, in: 0.5...1.0, step: 0.05)
                            .accessibilityLabel("Opacity")
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Warm Tint")
                                Spacer()
                                Text("\(Int(((appState.warmTint / 0.35) * 100).rounded()))%")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .font(.subheadline)
                            Slider(value: $appState.warmTint, in: 0.0...0.35, step: 0.01)
                            .accessibilityLabel("Warm Tint")
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Zoom")
                                Spacer()
                                Button("\(Int((appState.zoomLevel * 100).rounded()))%") {
                                    appState.resetZoom()
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .help("Click to reset zoom to 100%")
                            }
                            .font(.subheadline)
                            Slider(value: $appState.zoomLevel, in: 0.5...2.0, step: 0.1)
                                .accessibilityLabel("Zoom")
                        }
                    }
                    .padding(6)
                }

                // Quick Links & Hotkey
                GroupBox("Shortcuts") {
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Show / Hide Window")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button(appState.isRecordingHotKey ? "Press keys…" : appState.hotKey.displayString) {
                                    appState.toggleHotKeyRecording()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .font(.system(.subheadline, design: .monospaced))
                                .help("Click, then press a new global shortcut (Esc cancels)")
                            }
                            if appState.isRecordingHotKey {
                                Text("Press a shortcut with ⌘, ⌥, or ⌃. Esc cancels.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            if appState.hotKeyRegistrationFailed {
                                Label("That shortcut is already taken by another app. Try another.", systemImage: "exclamationmark.triangle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.orange)
                            }
                        }

                        Divider()

                        shortcutRow("Corner PiP Mode", "⌘⇧F")
                        shortcutRow("Reset Window Size", "⌥⌘0")
                        shortcutRow("Toggle Full Screen", "⌃⌘F")
                        shortcutRow("Mute Audio", "⌘⇧M")
                        shortcutRow("Always on Top", "⌘⇧P")
                        shortcutRow("Toggle Panel", "⌘⇧S")
                        shortcutRow("Reload Page", "⌘R")

                        Divider()

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Corner PiP Size")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Picker("Corner PiP Size", selection: $appState.pipSizePreset) {
                                ForEach(PiPSizePreset.allCases) { preset in
                                    Text(preset.title).tag(preset)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }

                        Button {
                            appState.toggleCompactPiP()
                        } label: {
                            Label(
                                appState.isCompactPiP ? "Restore Window Size" : "Corner PiP Mode",
                                systemImage: appState.isCompactPiP ? "pip.exit" : "pip.enter"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        Button {
                            appState.resetWindowToDefaultSize()
                        } label: {
                            Label("Reset Window to Default Size", systemImage: "arrow.down.right.and.arrow.up.left")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        Button {
                            appState.toggleFullScreen()
                        } label: {
                            Label("Toggle Full Screen", systemImage: "arrow.up.left.and.arrow.down.right")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(!appState.canToggleFullScreen)
                        .help(appState.fullScreenControlHelp)
                        Button {
                            appState.openInDefaultBrowser()
                        } label: {
                            Label("Open in Default Browser", systemImage: "safari")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        Button(role: .destructive) {
                            appState.onClearSiteData?()
                        } label: {
                            Label("Sign Out / Clear Site Data…", systemImage: "rectangle.portrait.and.arrow.right")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(6)
                }
            }
            .padding(12)
        }
        .frame(width: AppState.sidebarWidth)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(.blue)
        .onDisappear {
            appState.stopHotKeyRecording()
        }
        .alert("Enable Voice Chat?", isPresented: $showVoiceChatWarning) {
            Button("Cancel", role: .cancel) {}
            Button("Enable Voice Chat") {
                appState.voiceChatEnabled = true
            }
        } message: {
            Text("Colonist voice chat uses WebRTC to connect. Enabling it reloads the page and may show the macOS Local Network prompt. Microphone access is a separate prompt. Voice chat is optional.")
        }
    }

    @ViewBuilder
    private func shortcutRow(_ label: String, _ keys: String) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(keys)
                .font(.system(.subheadline, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }
}
