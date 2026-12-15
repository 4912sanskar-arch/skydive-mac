import SwiftUI

@main
struct SkydiveMacApp: App {
    @StateObject private var assistant = AssistantViewModel()

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView(model: assistant)
        }
        .windowResizability(.contentSize)

        MenuBarExtra {
            FridayMenuBarControls(model: assistant)
        } label: {
            Label(
                "Friday",
                systemImage: assistant.wakeWordEnabled ? "waveform" : "waveform.slash"
            )
        }
    }
}

private struct FridayMenuBarControls: View {
    @ObservedObject var model: AssistantViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Toggle(
            "Hands-free wake word",
            isOn: Binding(
                get: { model.wakeWordEnabled },
                set: model.setWakeWordEnabled
            )
        )
        Text(model.wakeWord.state.title)
            .font(.caption)
        Divider()
        Button("Show Friday") {
            openWindow(id: "main")
        }
        Button("Emergency stop") {
            model.stop()
        }
        Button("Resume Friday") {
            model.resume()
        }
    }
}
