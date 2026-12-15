import Foundation

enum PhysicalInputPolicy {
    static let syntheticEventMarker: Int64 = 0x534B5944495645

    static func shouldInterrupt(eventUserData: Int64?) -> Bool {
        eventUserData != syntheticEventMarker
    }
}

enum InputGesture: Equatable {
    case activate
    case emergencyStop
}

struct InputGestureRecognizer {
    static let escapeInterval: TimeInterval = 0.8
    private var lastEscapeAt: TimeInterval?

    mutating func recognize(
        keyCode: UInt16,
        controlPressed: Bool,
        isRepeat: Bool,
        timestamp: TimeInterval
    ) -> InputGesture? {
        guard !isRepeat else { return nil }
        if keyCode == 49, controlPressed {
            lastEscapeAt = nil
            return .activate
        }
        guard keyCode == 53 else {
            lastEscapeAt = nil
            return nil
        }
        if let lastEscapeAt,
           timestamp >= lastEscapeAt,
           timestamp - lastEscapeAt <= Self.escapeInterval {
            self.lastEscapeAt = nil
            return .emergencyStop
        }
        lastEscapeAt = timestamp
        return nil
    }
}

enum ModelNamePolicy {
    static func isValid(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 128,
              let first = name.unicodeScalars.first,
              CharacterSet.alphanumerics.contains(first) else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789:._-/")
        return name.unicodeScalars.allSatisfy(allowed.contains)
    }

    static func isInstalled(_ requested: String, among installed: [String]) -> Bool {
        let exactName = requested.contains(":") ? requested : "\(requested):latest"
        return installed.contains(requested) || installed.contains(exactName)
    }
}

enum WakePhrase {
    static func command(in transcript: String, name: String = "Friday") -> String? {
        var words = transcript.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return nil }
        if words.first?.lowercased() == "hey" {
            words.removeFirst()
        }
        guard let first = words.first else { return nil }
        let spokenName = first.trimmingCharacters(in: .punctuationCharacters)
        guard spokenName.caseInsensitiveCompare(name) == .orderedSame else { return nil }
        words.removeFirst()
        return words.joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }
}

enum WakeCommandPolicy {
    static let silenceBeforeSubmit: TimeInterval = 1.25
    static let wakeTimeout: TimeInterval = 5

    static func shouldSubmit(command: String, silence: TimeInterval) -> Bool {
        !command.isEmpty && silence >= silenceBeforeSubmit
    }

    static func shouldReset(command: String, elapsed: TimeInterval) -> Bool {
        command.isEmpty && elapsed >= wakeTimeout
    }
}

enum ApplicationVerb: String, Equatable {
    case open
    case close
}

struct ApplicationCommand: Equatable {
    let verb: ApplicationVerb
    let application: String

