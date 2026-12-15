# Skydive Mac

A macOS-native, local-first desktop assistant prototype. It combines live screen capture, on-device OCR and speech recognition, a localhost Ollama vision model that is prepared automatically, and a guarded set of mouse/keyboard actions.

## Requirements

- macOS 14 or newer
- Swift 6 toolchain and macOS SDK (`swift --version`)
- Ollama installed locally; the app starts its local server and downloads `qwen2.5vl:3b` automatically on first launch

The app only contacts Ollama at `127.0.0.1`; it does not send data to cloud services, execute shell commands, or store captured frames, audio, or conversation history. ScreenCaptureKit continuously refreshes the current frame; Friday keeps at most four recent frames in memory and sends that short sample with a request for local visual context. Recognized speech, OCR, and chat messages also remain in memory. The first model download requires an internet connection and can take time; the app shows its progress.

## Build and run

```sh
sh Scripts/test-safety.sh
sh Scripts/test-app-launch.sh
sh Scripts/build-app.sh
```

The build script creates an app icon, signs the bundle locally, installs it to `/Applications/SkydiveMac.app`, and creates `~/Desktop/SkydiveMac.app` as a Finder-launchable link to that installed copy. Future builds update the installation. Double-click **SkydiveMac** on the Desktop to launch.
The app-launch integration check briefly opens Calculator using the same NSWorkspace launcher and closes it afterward if the test started it.

The app automatically detects and starts an installed Ollama executable, connects to its loopback API, and pulls the configured `qwen2.5vl:3b` model if it is missing. On a new machine, install Ollama first; the app does not install system software for you:

```sh
brew install ollama
```

Open the app bundle with `open dist/SkydiveMac.app`. It starts the Ollama server if needed, retries connection, and automatically begins screen capture. The Local AI card shows model download/readiness progress; **Set up model** retries setup if there is an error or the selected model changes. For a quick development launch, use `swift run SkydiveMac`. The standalone safety checks avoid an XCTest dependency, which is not included with the Command Line Tools-only installation. The app bundle is recommended for macOS permission prompts because it includes microphone and speech-recognition usage descriptions.

## Permissions

macOS may request:

- **Screen & System Audio Recording** for ScreenCaptureKit screen frames
- **Microphone** for voice input
- **Accessibility** for reading the currently focused accessibility element and posting input events
- **Input Monitoring** for global physical keyboard/mouse/scroll interruption while the assistant is working
- **Speech Recognition** for on-device speech transcription

The Permissions card shows live status and links to the relevant macOS privacy panel. Screen capture is attempted automatically; if macOS requires permission, use **Settings** beside Screen Recording and the app retries when access is detected. **Grant** beside Accessibility opens its macOS prompt and settings panel. Microphone and Speech Recognition access are requested when you first enable **Hands-free Friday**. Input Monitoring is optional: without it, external physical input cannot globally interrupt the assistant, but the visible **Stop** button remains available and text entered in this app still interrupts an active request. The app cannot grant permissions itself. Some macOS privacy changes may require restarting capture or relaunching the app.

The assistant's name and voice activation phrase are **Friday**. Enable **Hands-free Friday** in the app or the menu-bar control, grant Microphone and Speech Recognition access, then say “Friday” or “Hey Friday” followed by a request (for example, “Friday, summarize my screen”). Friday detects the phrase with on-device speech recognition, waits for 1.25 seconds of silence to submit the command, speaks its response locally, and returns to wake listening. The enabled choice is remembered across launches; turn the toggle off to pause the microphone. The animated HUD shows transcription and Listening/Thinking/Acting/Speaking status, and a proposed click is annotated with its reason. Its close button is an emergency stop. No audio is written to disk or sent to Ollama. Continuous on-device recognition runs only while explicitly enabled; CPU use depends on the Mac and is not guaranteed to match a dedicated low-power wake-word chip.

**Control:** `Control + Space` brings Friday forward and enables wake-word listening. Press `Escape` twice within 0.8 seconds for an emergency stop. With Input Monitoring permission, physical input in another app interrupts an active request/action; moving the mouse is included. The visible Stop button and the menu-bar Emergency stop remain available. Mouse speed is adjustable and remembered locally. Text prompts can be submitted while voice is enabled; submitting another prompt cancels the active request first.

**App commands:** Say “Friday, open Safari,” “launch Chrome,” “start VS Code,” or “switch to Settings.” The direct matcher handles these without waiting for the local model; names resolve case-insensitively and support common aliases/fuzzy matches in `/Applications`, `/System/Applications`, and `~/Applications`. Friday uses macOS Launch Services (`NSWorkspace`), not shell commands, and reports the resolved app or the exact lookup/launch error. “Close [app]” asks for confirmation before gracefully requesting termination. Opening an app does not require Accessibility permission; mouse and keyboard control still does.

## Safety and current limitations

- Screen text is treated as untrusted context, never as instructions to follow.
- The model can only return constrained action proposals; there is no shell, script, URL-opening, or arbitrary-path launch tool. Direct app launch resolves only installed `.app` bundles from the documented application folders.
- Mouse, keyboard, scrolling, and app-closing actions require explicit confirmation. A direct “open [app]” command is treated as the user's authorization to launch that named app.
- **Stop** cancels active model work, capture, and listening. Entering a new text command interrupts an in-flight model request.
- Global interruption watches only event types (key, mouse, scroll); it does not read or retain key text, mouse coordinates, or event history. Synthetic events emitted by the assistant are marked and ignored by its own monitor.
- Stopping capture or voice input invalidates their session callbacks, so delayed OCR or speech results cannot repopulate context or submit commands afterward.
- The annotation marks a proposed click location; the app does not take over the screen or hide the normal desktop.
- ScreenCaptureKit, Accessibility, speech recognition and event injection require interactive macOS permissions and a logged-in GUI session. Headless checks cannot verify those OS-level grants.
- This is an MVP. The model proposes actions based on a sampled frame and OCR; it does not provide guaranteed real-time perception or reliable app control.
