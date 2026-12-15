import AVFoundation
import Combine
import Speech

enum WakeListenerState: Equatable {
    case off
    case requestingPermission
    case listening
    case activated
    case thinking
    case error(String)

    var title: String {
        switch self {
        case .off: return "Wake word paused"
        case .requestingPermission: return "Requesting microphone access"
        case .listening: return "Listening for Friday"
        case .activated: return "Listening"
        case .thinking: return "Thinking"
        case .error(let message): return message
        }
    }
}

@MainActor
final class WakeWordListener: ObservableObject {
    @Published private(set) var state: WakeListenerState = .off
    @Published private(set) var transcript = ""
    @Published private(set) var voiceLevel = 0.0

    var onWake: (() -> Void)?
    var onTranscript: ((String) -> Void)?
    var onVoiceLevel: ((Double) -> Void)?
    var onCommand: ((String) -> Void)?
    var onIdle: (() -> Void)?

    private let audioEngine = AVAudioEngine()
    private let meterThrottle = AudioMeterThrottle()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var isEnabled = false
    private var tapInstalled = false
    private var sessionID = UUID()
    private var didWake = false
    private var currentCommand = ""
    private var wakeTime = Date.distantPast
    private var lastSpeechTime = Date.distantPast
    private var silenceTask: Task<Void, Never>?

    func start() async {
        guard !isEnabled || state == .off || isError else { return }
        isEnabled = true
        let token = UUID()
        sessionID = token
        state = .requestingPermission

        let speechAuthorization = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization {
                continuation.resume(returning: $0)
            }
        }
        guard sessionID == token, isEnabled else { return }
        guard speechAuthorization == .authorized else {
            state = .error("Allow Speech Recognition to enable Friday.")
            return
        }

        let microphoneGranted = await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) {
                continuation.resume(returning: $0)
            }
        }
        guard sessionID == token, isEnabled else { return }
        guard microphoneGranted else {
            state = .error("Allow Microphone access to enable Friday.")
            return
        }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            state = .error("On-device speech recognition is unavailable.")
            return
        }
        self.recognizer = recognizer
        beginListening()
    }

    func stop() {
        isEnabled = false
        sessionID = UUID()
        silenceTask?.cancel()
        silenceTask = nil
        stopRecognitionResources()
        state = .off
        transcript = ""
        voiceLevel = 0
        didWake = false
        currentCommand = ""
    }

    func pauseForAssistant() {
        guard isEnabled else { return }
        sessionID = UUID()
        silenceTask?.cancel()
        silenceTask = nil
        stopRecognitionResources()
        transcript = ""
        voiceLevel = 0
        state = .thinking
    }

    func resumeAfterAssistant() {
        guard isEnabled else { return }
        beginListening()
    }

    private var isError: Bool {
        if case .error = state { return true }
        return false
    }

    private func beginListening() {
        guard isEnabled, let recognizer else { return }
        stopRecognitionResources()
        didWake = false
        currentCommand = ""
        transcript = ""
        voiceLevel = 0
        state = .listening
        let currentID = UUID()
        sessionID = currentID

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        self.request = request

        let input = audioEngine.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) {
            [weak self, weak request] buffer, _ in
            request?.append(buffer)
            guard let self, self.meterThrottle.shouldPublish() else { return }
            let level = Self.rmsLevel(buffer)
            Task { @MainActor [weak self] in
                guard let self, self.sessionID == currentID, self.isEnabled else { return }
                self.voiceLevel = level
                self.onVoiceLevel?(level)
                if level > 0.025, self.didWake {
                    self.lastSpeechTime = Date()
                }
            }
        }
        tapInstalled = true
        audioEngine.prepare()

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            if let result {
                let recognizedText = result.bestTranscription.formattedString
                let isFinal = result.isFinal
                Task { @MainActor [weak self] in
                    guard let self, self.sessionID == currentID, self.isEnabled else { return }
                    self.handleTranscript(recognizedText)
                    if isFinal {
                        self.handleFinalResult()
                    }
                }
            }
            if let error {
                Task { @MainActor [weak self] in
                    guard let self, self.sessionID == currentID, self.isEnabled else { return }
                    self.state = .error("Speech recognition stopped (\(error.localizedDescription)); retrying…")
                    self.stopRecognitionResources()
                    Task { [weak self] in
                        try? await Task.sleep(for: .seconds(1))
                        guard let self, self.sessionID == currentID, self.isEnabled else { return }
                        self.beginListening()
                    }
                }
            }
        }

        do {
            try audioEngine.start()
        } catch {
            stopRecognitionResources()
            state = .error("Could not start microphone: \(error.localizedDescription)")
        }
    }

    private func handleTranscript(_ recognizedText: String) {
        guard let command = WakePhrase.command(in: recognizedText) else { return }
        if !didWake {
            didWake = true
            wakeTime = Date()
            lastSpeechTime = Date()
            state = .activated
            onWake?()
            startSilenceDetection()
        }
        if !command.isEmpty {
            currentCommand = command
            transcript = command
            onTranscript?(command)
        }
    }

    private func startSilenceDetection() {
        silenceTask?.cancel()
        let currentID = sessionID
        silenceTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, self.sessionID == currentID, self.didWake else { return }
                let silenceDuration = Date().timeIntervalSince(self.lastSpeechTime)
                if WakeCommandPolicy.shouldSubmit(command: self.currentCommand, silence: silenceDuration) {
                    self.submitCurrentCommand()
                    return
                }
                if WakeCommandPolicy.shouldReset(
                    command: self.currentCommand,
                    elapsed: Date().timeIntervalSince(self.wakeTime)
                ) {
                    self.didWake = false
                    self.transcript = ""
                    self.silenceTask = nil
                    self.onIdle?()
                    self.beginListening()
                    return
                }
            }
        }
    }

    private func handleFinalResult() {
        guard didWake else {
            beginListening()
            return
        }
        let silenceDuration = Date().timeIntervalSince(lastSpeechTime)
        if WakeCommandPolicy.shouldSubmit(command: currentCommand, silence: silenceDuration) {
            submitCurrentCommand()
        } else {
            restartRecognitionPreservingWake()
        }
    }

    private func restartRecognitionPreservingWake() {
        let activationTime = wakeTime
        let speechTime = lastSpeechTime
        let command = currentCommand
        beginListening()
        didWake = true
        wakeTime = activationTime
        lastSpeechTime = speechTime
        currentCommand = command
        state = .activated
        startSilenceDetection()
    }

    private func submitCurrentCommand() {
        guard !currentCommand.isEmpty else { return }
        let command = currentCommand
        onCommand?(command)
        pauseForAssistant()
    }

    private func stopRecognitionResources() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        request?.endAudio()
        recognitionTask?.cancel()
        request = nil
        recognitionTask = nil
    }

    private static func rmsLevel(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let channel = buffer.floatChannelData?.pointee else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var sum = 0.0
        for index in 0..<count {
            let sample = Double(channel[index])
            sum += sample * sample
        }
        return min(1, sqrt(sum / Double(count)) * 8)
    }
}

private final class AudioMeterThrottle {
    private let lock = NSLock()
    private var lastSentAt: UInt64 = 0

    func shouldPublish() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = DispatchTime.now().uptimeNanoseconds
        guard now - lastSentAt >= 80_000_000 else { return false }
        lastSentAt = now
        return true
    }
}