    static func parse(_ command: String) -> ApplicationCommand? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let patterns: [(String, ApplicationVerb)] = [
            (#"^(?:open|launch|start)\s+(.+?)\s*$"#, .open),
            (#"^switch\s+to\s+(.+?)\s*$"#, .open),
            (#"^close\s+(.+?)\s*$"#, .close)
        ]
        for (pattern, verb) in patterns {
            guard let expression = try? NSRegularExpression(
                pattern: pattern,
                options: [.caseInsensitive]
            ) else { continue }
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            guard let match = expression.firstMatch(in: trimmed, range: range),
                  let appRange = Range(match.range(at: 1), in: trimmed) else { continue }
            let application = String(trimmed[appRange])
                .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard !application.isEmpty, application.count <= 100 else { return nil }
            return ApplicationCommand(verb: verb, application: application)
        }
        return nil
    }
}

enum ApplicationNameMatcher {
    private static let aliases: [String: [String]] = [
        "visual studio code": ["vs code", "vscode", "visual studio code", "code"],
        "google chrome": ["chrome", "google chrome"],
        "system settings": ["settings", "system settings", "preferences"],
        "safari": ["safari", "apple safari"],
        "spotify": ["spotify"]
    ]

    static func bestMatch(requested: String, candidates: [String]) -> String? {
        let query = normalize(requested)
        guard !query.isEmpty else { return nil }
        let aliasDefinition = aliases.first { key, values in
            normalize(key) == query || values.contains { normalize($0) == query }
        }
        let canonicalName = aliasDefinition?.key
        let aliasNames = aliasDefinition.map { [$0.key] + $0.value } ?? [requested]
        let normalizedAliases = Set(aliasNames.map(normalize))
        let ranked = candidates.compactMap { candidate -> (String, Int)? in
            let normalized = normalize(candidate)
            guard !normalized.isEmpty else { return nil }
            if normalized == normalize(canonicalName ?? requested) {
                return (candidate, 0)
            }
            if normalizedAliases.contains(normalized) || normalized == query {
                return (candidate, aliasDefinition == nil ? 0 : 1)
            }
            if normalized.contains(query) || query.contains(normalized) {
                return (candidate, 1)
            }
            let distance = normalizedAliases.map { editDistance($0, normalized) }.min() ?? Int.max
            let threshold = max(1, min(3, max(query.count, normalized.count) / 4))
            return distance <= threshold ? (candidate, distance + 2) : nil
        }
        return ranked.min {
            $0.1 == $1.1 ? $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending : $0.1 < $1.1
        }?.0
    }

    private static func normalize(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let left = Array(lhs)
        let right = Array(rhs)
        var previous = Array(0...right.count)
        for (leftIndex, leftCharacter) in left.enumerated() {
            var current = [leftIndex + 1]
            for (rightIndex, rightCharacter) in right.enumerated() {
                current.append(min(
                    current[rightIndex] + 1,
                    previous[rightIndex + 1] + 1,
                    previous[rightIndex] + (leftCharacter == rightCharacter ? 0 : 1)
                ))
            }
            previous = current
        }
        return previous[right.count]
    }
}

struct SessionGeneration {
    private(set) var current = UUID()

    mutating func renew() -> UUID {
        current = UUID()
        return current
    }

    func accepts(_ candidate: UUID) -> Bool {
        current == candidate
    }
}

enum ActionKind: String, Codable, CaseIterable {
    case click
    case typeText = "type_text"
    case pressKey = "press_key"
    case scroll
    case openApp = "open_app"
    case closeApp = "close_app"
}

struct AssistantReply: Decodable {
    let message: String
    let action: ProposedAction?
}

enum StructuredActionParser {
    static func parse(_ content: String) -> AssistantReply? {
        guard let object = firstJSONObject(in: content),
              let root = try? JSONSerialization.jsonObject(with: object) as? [String: Any] else { return nil }
        let message = (root["message"] as? String)
            ?? (root["response"] as? String)
            ?? (root["content"] as? String)
            ?? ""
        guard let rawAction = root["action"], !(rawAction is NSNull) else {
            return AssistantReply(message: message, action: nil)
        }
        guard let fields = rawAction as? [String: Any],
              let rawKind = (fields["kind"] as? String) ?? (fields["type"] as? String),
              let kind = actionKind(rawKind) else { return nil }
        let action = ProposedAction(
            kind: kind,
            x: number(fields, ["x"]),
            y: number(fields, ["y"]),
            text: string(fields, ["text", "value"]),
            key: string(fields, ["key", "keyName"]),
            deltaY: number(fields, ["deltaY", "delta_y", "amount"]),
            applicationName: string(fields, ["applicationName", "application", "app", "name"]),
            rationale: string(fields, ["rationale", "reason", "explanation"]) ?? "Requested by the user."
        )
        return AssistantReply(message: message, action: action)
    }

    private static func actionKind(_ raw: String) -> ActionKind? {
        switch raw.lowercased().filter({ $0.isLetter || $0.isNumber }) {
        case "click", "clickat": return .click
        case "typetext", "type", "entertext": return .typeText
        case "presskey", "key": return .pressKey
        case "scroll", "scrollscreen": return .scroll
        case "openapp", "launchapp", "openapplication", "launchapplication": return .openApp
        case "closeapp", "closeapplication": return .closeApp
        default: return nil
        }
    }

    private static func string(_ dictionary: [String: Any], _ keys: [String]) -> String? {
        keys.lazy.compactMap { dictionary[$0] as? String }.first
    }

    private static func number(_ dictionary: [String: Any], _ keys: [String]) -> Double? {
        keys.lazy.compactMap { (dictionary[$0] as? NSNumber)?.doubleValue }.first
    }

    private static func firstJSONObject(in content: String) -> Data? {
        let bytes = Array(content.utf8)
        var start: Int?
        var depth = 0
        var inString = false
        var escaped = false
        for index in bytes.indices {
            let byte = bytes[index]
            if start == nil {
                guard byte == 123 else { continue }
                start = index
                depth = 1
                continue
            }
            if inString {
                if escaped {
                    escaped = false
                } else if byte == 92 {
                    escaped = true
                } else if byte == 34 {
                    inString = false
                }
                continue
            }
            if byte == 34 {
                inString = true
            } else if byte == 123 {
                depth += 1
            } else if byte == 125 {
                depth -= 1
                if depth == 0, let start {
                    return Data(bytes[start...index])
                }
            }
        }
        return nil
    }
}

struct ProposedAction: Codable, Equatable, Identifiable {
    let id: UUID
    let kind: ActionKind
    var x: Double?
    var y: Double?
    var text: String?
    var key: String?
    var deltaY: Double?
    var applicationName: String?
    var rationale: String

    init(
        kind: ActionKind,
        x: Double? = nil,
        y: Double? = nil,
        text: String? = nil,
        key: String? = nil,
        deltaY: Double? = nil,
        applicationName: String? = nil,
        rationale: String,
        id: UUID = UUID()
    ) {
        self.id = id
        self.kind = kind
        self.x = x
        self.y = y
        self.text = text
        self.key = key
        self.deltaY = deltaY
        self.applicationName = applicationName
        self.rationale = rationale
    }

    private enum CodingKeys: String, CodingKey {
        case kind, x, y, text, key, deltaY, applicationName, rationale
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = UUID()
        kind = try container.decode(ActionKind.self, forKey: .kind)
        x = try container.decodeIfPresent(Double.self, forKey: .x)
        y = try container.decodeIfPresent(Double.self, forKey: .y)
        text = try container.decodeIfPresent(String.self, forKey: .text)
        key = try container.decodeIfPresent(String.self, forKey: .key)
        deltaY = try container.decodeIfPresent(Double.self, forKey: .deltaY)
        applicationName = try container.decodeIfPresent(String.self, forKey: .applicationName)
        rationale = try container.decode(String.self, forKey: .rationale)
    }

    var requiresConfirmation: Bool {
        kind != .openApp
    }

    var summary: String {
        switch kind {
        case .click:
            return "Click at (\(Int(x ?? 0)), \(Int(y ?? 0)))"
        case .typeText:
            return "Type “\(text ?? "")”"
        case .pressKey:
            return "Press \(key ?? "unknown")"
        case .scroll:
            return "Scroll \(Int(deltaY ?? 0)) points"
        case .openApp:
            return "Open \(applicationName ?? "application")"
        case .closeApp:
            return "Close \(applicationName ?? "application")"
        }
    }

    var confirmationDescription: String {
        "\(summary)\n\nReason: \(rationale)"
    }
}

enum ActionPhase: Equatable {
    case idle
    case observing
    case thinking
    case awaitingConfirmation
    case executing
    case stopped
}

struct ActionStateMachine {
    private(set) var phase: ActionPhase = .idle
    private(set) var pendingAction: ProposedAction?

    mutating func beginRequest() {
        guard phase != .stopped else { return }
        pendingAction = nil
        phase = .thinking
    }

    mutating func propose(_ action: ProposedAction) {
        guard phase != .stopped else { return }
        pendingAction = action
        phase = action.requiresConfirmation ? .awaitingConfirmation : .executing
    }

    mutating func approve() {
        guard phase == .awaitingConfirmation, pendingAction != nil else { return }
        phase = .executing
    }

    mutating func reject() {
        guard phase == .awaitingConfirmation else { return }
        pendingAction = nil
        phase = .observing
    }

    mutating func completeAction() {
        guard phase == .executing else { return }
        pendingAction = nil
        phase = .observing
    }

    mutating func manualInput() {
        guard phase != .stopped else { return }
        pendingAction = nil
        phase = .observing
    }

    mutating func stop() {
        pendingAction = nil
        phase = .stopped
    }

    mutating func resume() {
        guard phase == .stopped else { return }
        phase = .idle
    }
}
