import ApplicationServices
import CoreGraphics
import Foundation

enum ActionExecutionError: LocalizedError {
    case accessibilityPermission
    case couldNotPostEvent

    var errorDescription: String? {
        switch self {
        case .accessibilityPermission:
            return "Enable Accessibility access in System Settings to control the Mac."
        case .couldNotPostEvent:
            return "macOS did not accept the requested input event."
        }
    }
}

struct DesktopContext {
    static func focusedAccessibilityText() -> String {
        guard AXIsProcessTrusted() else { return "" }
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return "" }
        let element = unsafeBitCast(focused, to: AXUIElement.self)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let text = value as? String else { return "" }
        return String(text.prefix(2000))
    }
}

@MainActor
struct ActionExecutor {
    private let applicationLauncher = ApplicationLauncher()

    func execute(_ action: ProposedAction, mouseSpeed: Double = 1) async throws -> String? {
        try Task.checkCancellation()
        switch action.kind {
        case .click:
            try requireAccessibilityPermission()
            guard let x = action.x, let y = action.y,
                  mouseSpeed.isFinite, (0.25...2).contains(mouseSpeed),
                  let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                                     mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left),
                  let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                                   mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left) else {
                throw ActionExecutionError.couldNotPostEvent
            }
            try await movePointer(to: CGPoint(x: x, y: y), speed: mouseSpeed)
            try Task.checkCancellation()
            postSynthetic(down)
            postSynthetic(up)
            return nil
        case .typeText:
            try requireAccessibilityPermission()
            guard let text = action.text else { throw ActionExecutionError.couldNotPostEvent }
            for (index, character) in text.enumerated() {
                try Task.checkCancellation()
                var utf16 = Array(String(character).utf16)
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true) else {
                    throw ActionExecutionError.couldNotPostEvent
                }
                event.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: &utf16)
                postSynthetic(event)
                let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
                if let up { postSynthetic(up) }
                if index.isMultiple(of: 32) {
                    await Task.yield()
                }
            }
            return nil
        case .pressKey:
            try requireAccessibilityPermission()
            guard let key = action.key, let code = Self.keyCodes[key],
                  let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else {
                throw ActionExecutionError.couldNotPostEvent
            }
            postSynthetic(down)
            postSynthetic(up)
            return nil
        case .scroll:
            let amount = Int32(action.deltaY ?? 0)
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                      wheelCount: 1, wheel1: amount, wheel2: 0, wheel3: 0) else {
                throw ActionExecutionError.couldNotPostEvent
            }
            postSynthetic(event)
            return nil
        case .openApp:
            guard let name = action.applicationName else { throw LocalModelError.invalidAction }
            return try await applicationLauncher.launch(name)
        case .closeApp:
            guard let name = action.applicationName else { throw LocalModelError.invalidAction }
            return try applicationLauncher.close(name)
        }
    }

    private func requireAccessibilityPermission() throws {
        guard AXIsProcessTrusted() else {
            throw ActionExecutionError.accessibilityPermission
        }
    }

    private static let keyCodes: [String: CGKeyCode] = [
        "Return": 36, "Escape": 53, "Tab": 48, "Space": 49, "Backspace": 51,
        "ArrowUp": 126, "ArrowDown": 125, "ArrowLeft": 123, "ArrowRight": 124
    ]

    private func movePointer(to destination: CGPoint, speed: Double) async throws {
        let start = CGEvent(source: nil)?.location ?? destination
        let steps = max(1, Int(24 / speed))
        for step in 1...steps {
            try Task.checkCancellation()
            let progress = CGFloat(step) / CGFloat(steps)
            let point = CGPoint(
                x: start.x + (destination.x - start.x) * progress,
                y: start.y + (destination.y - start.y) * progress
            )
            if let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                   mouseCursorPosition: point, mouseButton: .left) {
                postSynthetic(event)
            }
            try await Task.sleep(for: .milliseconds(max(1, Int(6 / speed))))
        }
    }

    private func postSynthetic(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: PhysicalInputPolicy.syntheticEventMarker)
        event.post(tap: .cghidEventTap)
    }
}
