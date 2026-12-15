import Foundation

@main
struct SafetyChecks {
    static func main() {
        everyActionRequiresConfirmation()
        actionStateRequiresApprovalAndCanBeRejected()
        stopClearsProposalAndBlocksFurtherActionUntilResumed()
        manualInputInvalidatesPendingConfirmation()
        syntheticInputDoesNotInterrupt()
        stoppedSessionRejectsLateCallbacks()
        modelSetupAcceptsSafeModelNamesAndTags()
        fridayWakePhraseExtractsOnlyAddressedVoiceCommands()
        wakeWordSilencePolicySubmitsAfterPauseAndExpiresUnusedActivation()
        shortcutAndDoubleEscapeGesturesAreRecognized()
        applicationCommandsMatchAliasesAndStructuredActions()
        print("All safety checks passed.")
    }

    private static func everyActionRequiresConfirmation() {
        let scroll = ProposedAction(kind: .scroll, deltaY: 120, rationale: "Move down")
        let click = ProposedAction(kind: .click, x: 20, y: 30, rationale: "Select a control")
        let typing = ProposedAction(kind: .typeText, text: "hello", rationale: "Enter text")
        let key = ProposedAction(kind: .pressKey, key: "Return", rationale: "Submit")
        expect(scroll.requiresConfirmation, "scroll requires user approval")
        expect(click.requiresConfirmation, "click requires confirmation")
        expect(typing.requiresConfirmation, "typing requires confirmation")
        expect(key.requiresConfirmation, "key press requires confirmation")
    }

    private static func actionStateRequiresApprovalAndCanBeRejected() {
        var state = ActionStateMachine()
        state.beginRequest()
        expect(state.phase == .thinking, "request begins in thinking phase")
        state.propose(ProposedAction(kind: .click, x: 4, y: 8, rationale: "Click"))
        expect(state.phase == .awaitingConfirmation, "click waits for approval")
        state.reject()
        expect(state.phase == .observing, "rejected action returns to observing")
        expect(state.pendingAction == nil, "rejection clears the proposal")
    }

    private static func stopClearsProposalAndBlocksFurtherActionUntilResumed() {
        var state = ActionStateMachine()
        state.beginRequest()
        state.propose(ProposedAction(kind: .scroll, deltaY: 50, rationale: "Scroll"))
        state.stop()
        expect(state.phase == .stopped, "stop enters stopped phase")
        expect(state.pendingAction == nil, "stop clears any proposal")
        state.propose(ProposedAction(kind: .click, x: 1, y: 1, rationale: "Must not run"))
        expect(state.phase == .stopped, "stopped state rejects new proposals")
        expect(state.pendingAction == nil, "stopped state keeps proposal cleared")
        state.resume()
        expect(state.phase == .idle, "resume returns to idle")
    }

    private static func manualInputInvalidatesPendingConfirmation() {
        var state = ActionStateMachine()
        state.beginRequest()
        state.propose(ProposedAction(kind: .typeText, text: "x", rationale: "Type"))
        state.manualInput()
        expect(state.phase == .observing, "manual input interrupts pending action")
        expect(state.pendingAction == nil, "manual input clears pending action")
    }

    private static func syntheticInputDoesNotInterrupt() {
        expect(
            !PhysicalInputPolicy.shouldInterrupt(eventUserData: PhysicalInputPolicy.syntheticEventMarker),
            "tagged assistant-generated events are ignored"
        )
        expect(PhysicalInputPolicy.shouldInterrupt(eventUserData: nil), "untagged physical events interrupt")
        expect(PhysicalInputPolicy.shouldInterrupt(eventUserData: 0), "unmarked events interrupt")
    }

    private static func stoppedSessionRejectsLateCallbacks() {
        var generation = SessionGeneration()
        let session = generation.renew()
        expect(generation.accepts(session), "active generation accepts its callbacks")
        _ = generation.renew()
        expect(!generation.accepts(session), "callbacks from a stopped session are invalidated")
    }

    private static func modelSetupAcceptsSafeModelNamesAndTags() {
        expect(ModelNamePolicy.isValid("qwen2.5vl:3b"), "configured model name is accepted")
        expect(!ModelNamePolicy.isValid("--help"), "CLI option injection is rejected")
        expect(!ModelNamePolicy.isValid("model;open"), "shell metacharacters are rejected")
        expect(
            ModelNamePolicy.isInstalled("qwen2.5vl:3b", among: ["qwen2.5vl:3b"]),
            "exact installed model tag is detected"
        )
        expect(
            ModelNamePolicy.isInstalled("llama3", among: ["llama3:latest"]),
            "untagged model resolves to latest"
        )
    }

    private static func fridayWakePhraseExtractsOnlyAddressedVoiceCommands() {
        expect(
            WakePhrase.command(in: "Friday, summarize my screen") == "summarize my screen",
            "activation name routes the following speech as a command"
        )
        expect(
            WakePhrase.command(in: "Hey Friday, open the settings") == "open the settings",
            "hey Friday form is accepted"
        )
        expect(WakePhrase.command(in: "Friday") == "", "wake name without a command is detected")
        expect(WakePhrase.command(in: "summarize my screen") == nil, "unaddressed speech is ignored")
    }

