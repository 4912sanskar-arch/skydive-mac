import AppKit
import Combine
import Foundation

@MainActor
final class AssistantViewModel: ObservableObject {
    @Published var prompt = ""
    @Published var model = UserDefaults.standard.string(forKey: "localModel")
        .flatMap { $0 == "llava:7b" ? nil : $0 } ?? "qwen2.5vl:3b"
    @Published private(set) var messages: [String] = []
    @Published private(set) var phase: ActionPhase = .idle
    @Published private(set) var errorMessage: String?
    @Published private(set) var speed: Double = {
        let saved = UserDefaults.standard.double(forKey: "mouseSpeed")
        return saved == 0 ? 1 : min(2, max(0.25, saved))
    }()
    @Published private(set) var pendingAction: ProposedAction?
    @Published private(set) var screenRetryStatus = ""
    @Published private(set) var isCaptureSetupInProgress = false
    @Published private(set) var wakeWordEnabled = UserDefaults.standard.bool(forKey: "wakeWordEnabled")

    let screen = ScreenObserver()
    let wakeWord = WakeWordListener()
    let hud = FridayHUDModel()
    let inputMonitor = PhysicalInputMonitor()
    let permissions = PermissionStatus()
    let runtime = OllamaRuntime()

    private let modelClient = LocalModelClient()
    private let executor = ActionExecutor()
    private let overlay = AnnotationOverlay()
    private let hudController: FridayHUDController
    private let speechOutput = FridaySpeechOutput()
    private var machine = ActionStateMachine()
    private var requestTask: Task<Void, Never>?
    private var actionTask: Task<Void, Never>?
    private var activeRequestID: UUID?
    private var activeActionID: UUID?
    private var captureRetryTask: Task<Void, Never>?
    private var voiceTurnActive = false
    private var pendingVoiceReply = ""

    var pendingActionDescription: String {
        pendingAction?.confirmationDescription ?? "Confirm the proposed desktop action?"
    }

    init() {
        hudController = FridayHUDController(model: hud)
        wakeWord.onWake = { [weak self] in
            guard let self else { return }
            self.hud.transcript = ""
            self.hud.status = .listening
            self.hudController.show()
            NSSound(named: NSSound.Name("Ping"))?.play()
        }
        wakeWord.onTranscript = { [weak self] transcript in
            self?.hud.transcript = transcript
        }
        wakeWord.onVoiceLevel = { [weak self] level in
            self?.hud.voiceLevel = level
        }
        wakeWord.onCommand = { [weak self] command in
            self?.runPrompt(command, fromVoice: true)
        }
        wakeWord.onIdle = { [weak self] in self?.hudController.hide() }
        hud.onStop = { [weak self] in self?.stop() }
        speechOutput.onFinished = { [weak self] in
            self?.finishVoiceTurn()
        }
        inputMonitor.onPhysicalInput = { [weak self] in
            self?.interruptForManualInput()
        }
        inputMonitor.onActivationShortcut = { [weak self] in
            self?.activateWithShortcut()
        }
        inputMonitor.onEmergencyStop = { [weak self] in
            self?.stop()
        }
        inputMonitor.start()
        permissions.onScreenPermissionGranted = { [weak self] in
            self?.startScreenCaptureWithRetries()
        }
        Task { [weak self] in
            guard let self else { return }
            await self.runtime.prepare(model: self.model)
        }
        if wakeWordEnabled {
            Task { [weak self] in
                guard let self else { return }
                await self.wakeWord.start()
            }
        }
        startScreenCaptureWithRetries()
    }

    func retryModelSetup() {
        UserDefaults.standard.set(model, forKey: "localModel")
        Task { await runtime.prepare(model: model) }
    }

    func refreshPermissions() {
        permissions.refresh()
        inputMonitor.refreshPermissionStatus()
    }

