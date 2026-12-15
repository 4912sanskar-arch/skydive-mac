import AVFoundation
import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation
import Speech

enum PermissionState {
    case granted
    case notGranted
    case notRequested
    case restricted

    var label: String {
        switch self {
        case .granted: return "Allowed"
        case .notGranted: return "Not allowed"
        case .notRequested: return "Not requested"
        case .restricted: return "Restricted"
        }
    }
}

@MainActor
final class PermissionStatus: ObservableObject {
    @Published private(set) var screen = PermissionState.notGranted
    @Published private(set) var accessibility = PermissionState.notGranted
    @Published private(set) var microphone = PermissionState.notRequested
    @Published private(set) var inputMonitoring = PermissionState.notGranted
    @Published private(set) var speechRecognition = PermissionState.notRequested

    var onScreenPermissionGranted: (() -> Void)?
    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        let wasScreenGranted = screen == .granted
        screen = CGPreflightScreenCaptureAccess() ? .granted : .notGranted
        accessibility = AXIsProcessTrusted() ? .granted : .notGranted
        inputMonitoring = CGPreflightListenEventAccess() ? .granted : .notGranted
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: microphone = .granted
        case .notDetermined: microphone = .notRequested
        case .denied: microphone = .notGranted
        case .restricted: microphone = .restricted
        @unknown default: microphone = .restricted
        }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speechRecognition = .granted
        case .notDetermined: speechRecognition = .notRequested
        case .denied: speechRecognition = .notGranted
        case .restricted: speechRecognition = .restricted
        @unknown default: speechRecognition = .restricted
        }
        if !wasScreenGranted, screen == .granted {
            onScreenPermissionGranted?()
        }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    func openScreenSettings() {
        openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    func openMicrophoneSettings() {
        openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    func openSpeechRecognitionSettings() {
        openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
    }

    func openAccessibilitySettings() {
        openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    private func openSettings(_ address: String) {
        guard let url = URL(string: address) else { return }
        NSWorkspace.shared.open(url)
    }

    deinit {
        timer?.invalidate()
    }
}
