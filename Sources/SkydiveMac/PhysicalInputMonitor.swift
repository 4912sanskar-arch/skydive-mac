import AppKit
import Combine
import CoreGraphics

@MainActor
final class PhysicalInputMonitor: ObservableObject {
    @Published private(set) var hasInputMonitoringPermission = false
    @Published private(set) var status = "Checking Input Monitoring permission…"

    var onPhysicalInput: (() -> Void)?
    var onActivationShortcut: (() -> Void)?
    var onEmergencyStop: (() -> Void)?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var shouldRun = false
    private var gestureRecognizer = InputGestureRecognizer()

    func start() {
        shouldRun = true
        installLocalMonitor()
        refreshPermissionStatus()
    }

    private func installGlobalMonitor() {
        let eventMask: NSEvent.EventTypeMask = [
            .keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .mouseMoved, .scrollWheel
        ]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: eventMask) { [weak self] event in
            self?.receiveSnapshot(of: event, interruptForAnyInput: true)
        }
    }

    private func installLocalMonitor() {
        guard localMonitor == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.receiveSnapshot(of: event, interruptForAnyInput: false)
            return event
        }
    }

    private func receiveSnapshot(of event: NSEvent, interruptForAnyInput: Bool) {
        let eventUserData = event.cgEvent?.getIntegerValueField(.eventSourceUserData)
        guard PhysicalInputPolicy.shouldInterrupt(eventUserData: eventUserData) else { return }
        let isKeyDown = event.type == .keyDown
        let keyCode = event.keyCode
        let controlPressed = event.modifierFlags.contains(.control)
        let isRepeat = event.isARepeat
        let timestamp = event.timestamp
        Task { @MainActor [weak self] in
            guard let self else { return }
            if interruptForAnyInput {
                self.onPhysicalInput?()
            }
            guard isKeyDown,
                  let gesture = self.gestureRecognizer.recognize(
                    keyCode: keyCode,
                    controlPressed: controlPressed,
                    isRepeat: isRepeat,
                    timestamp: timestamp
                  ) else { return }
            switch gesture {
            case .activate:
                self.onActivationShortcut?()
            case .emergencyStop:
                self.onEmergencyStop?()
            }
        }
    }

    func refreshPermissionStatus() {
        let previousPermission = hasInputMonitoringPermission
        hasInputMonitoringPermission = CGPreflightListenEventAccess()
        if shouldRun {
            if hasInputMonitoringPermission && (!previousPermission || globalMonitor == nil) {
                if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
                globalMonitor = nil
                installGlobalMonitor()
            } else if !hasInputMonitoringPermission, let globalMonitor {
                NSEvent.removeMonitor(globalMonitor)
                self.globalMonitor = nil
            }
        }
        updateStatus()
    }

    func stop() {
        shouldRun = false
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        updateStatus()
    }

    private func updateStatus() {
        if !hasInputMonitoringPermission {
            status = "Input Monitoring permission needed for global interruption; Stop remains available"
        } else if !shouldRun {
            status = "Global interruption paused while assistant is stopped (permission granted)"
        } else if globalMonitor != nil {
            status = "Global interruption active (Input Monitoring permission granted)"
        } else {
            status = "Could not install global input monitor; Stop remains available"
        }
    }
}
