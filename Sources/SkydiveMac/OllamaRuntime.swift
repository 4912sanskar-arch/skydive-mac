import Combine
import Foundation

@MainActor
final class OllamaRuntime: ObservableObject {
    @Published private(set) var status = "Starting local model service…"
    @Published private(set) var progress: Double?
    @Published private(set) var isReady = false
    @Published private(set) var isPreparing = false
    @Published private(set) var readyModel: String?

    private let baseURL = URL(string: "http://127.0.0.1:11434")!
    private var serveProcess: Process?

    func prepare(model: String) async {
        guard !isPreparing else { return }
        isPreparing = true
        isReady = false
        readyModel = nil
        progress = nil
        defer { isPreparing = false }

        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ModelNamePolicy.isValid(model) else {
            status = "Enter a valid Ollama model name"
            return
        }

        for attempt in 0..<5 {
            do {
                if (try? await installedModels()) == nil {
                    status = "Starting Ollama on this Mac…"
                    try await startServerIfNeeded()
                    try await waitForServer()
                }

                let models = try await installedModels()
                if !ModelNamePolicy.isInstalled(model, among: models) {
                    status = "Downloading \(model)…"
                    progress = 0
                    let result = await pull(model: model)
                    guard result == 0 else {
                        throw RuntimeError.commandFailed(
                            "Ollama could not download \(model). Check the internet connection and select Retry setup."
                        )
                    }
                }

                let verifiedModels = try await installedModels()
                guard ModelNamePolicy.isInstalled(model, among: verifiedModels) else {
                    throw RuntimeError.modelMissing(model)
                }
                progress = nil
                isReady = true
                readyModel = model
                status = "Ready · \(model) running locally"
                return
            } catch {
                if attempt == 4 {
                    progress = nil
                    status = error.localizedDescription
                    return
                }
                status = "Retrying local AI setup (\(attempt + 1)/4)…"
                try? await Task.sleep(for: .seconds(min(8, 1 << attempt)))
            }
        }
    }

    private func installedModels() async throws -> [String] {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/tags"))
        request.timeoutInterval = 4
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw URLError(.cannotConnectToHost)
        }
        return try JSONDecoder().decode(OllamaModelList.self, from: data).models.map(\.name)
    }

    private func startServerIfNeeded() async throws {
        if (try? await installedModels()) != nil { return }
        if let serveProcess, serveProcess.isRunning { return }
        guard let executable = ollamaExecutable() else {
            throw RuntimeError.ollamaNotInstalled
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = ["serve"]
        var environment = ProcessInfo.processInfo.environment
        environment["OLLAMA_HOST"] = "127.0.0.1:11434"
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            serveProcess = process
        } catch {
            throw RuntimeError.commandFailed("Could not start Ollama: \(error.localizedDescription)")
        }
    }

    private func waitForServer() async throws {
        for _ in 0..<30 {
            if (try? await installedModels()) != nil { return }
            if let serveProcess, !serveProcess.isRunning {
                throw RuntimeError.commandFailed("Ollama stopped before its local API became ready.")
            }
            try await Task.sleep(for: .seconds(1))
        }
        throw RuntimeError.commandFailed("Ollama did not start at 127.0.0.1:11434.")
    }

    private func ollamaExecutable() -> URL? {
        let pathEntries = ProcessInfo.processInfo.environment["PATH", default: ""]
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent("ollama") }
        let standardPaths = [
            "/opt/homebrew/bin/ollama",
            "/usr/local/bin/ollama",
            "/opt/local/bin/ollama"
        ].map(URL.init(fileURLWithPath:))
        return (pathEntries + standardPaths).first {
            FileManager.default.isExecutableFile(atPath: $0.path)
        }
    }

    private func pull(model: String) async -> Int32 {
        guard let executable = ollamaExecutable() else { return -1 }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["pull", model]
        var environment = ProcessInfo.processInfo.environment
        environment["OLLAMA_HOST"] = "127.0.0.1:11434"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        return await withCheckedContinuation { continuation in
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                let output = String(decoding: data, as: UTF8.self)
                Task { @MainActor in self?.consumePullOutput(output, model: model) }
            }
            process.terminationHandler = { [weak self] completedProcess in
                pipe.fileHandleForReading.readabilityHandler = nil
                let remaining = pipe.fileHandleForReading.readDataToEndOfFile()
                let tail = String(decoding: remaining, as: UTF8.self)
                Task { @MainActor in
                    if !tail.isEmpty { self?.consumePullOutput(tail, model: model) }
                    continuation.resume(returning: completedProcess.terminationStatus)
                }
            }
            do {
                try process.run()
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                Task { @MainActor in
                    self.status = "Could not start model download: \(error.localizedDescription)"
                    continuation.resume(returning: -1)
                }
            }
        }
    }

    private func consumePullOutput(_ output: String, model: String) {
        let line = output.split(whereSeparator: { $0 == "\r" || $0 == "\n" })
            .map(String.init)
            .last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
        guard let line else { return }
        status = "Downloading \(model) · \(line.trimmingCharacters(in: .whitespaces))"
        if let match = line.range(of: #"\d+(?:\.\d+)?%"#, options: .regularExpression),
           let value = Double(line[match].dropLast()) {
            progress = min(1, max(0, value / 100))
        }
    }
}

private enum RuntimeError: LocalizedError {
    case ollamaNotInstalled
    case modelMissing(String)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .ollamaNotInstalled:
            return "Ollama is not installed. Install Ollama, then select Retry setup."
        case .modelMissing(let model):
            return "The local model \(model) is still missing after download."
        case .commandFailed(let message):
            return message
        }
    }
}
