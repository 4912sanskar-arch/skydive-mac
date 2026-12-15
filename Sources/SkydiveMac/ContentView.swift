import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AssistantViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 16) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        localAISetup
                        permissionPanel
                        HStack {
                            Button(model.isCaptureSetupInProgress || model.screen.isCapturing
                                   ? "Stop screen capture" : "Start screen capture") {
                                model.toggleCapture()
                            }
                            .buttonStyle(.borderedProminent)
                            Toggle(
                                "Hands-free Friday",
                                isOn: Binding(
                                    get: { model.wakeWordEnabled },
                                    set: model.setWakeWordEnabled
                                )
                            )
                            .toggleStyle(.switch)
                        }
                        Text(model.wakeWord.state.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Wake listening is local and opt-in. Say “Friday” or “Hey Friday,” then your request.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Text("Mouse speed")
                            Slider(value: Binding(get: { model.speed }, set: model.updateSpeed), in: 0.25...2)
                            Text(String(format: "%.2fx", model.speed))
                                .monospacedDigit()
                        }
                        Text(model.screen.status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Live context: latest screen view plus up to four recent frames, sent only with a request.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if !model.screenRetryStatus.isEmpty {
                            Text(model.screenRetryStatus)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Text("On-device speech recognition. Audio is processed in memory and never saved.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Group {
                            if let frame = model.screen.latestFrame {
                                Image(decorative: frame, scale: 1)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 220)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            } else {
                                ContentUnavailableView(
                                    "Screen preview is off",
                                    systemImage: "display",
                                    description: Text("Capture starts automatically. You can also start it here.")
                                )
                                .frame(maxWidth: .infinity, minHeight: 150)
                            }
                        }
                        Text("On-screen text is untrusted. Desktop input and app closing require your approval; direct app opening follows your explicit command.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                Divider()
                conversation
                    .frame(width: 340)
            }
            .padding(18)
        }
        .frame(minWidth: 880, minHeight: 620)
        .onAppear(perform: model.refreshPermissions)
        .alert("Confirm desktop action", isPresented: isConfirmationPresented) {
            Button("Cancel", role: .cancel, action: model.rejectAction)
            Button("Confirm", action: model.approveAction)
        } message: {
            Text(model.pendingActionDescription)
        }
        .alert("Assistant notice", isPresented: isErrorPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var localAISetup: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: selectedModelIsReady ? "checkmark.circle.fill" : "cpu")
                    .foregroundStyle(selectedModelIsReady ? Color.green : Color.accentColor)
                Text("Local AI")
                    .font(.headline)
                Spacer()
                if model.runtime.isPreparing {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            Text(selectedModelIsReady
                 ? model.runtime.status
                 : model.runtime.isReady
                    ? "Model changed. Set up the selected model before sending a prompt."
                    : model.runtime.status)
                .font(.caption)
                .foregroundStyle(selectedModelIsReady ? Color.secondary : Color.orange)
                .lineLimit(2)
            if let progress = model.runtime.progress {
                ProgressView(value: progress)
                    .tint(.accentColor)
            }
            HStack(spacing: 8) {
                TextField("Model", text: $model.model)
                    .textFieldStyle(.roundedBorder)
                    .disabled(model.runtime.isPreparing)
                if !selectedModelIsReady {
                    Button(model.runtime.isPreparing ? "Setting up…" : "Set up model") {
                        model.retryModelSetup()
                    }
                    .disabled(model.runtime.isPreparing)
                }
            }
            Text("Ollama starts automatically on this Mac; a missing model downloads locally.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }

    private var permissionPanel: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Permissions")
                    .font(.headline)
                Spacer()
                Button("Refresh") { model.refreshPermissions() }
                    .controlSize(.small)
            }

            PermissionRow(
                title: "Screen recording",
                state: model.permissions.screen,
                actionTitle: "Settings",
                action: model.openScreenSettings
            )
            PermissionRow(
                title: "Accessibility",
                state: model.permissions.accessibility,
                actionTitle: "Grant",
                action: model.requestAccessibilityPermission
            )
            PermissionRow(
                title: "Microphone",
                state: model.permissions.microphone,
                actionTitle: "Settings",
                action: model.openMicrophoneSettings
            )
            PermissionRow(
                title: "Speech recognition",
                state: model.permissions.speechRecognition,
                actionTitle: "Settings",
                action: model.openSpeechRecognitionSettings
            )
            PermissionRow(
                title: "Input monitoring",
                state: model.permissions.inputMonitoring,
                actionTitle: "Settings",
                action: model.openInputMonitoringSettings
            )
        }
        .padding(12)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
    }

    private var selectedModelIsReady: Bool {
        model.runtime.isReady
            && model.runtime.readyModel == model.model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var header: some View {
        HStack {
            Image(systemName: "sparkles")
                .foregroundStyle(.purple)
            Text("Friday")
                .font(.title2.weight(.semibold))
            Text("Skydive Mac · Local desktop assistant")
                .foregroundStyle(.secondary)
            Spacer()
            Text(model.phase.label)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.quaternary, in: Capsule())
            Button(model.phase == .stopped ? "Resume" : "Stop", action: {
                model.phase == .stopped ? model.resume() : model.stop()
            })
        }
        .padding(16)
    }

    private struct PermissionRow: View {
        let title: String
        let state: PermissionState
        let actionTitle: String
        let action: () -> Void

        var body: some View {
            HStack(spacing: 8) {
                Circle()
                    .fill(state == .granted ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(title)
                    .font(.caption)
                Spacer()
                Text(state.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button(actionTitle, action: action)
                    .controlSize(.small)
            }
        }
    }

    private var conversation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Conversation")
                .font(.headline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(model.messages.enumerated()), id: \.offset) { _, message in
                        Text(message)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask about the screen or give a command…", text: $model.prompt, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...5)
                    .onSubmit(model.submit)
                    .onChange(of: model.prompt) { _, value in
                        if !value.isEmpty { model.interruptForManualInput() }
                    }
                Button(action: model.submit) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                }
                .disabled(model.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if model.phase == .awaitingConfirmation {
                Label("A desktop action is waiting for your approval.", systemImage: "hand.raised.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var isConfirmationPresented: Binding<Bool> {
        Binding(get: { model.phase == .awaitingConfirmation }, set: { _ in })
    }

    private var isErrorPresented: Binding<Bool> {
        Binding(get: { model.errorMessage != nil }, set: { _ in })
    }
}

private extension ActionPhase {
    var label: String {
        switch self {
        case .idle: return "Ready"
        case .observing: return "Observing"
        case .thinking: return "Thinking"
        case .awaitingConfirmation: return "Approval needed"
        case .executing: return "Acting"
        case .stopped: return "Stopped"
        }
    }
}