    private static func wakeWordSilencePolicySubmitsAfterPauseAndExpiresUnusedActivation() {
        expect(
            WakeCommandPolicy.shouldSubmit(command: "summarize this", silence: 1.3),
            "a command submits after a short silence"
        )
        expect(
            !WakeCommandPolicy.shouldSubmit(command: "summarize this", silence: 1.0),
            "speech is not submitted before the silence threshold"
        )
        expect(
            WakeCommandPolicy.shouldReset(command: "", elapsed: 5.1),
            "an unused activation returns to passive listening"
        )
        expect(
            !WakeCommandPolicy.shouldReset(command: "still speaking", elapsed: 6),
            "an active command is not discarded by the wake timeout"
        )
    }

    private static func shortcutAndDoubleEscapeGesturesAreRecognized() {
        var gestures = InputGestureRecognizer()
        expect(
            gestures.recognize(keyCode: 49, controlPressed: true, isRepeat: false, timestamp: 1) == .activate,
            "Control+Space activates Friday"
        )
        expect(
            gestures.recognize(keyCode: 53, controlPressed: false, isRepeat: false, timestamp: 2) == nil,
            "one Escape press does not emergency-stop"
        )
        expect(
            gestures.recognize(keyCode: 53, controlPressed: false, isRepeat: false, timestamp: 2.5) == .emergencyStop,
            "two Escape presses within the gesture interval emergency-stop"
        )
        expect(
            gestures.recognize(keyCode: 53, controlPressed: false, isRepeat: false, timestamp: 4) == nil,
            "a stale Escape press does not trigger emergency-stop"
        )
        expect(
            gestures.recognize(keyCode: 53, controlPressed: false, isRepeat: true, timestamp: 4.1) == nil,
            "key repeat does not trigger a gesture"
        )
    }

    private static func applicationCommandsMatchAliasesAndStructuredActions() {
        expect(
            ApplicationCommand.parse("open Safari") == ApplicationCommand(verb: .open, application: "Safari"),
            "open app command is parsed directly"
        )
        expect(
            ApplicationCommand.parse("launch VS Code!") == ApplicationCommand(verb: .open, application: "VS Code"),
            "launch command accepts punctuation and app aliases"
        )
        expect(
            ApplicationCommand.parse("switch to Chrome") == ApplicationCommand(verb: .open, application: "Chrome"),
            "switch-to command maps to app activation"
        )
        expect(
            ApplicationCommand.parse("close Spotify") == ApplicationCommand(verb: .close, application: "Spotify"),
            "close command is recognized"
        )
        expect(
            ApplicationNameMatcher.bestMatch(
                requested: "VS Code",
                candidates: ["Code", "Visual Studio Code", "Visual Studio"]
            ) == "Visual Studio Code",
            "VS Code resolves to Visual Studio Code"
        )
        expect(
            ApplicationNameMatcher.bestMatch(
                requested: "Chrome",
                candidates: ["Google Chrome", "Chromium"]
            ) == "Google Chrome",
            "Chrome resolves to Google Chrome"
        )
        expect(
            ApplicationNameMatcher.bestMatch(
                requested: "Settings",
                candidates: ["System Settings", "Safari"]
            ) == "System Settings",
            "Settings resolves to System Settings"
        )
        expect(
            ApplicationNameMatcher.bestMatch(
                requested: "Safri",
                candidates: ["System Settings", "Safari"]
            ) == "Safari",
            "minor spelling errors resolve by fuzzy match"
        )

        let reply = StructuredActionParser.parse(
            #"""
            ```json
            {"message":"Opening the requested app","action":{"type":"launch_app","app":"VS Code"}}
            ```
            """#
        )
        expect(reply?.action?.kind == .openApp, "alternate JSON action type is accepted")
        expect(reply?.action?.applicationName == "VS Code", "application aliases in action JSON are accepted")
        expect(reply?.action?.requiresConfirmation == false, "direct application launch avoids the model approval pipeline")
        let closeReply = StructuredActionParser.parse(
            #"{"message":"Close it","action":{"kind":"close_app","application":"Spotify"}}"#
        )
        expect(closeReply?.action?.requiresConfirmation == true, "app close still requires approval")
        expect(
            StructuredActionParser.parse(#"{"message":"Hello","action":null}"#)?.action == nil,
            "normal chat reply parses without an action"
        )
        expect(
            StructuredActionParser.parse(#"{"message":"Oops","action":{"kind":"not_supported"}}"#) == nil,
            "malformed action output is not silently treated as a chat-only result"
        )
    }

    private static func expect(_ condition: Bool, _ message: String) {
        guard condition else {
            fputs("Safety check failed: \(message)\n", stderr)
            exit(EXIT_FAILURE)
        }
    }
}
