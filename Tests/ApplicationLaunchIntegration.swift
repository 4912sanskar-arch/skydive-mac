import AppKit
import Foundation

@main
struct ApplicationLaunchIntegration {
    @MainActor
    static func main() async throws {
        let launcher = ApplicationLauncher()
        for alias in ["Safari", "Chrome", "VS Code", "Spotify", "Settings"] {
            if let match = try? launcher.resolve(alias) {
                print("Resolved \(alias) -> \(match.displayName)")
            }
        }
        guard let command = ApplicationCommand.parse("open Calculator"),
              command.verb == .open else {
            throw NSError(
                domain: "ApplicationLaunchIntegration",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "The direct app-open command was not recognized."]
            )
        }
        let application = try launcher.resolve(command.application)
        let wasRunning = NSRunningApplication.runningApplications(
            withBundleIdentifier: application.bundleIdentifier ?? ""
        ).isEmpty == false
        let launchedName = try await launcher.launch(command.application)

        for _ in 0..<50 {
            if let bundleIdentifier = application.bundleIdentifier,
               !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty {
                print("Launched \(launchedName) via \(application.url.path)")
                if !wasRunning {
                    NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
                        .forEach { _ = $0.terminate() }
                }
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw NSError(
            domain: "ApplicationLaunchIntegration",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Launch Services returned without Calculator appearing as a running app."]
        )
    }
}
