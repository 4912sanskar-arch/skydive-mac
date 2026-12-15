import AppKit
import Foundation

enum ApplicationLaunchError: LocalizedError {
    case notFound(String)
    case launchFailed(String, String)
    case notRunning(String)
    case closeFailed(String)

    var errorDescription: String? {
        switch self {
        case .notFound(let name):
            return "Could not find “\(name)” in /Applications, /System/Applications, or ~/Applications."
        case .launchFailed(let name, let reason):
            return "macOS could not open \(name): \(reason)"
        case .notRunning(let name):
            return "\(name) is not currently running."
        case .closeFailed(let name):
            return "macOS did not allow \(name) to close."
        }
    }
}

struct InstalledApplication {
    let url: URL
    let displayName: String
    let bundleIdentifier: String?
}

@MainActor
final class ApplicationLauncher {
    private let fileManager = FileManager.default
    private let workspace = NSWorkspace.shared

    func resolve(_ requestedName: String) throws -> InstalledApplication {
        let applications = installedApplications()
        guard let match = ApplicationNameMatcher.bestMatch(
            requested: requestedName,
            candidates: applications.flatMap { [$0.displayName, $0.url.deletingPathExtension().lastPathComponent] }
        ), let application = applications.first(where: {
            $0.displayName == match || $0.url.deletingPathExtension().lastPathComponent == match
        }) else {
            throw ApplicationLaunchError.notFound(requestedName)
        }
        return application
    }

    func launch(_ requestedName: String) async throws -> String {
        let application = try resolve(requestedName)
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                workspace.openApplication(at: application.url, configuration: NSWorkspace.OpenConfiguration()) {
                    runningApplication, error in
                    if let error {
                        continuation.resume(throwing: ApplicationLaunchError.launchFailed(
                            application.displayName,
                            error.localizedDescription
                        ))
                    } else if runningApplication == nil {
                        continuation.resume(throwing: ApplicationLaunchError.launchFailed(
                            application.displayName,
                            "Launch Services did not return a running application."
                        ))
                    } else {
                        continuation.resume()
                    }
                }
            }
        } catch {
            throw error
        }
        return application.displayName
    }

    func close(_ requestedName: String) throws -> String {
        let application = try resolve(requestedName)
        guard let identifier = application.bundleIdentifier else {
            throw ApplicationLaunchError.notRunning(application.displayName)
        }
        let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        guard !runningApps.isEmpty else {
            throw ApplicationLaunchError.notRunning(application.displayName)
        }
        guard runningApps.allSatisfy({ $0.terminate() }) else {
            throw ApplicationLaunchError.closeFailed(application.displayName)
        }
        return application.displayName
    }

    private func installedApplications() -> [InstalledApplication] {
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            fileManager.homeDirectoryForCurrentUser.appending(path: "Applications", directoryHint: .isDirectory)
        ]
        var seenPaths = Set<String>()
        let applicationURLs = roots.flatMap { root -> [URL] in
            guard let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return [] }
            var matches: [URL] = []
            for case let url as URL in enumerator {
                if url.pathExtension.lowercased() == "app" {
                    matches.append(url)
                    enumerator.skipDescendants()
                }
            }
            return matches
        }
        return applicationURLs.compactMap { url in
            guard seenPaths.insert(url.standardizedFileURL.path).inserted,
                  let bundle = Bundle(url: url) else { return nil }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            return InstalledApplication(
                url: url,
                displayName: name,
                bundleIdentifier: bundle.bundleIdentifier
            )
        }
    }
}