    func openInputMonitoringSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }

    func requestAccessibilityPermission() {
        permissions.requestAccessibility()
    }

    func openScreenSettings() {
        permissions.openScreenSettings()
    }

    func openMicrophoneSettings() {
        permissions.openMicrophoneSettings()
    }

    func openSpeechRecognitionSettings() {
        permissions.openSpeechRecognitionSettings()
    }

    func setWakeWordEnabled(_ enabled: Bool) {
        wakeWordEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "wakeWordEnabled")
        if enabled {
            Task { await wakeWord.start() }
        } else {
            wakeWord.stop()
            if !voiceTurnActive { hudController.hide(immediately: true) }
        }
    }

    private func startScreenCaptureWithRetries() {
        guard captureRetryTask == nil, !screen.isCapturing else { return }
        isCaptureSetupInProgress = true
        captureRetryTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.captureRetryTask = nil
                self.isCaptureSetupInProgress = false
            }
            for attempt in 0..<4 {
                await self.screen.start()
                guard !Task.isCancelled else { return }
                if self.screen.isCapturing { return }
                self.permissions.refresh()
                if self.permissions.screen != .granted {
                    self.screenRetryStatus = "Allow Screen Recording in System Settings; capture will retry automatically."
                    return
                }
                if attempt < 3 {
                    self.screenRetryStatus = "Retrying screen capture (\(attempt + 1)/3)…"
                    try? await Task.sleep(for: .seconds(1 << attempt))
                    guard !Task.isCancelled else { return }
                }
            }
            self.screenRetryStatus = self.screen.status
        }
    }

    func toggleCapture() {
        if screen.isCapturing || isCaptureSetupInProgress {
            captureRetryTask?.cancel()
            captureRetryTask = nil
            isCaptureSetupInProgress = false
            Task { await screen.stop() }
        } else {
            startScreenCaptureWithRetries()
        }
    }

    func updateSpeed(_ value: Double) {
        speed = min(2, max(0.25, value))
        UserDefaults.standard.set(speed, forKey: "mouseSpeed")
    }

    func activateWithShortcut() {
        if phase == .stopped {
            resume()
        }
        setWakeWordEnabled(true)
        NSApp.activate(ignoringOtherApps: true)
        hud.status = .listening
        hud.transcript = "Say “Friday” to begin"
        hudController.show()
    }

    func submit() {
        guard phase != .stopped else { return }
        let userPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !userPrompt.isEmpty else { return }
        runPrompt(userPrompt, fromVoice: false)
    }

    private func runPrompt(_ userPrompt: String, fromVoice: Bool) {
        guard phase != .stopped else {
            if fromVoice { wakeWord.resumeAfterAssistant() }
            return
        }
        if let command = ApplicationCommand.parse(userPrompt) {
            runApplicationCommand(command, originalPrompt: userPrompt, fromVoice: fromVoice)
            return
        }
        guard runtime.isReady, runtime.readyModel == model.trimmingCharacters(in: .whitespacesAndNewlines) else {
            errorMessage = "The local model is still starting. \(runtime.status)"
            if fromVoice { finishVoiceTurn(with: errorMessage ?? "The local model is still starting.") }
            return
        }
        voiceTurnActive = fromVoice
        pendingVoiceReply = ""
        if wakeWordEnabled { wakeWord.pauseForAssistant() }
        if fromVoice {
            hud.status = .thinking
            hud.transcript = userPrompt
            hudController.show()
        } else {
            hudController.hide()
        }
        requestTask?.cancel()
        actionTask?.cancel()
        activeActionID = nil
        overlay.hide()
        machine.manualInput()
        machine.beginRequest()
        phase = machine.phase
        messages.append("You: \(userPrompt)")
        prompt = ""
        errorMessage = nil
        let requestID = UUID()
        activeRequestID = requestID
        requestTask = Task {
            do {
                let reply = try await modelClient.reply(
                    prompt: userPrompt,
                    model: model,
                    frames: screen.recentFrames.isEmpty
                        ? (screen.latestFrame.map { [$0] } ?? [])
                        : screen.recentFrames,
                    ocrText: screen.ocrText,
                    accessibilityText: DesktopContext.focusedAccessibilityText()
                )
                try Task.checkCancellation()
                guard activeRequestID == requestID else { return }
                activeRequestID = nil
                messages.append("Friday: \(reply.message)")
                if var action = reply.action {
                    if fromVoice { pendingVoiceReply = reply.message }
                    if action.kind == .click {
                        guard let x = action.x, let y = action.y,
                              let frame = screen.latestFrame,
                              x >= 0, y >= 0,
                              x <= Double(frame.width), y <= Double(frame.height),
                              screen.displayFrame != .zero, screen.displayBounds != .zero else {
                            throw LocalModelError.invalidAction
                        }
                        let normalizedX = x / Double(frame.width)
                        let normalizedY = y / Double(frame.height)
                        action.x = screen.displayBounds.minX + normalizedX * screen.displayBounds.width
                        action.y = screen.displayBounds.minY + normalizedY * screen.displayBounds.height
                        overlay.show(
                            point: CGPoint(
                                x: normalizedX * screen.displayFrame.width,
                                y: normalizedY * screen.displayFrame.height
                            ),
                            screenFrame: screen.displayFrame,
                            label: action.rationale.isEmpty ? action.summary : action.rationale
                        )
                    }
                    machine.propose(action)
                    pendingAction = action
                    phase = machine.phase
                    if machine.phase == .awaitingConfirmation {
                        hud.status = .thinking
                        hud.transcript = action.confirmationDescription
                    }
                } else {
                    machine.manualInput()
                    phase = machine.phase
                    if fromVoice {
                        speak(reply.message)
                    } else {
                        restoreWakeListening()
                    }
                }
            } catch is CancellationError {
                guard activeRequestID == requestID else { return }
                activeRequestID = nil
                machine.manualInput()
                phase = machine.phase
                if fromVoice { finishVoiceTurn(with: "Canceled.") }
            } catch {
                guard activeRequestID == requestID else { return }
                activeRequestID = nil
                machine.manualInput()
                phase = machine.phase
                errorMessage = error.localizedDescription
                if fromVoice { finishVoiceTurn(with: "I couldn't complete that request.") }
            }
        }
    }

    private func runApplicationCommand(
        _ command: ApplicationCommand,
        originalPrompt: String,
        fromVoice: Bool
    ) {
        voiceTurnActive = fromVoice
        if wakeWordEnabled { wakeWord.pauseForAssistant() }
        requestTask?.cancel()
        actionTask?.cancel()
        activeRequestID = nil
        activeActionID = nil
        overlay.hide()
        machine.manualInput()
        machine.beginRequest()
        let kind: ActionKind = command.verb == .open ? .openApp : .closeApp
        let action = ProposedAction(
            kind: kind,
            applicationName: command.application,
            rationale: "Directly requested by the user."
        )
        machine.propose(action)
        pendingAction = action
        phase = machine.phase
        messages.append("You: \(originalPrompt)")
        messages.append("Friday: Heard “\(originalPrompt)”. \(command.verb == .open ? "Opening" : "Preparing to close") \(command.application)…")
        prompt = ""
        errorMessage = nil
        if fromVoice {
            hud.status = machine.phase == .awaitingConfirmation ? .thinking : .acting
            hud.transcript = "Heard: \(originalPrompt)"
            hudController.show()
        }
        if machine.phase == .executing {
            executePendingAction()
        }
    }

    func approveAction() {
        machine.approve()
        phase = machine.phase
        hud.status = .acting
        executePendingAction()
    }

    func rejectAction() {
        overlay.hide()
        machine.reject()
        pendingAction = nil
        phase = machine.phase
        if voiceTurnActive {
            speak("Canceled.")
        } else {
            restoreWakeListening()
        }
    }

    func interruptForManualInput() {
        guard phase == .thinking || phase == .executing || phase == .awaitingConfirmation else { return }
        requestTask?.cancel()
        actionTask?.cancel()
        activeRequestID = nil
        activeActionID = nil
        machine.manualInput()
        pendingAction = nil
        overlay.hide()
        phase = machine.phase
        speechOutput.stop()
        voiceTurnActive = false
        pendingVoiceReply = ""
        hudController.hide(immediately: true)
        restoreWakeListening()
        messages.append("Friday: Interrupted by manual input.")
    }

    func stop() {
        captureRetryTask?.cancel()
        captureRetryTask = nil
        isCaptureSetupInProgress = false
        requestTask?.cancel()
        requestTask = nil
        activeRequestID = nil
        actionTask?.cancel()
        actionTask = nil
        activeActionID = nil
        pendingAction = nil
        wakeWordEnabled = false
        UserDefaults.standard.set(false, forKey: "wakeWordEnabled")
        wakeWord.stop()
        speechOutput.stop()
        voiceTurnActive = false
        pendingVoiceReply = ""
        hudController.hide()
        inputMonitor.stop()
        Task { await screen.stop() }
        overlay.hide()
        machine.stop()
        phase = machine.phase
        errorMessage = nil
    }

    func resume() {
        machine.resume()
        inputMonitor.start()
        phase = machine.phase
        startScreenCaptureWithRetries()
    }

    private func executePendingAction() {
        guard let action = machine.pendingAction, machine.phase == .executing else { return }
        hud.status = .acting
        hud.transcript = action.summary
        let actionID = UUID()
        activeActionID = actionID
        actionTask = Task {
            do {
                let applicationName = try await executor.execute(action, mouseSpeed: speed)
                guard !Task.isCancelled, activeActionID == actionID else { return }
                activeActionID = nil
                machine.completeAction()
                pendingAction = nil
                phase = machine.phase
                overlay.hide()
                if let applicationName {
                    let result = action.kind == .openApp ? "Opened \(applicationName)." : "Closed \(applicationName)."
                    messages.append("Friday: \(result)")
                    pendingVoiceReply = result
                    hud.transcript = result
                }
                if voiceTurnActive {
                    speak(pendingVoiceReply.isEmpty ? "Done." : pendingVoiceReply)
                } else {
                    restoreWakeListening()
                }
            } catch is CancellationError {
                guard activeActionID == actionID else { return }
                activeActionID = nil
                if phase != .stopped {
                    machine.manualInput()
                    pendingAction = nil
                    phase = machine.phase
                }
                overlay.hide()
                if voiceTurnActive { finishVoiceTurn(with: "Canceled.") }
            } catch {
                guard activeActionID == actionID else { return }
                activeActionID = nil
                errorMessage = error.localizedDescription
                NSLog("Friday action failed (%@): %@", action.summary, error.localizedDescription)
                messages.append("Friday: \(error.localizedDescription)")
                machine.manualInput()
                pendingAction = nil
                phase = machine.phase
                overlay.hide()
                if voiceTurnActive {
                    finishVoiceTurn(with: error.localizedDescription)
                } else {
                    restoreWakeListening()
                }
            }
        }
    }

    private func speak(_ text: String) {
        guard voiceTurnActive else {
            restoreWakeListening()
            return
        }
        hud.status = .speaking
        hud.transcript = text
        hudController.show()
        speechOutput.speak(text)
    }

    private func finishVoiceTurn(with spokenText: String? = nil) {
        if let spokenText, voiceTurnActive {
            speak(spokenText)
            return
        }
        voiceTurnActive = false
        pendingVoiceReply = ""
        restoreWakeListening()
    }

    private func restoreWakeListening() {
        guard wakeWordEnabled else {
            hudController.hide()
            return
        }
        Task {
            try? await Task.sleep(for: .milliseconds(850))
            guard wakeWordEnabled, !voiceTurnActive else { return }
            hudController.hide()
            wakeWord.resumeAfterAssistant()
        }
    }
}
