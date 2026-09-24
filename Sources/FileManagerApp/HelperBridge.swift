import Foundation
import FileManagerCore

enum BridgeError: LocalizedError {
    case unavailable, stopped, invalidResponse, timeout, remote(String)
    var errorDescription: String? {
        switch self {
        case .unavailable: return "找不到文件服务辅助程序。请通过 scripts/build.sh 构建并运行 .app。"
        case .stopped: return "连接已断开或操作已取消。"
        case .invalidResponse: return "文件服务返回了无法识别的响应。"
        case .timeout: return "操作等待超时，连接已停止。"
        case .remote(let message): return message
        }
    }
}

/// One serialized protocol stream per active site. No shell or plaintext credentials.
@MainActor final class HelperBridge {
    var onEvent: ((HelperResponse) -> Void)?
    var onUnexpectedExit: (() -> Void)?
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var reader: LineReader?
    private var pending: [String: CheckedContinuation<HelperResponse, Error>] = [:]
    private var generation = UUID()

    func start() throws {
        stop()
        let root = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers")
        let executable = root.appendingPathComponent("filemanager-helper")
        let askpass = root.appendingPathComponent("FileManagerAskpass")
        guard FileManager.default.isExecutableFile(atPath: executable.path),
              FileManager.default.isExecutableFile(atPath: askpass.path) else { throw BridgeError.unavailable }
        let token = generation
        let process = Process()
        let stdin = Pipe(), stdout = Pipe()
        process.executableURL = executable
        process.standardInput = stdin; process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment
        environment["FM_ASKPASS_PATH"] = askpass.path
        process.environment = environment
        // Readability callbacks apply backpressure and preserve wire order on the main actor.
        // No unbounded Task-per-event queue; EOF is delivered after all preceding frames.
        let reader = LineReader { [weak self] data in
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    guard let self, self.generation == token else { return }
                    self.receive(data)
                }
            }
        } onFailure: { [weak self] in
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    guard let self, self.generation == token else { return }
                    self.failAll(BridgeError.invalidResponse); self.stop(); self.onUnexpectedExit?()
                }
            }
        }
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if !data.isEmpty { reader.append(data) }
            else {
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        guard let self, self.generation == token else { return }
                        self.failAll(BridgeError.stopped); self.stop(); self.onUnexpectedExit?()
                    }
                }
            }
        }
        self.process = process; self.input = stdin.fileHandleForWriting
        self.output = stdout.fileHandleForReading; self.reader = reader
        do { try process.run() } catch { stop(); throw error }
    }

    func request(_ request: HelperRequest) async throws -> HelperResponse {
        guard process?.isRunning == true, let input else { throw BridgeError.stopped }
        // Local navigation history is not part of the bounded helper control frame.
        var wireRequest = request
        wireRequest.site?.workspace = nil
        var data = try JSONEncoder().encode(wireRequest); data.append(0x0a)
        let token = generation
        return try await withCheckedThrowingContinuation { continuation in
            pending[request.id] = continuation
            do { try input.write(contentsOf: data) }
            catch {
                pending.removeValue(forKey: request.id)?.resume(throwing: error)
                stop(); onUnexpectedExit?()
            }
            if ["connect", "list", "ping", "cancel"].contains(request.method) { Task { [weak self] in
                try? await Task.sleep(nanoseconds: request.method == "connect" ? 130_000_000_000 : 45_000_000_000)
                guard let self, self.generation == token, self.pending[request.id] != nil else { return }
                self.failAll(BridgeError.timeout); self.stop(); self.onUnexpectedExit?()
            } }
        }
    }

    func stop() {
        generation = UUID()
        failAll(BridgeError.stopped)
        output?.readabilityHandler = nil
        try? input?.close(); try? output?.close()
        input = nil; output = nil; reader = nil
        if let process, process.isRunning {
            process.terminationHandler = nil
            process.terminate()
            // The Go bridge cancels and reaps its ssh process group on SIGTERM/stdin EOF.
        }
        process = nil
    }

    private func receive(_ data: Data) {
        guard let response = try? JSONDecoder().decode(HelperResponse.self, from: data) else {
            failAll(BridgeError.invalidResponse); stop(); onUnexpectedExit?(); return
        }
        if response.event != nil { onEvent?(response); return }
        guard let continuation = pending.removeValue(forKey: response.id) else { return }
        if response.ok { continuation.resume(returning: response) }
        else { continuation.resume(throwing: BridgeError.remote(response.error ?? "操作失败")) }
    }
    private func failAll(_ error: Error) {
        let continuations = pending.values; pending.removeAll()
        for continuation in continuations { continuation.resume(throwing: error) }
    }
}

private final class LineReader: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private let onLine: (Data) -> Void
    private let onFailure: () -> Void
    init(onLine: @escaping (Data) -> Void, onFailure: @escaping () -> Void) {
        self.onLine = onLine; self.onFailure = onFailure
    }
    func append(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        buffer.append(data)
        guard buffer.count <= 8 * 1024 * 1024 else { buffer.removeAll(); onFailure(); return }
        while let end = buffer.firstIndex(of: 0x0a) {
            let line = Data(buffer[..<end]); buffer.removeSubrange(...end)
            if !line.isEmpty { onLine(line) }
        }
    }
}
