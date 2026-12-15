import AppKit
import Combine
import ScreenCaptureKit
import Vision

@MainActor
final class ScreenObserver: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    @Published private(set) var latestFrame: CGImage?
    @Published private(set) var ocrText = ""
    @Published private(set) var status = "Screen capture is off"
    @Published private(set) var isCapturing = false
    @Published private(set) var displayFrame = CGRect.zero
    @Published private(set) var displayBounds = CGRect.zero
    private(set) var recentFrames: [CGImage] = []

    private var stream: SCStream?
    private var lastOCRAt = Date.distantPast
    private var lastContextFrameAt = Date.distantPast
    private var isStarting = false
    private var activeStreamID: ObjectIdentifier?
    private var captureGeneration = SessionGeneration()

    func start() async {
        guard stream == nil, !isStarting else { return }
        isStarting = true
        let generation = captureGeneration.renew()
        status = "Requesting screen access…"
        defer { isStarting = false }
        do {
            if !CGPreflightScreenCaptureAccess() {
                _ = CGRequestScreenCaptureAccess()
            }
            let content = try await SCShareableContent.excludingDesktopWindows(
                true,
                onScreenWindowsOnly: true
            )
            guard captureGeneration.accepts(generation) else { return }
            guard let display = content.displays.first else {
                status = "No display is available"
                return
            }
            displayFrame = NSScreen.screens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.displayID
            })?.frame ?? NSScreen.main?.frame ?? .zero
            displayBounds = CGDisplayBounds(display.displayID)
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            let scale = min(1280.0 / Double(display.width), 800.0 / Double(display.height))
            config.width = max(1, Int(Double(display.width) * scale))
            config.height = max(1, Int(Double(display.height) * scale))
            config.minimumFrameInterval = CMTime(value: 1, timescale: 10)
            config.queueDepth = 1
            config.showsCursor = true
            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
            self.stream = stream
            activeStreamID = ObjectIdentifier(stream)
            try await stream.startCapture()
            guard captureGeneration.accepts(generation),
                  activeStreamID == ObjectIdentifier(stream) else {
                try? await stream.stopCapture()
                return
            }
            isCapturing = true
            status = "Live screen capture"
        } catch {
            if captureGeneration.accepts(generation) {
                self.stream = nil
                activeStreamID = nil
                _ = captureGeneration.renew()
                isCapturing = false
                status = "Screen capture unavailable: \(error.localizedDescription)"
            }
        }
    }

    func stop() async {
        let stoppingGeneration = captureGeneration.renew()
        activeStreamID = nil
        isCapturing = false
        latestFrame = nil
        recentFrames = []
        ocrText = ""
        displayFrame = .zero
        displayBounds = .zero
        guard let stream else {
            status = "Screen capture is off"
            return
        }
        self.stream = nil
        status = "Screen capture is stopping…"
        do {
            try await stream.stopCapture()
            if captureGeneration.accepts(stoppingGeneration) {
                status = "Screen capture is off"
            }
        } catch {
            if captureGeneration.accepts(stoppingGeneration) {
                status = "Could not stop capture: \(error.localizedDescription)"
            }
        }
    }

    nonisolated func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen, let imageBuffer = sampleBuffer.imageBuffer else { return }
        let ciImage = CIImage(cvImageBuffer: imageBuffer)
        let context = CIContext()
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else { return }
        let streamID = ObjectIdentifier(stream)
        Task { @MainActor [weak self] in
            guard let self, self.activeStreamID == streamID else { return }
            self.latestFrame = cgImage
            if Date().timeIntervalSince(self.lastContextFrameAt) >= 0.5 {
                self.recentFrames.append(cgImage)
                self.recentFrames = Array(self.recentFrames.suffix(4))
                self.lastContextFrameAt = Date()
            }
            guard Date().timeIntervalSince(self.lastOCRAt) >= 1.5 else { return }
            self.lastOCRAt = Date()
            self.recognizeText(in: cgImage, generation: self.captureGeneration.current)
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        let streamID = ObjectIdentifier(stream)
        Task { @MainActor [weak self] in
            guard let self, self.activeStreamID == streamID else { return }
            _ = self.captureGeneration.renew()
            self.activeStreamID = nil
            self.stream = nil
            self.isCapturing = false
            self.latestFrame = nil
            self.recentFrames = []
            self.ocrText = ""
            self.status = "Screen capture stopped: \(error.localizedDescription)"
        }
    }

    private func recognizeText(in image: CGImage, generation: UUID) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let request = VNRecognizeTextRequest { request, error in
                let lines = (request.results as? [VNRecognizedTextObservation])?
                    .compactMap { $0.topCandidates(1).first?.string } ?? []
                Task { @MainActor in
                    guard let self, self.captureGeneration.accepts(generation) else { return }
                    if let error {
                        self.status = "Screen OCR unavailable: \(error.localizedDescription)"
                    } else {
                        self.ocrText = lines.joined(separator: "\n")
                    }
                }
            }
            request.recognitionLevel = .fast
            request.usesLanguageCorrection = false
            do {
                try VNImageRequestHandler(cgImage: image).perform([request])
            } catch {
                Task { @MainActor in
                    guard let self, self.captureGeneration.accepts(generation) else { return }
                    self.status = "Screen OCR unavailable: \(error.localizedDescription)"
                }
            }
        }
    }
}
