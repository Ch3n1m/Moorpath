import Foundation
import Darwin
import FileManagerCore

enum BridgeError: LocalizedError {
    case unavailable, stopped, invalidResponse, timeout, remote(String, code: String? = nil, diagnostic: String? = nil)
    var errorDescription: String? {
        switch self {
        case .unavailable: return "找不到文件服务辅助程序。请通过 scripts/build.sh 构建并运行 .app。"
        case .stopped: return "连接已断开或操作已取消。"
        case .invalidResponse: return "文件服务返回了无法识别的响应。"
        case .timeout: return "操作等待超时，连接已停止。"
        case .remote(let message, _, _): return message
        }
    }
    var code: String? {
        if case .remote(_, let code, _) = self { return code }
        return nil
    }
    var diagnostic: String? {
        if case .remote(_, _, let diagnostic) = self { return diagnostic }
        return nil
    }
}

/// One serialized protocol stream per active site. No shell or plaintext credentials.
@MainActor final class HelperBridge {
    var onEvent: ((HelperResponse) -> Void)?
    var onUnexpectedExit: ((String?) -> Void)?

    private let readQueue = DispatchQueue(label: "local.filemanager.bridge.read")
    private let writeQueue = DispatchQueue(label: "local.filemanager.bridge.write")

    private var process: Process?
    private var stdinHandle: FileHandle?
    private var stdoutSource: DispatchSourceRead?
    private var stderrSource: DispatchSourceRead?
    private var pending: [String: CheckedContinuation<HelperResponse, Error>] = [:]
    private var timeouts: [String: Task<Void, Never>] = [:]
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
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.executableURL = executable
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        var environment = ProcessInfo.processInfo.environment
        environment["FM_ASKPASS_PATH"] = askpass.path
        process.environment = environment

        let stdinHandle = stdinPipe.fileHandleForWriting
        let stdoutHandle = stdoutPipe.fileHandleForReading
        let stderrHandle = stderrPipe.fileHandleForReading
        Self.setNonBlocking(stdoutHandle.fileDescriptor)
        Self.setNonBlocking(stderrHandle.fileDescriptor)

        var lineBuffer = Data()
        var stderrBuffer = Data()
        let readQueue = self.readQueue

        let stderrSource = DispatchSource.makeReadSource(fileDescriptor: stderrHandle.fileDescriptor, queue: readQueue)
        stderrSource.setEventHandler {
            var chunk = [UInt8](repeating: 0, count: 4096)
            let fd = stderrHandle.fileDescriptor
            while true {
                let n = Darwin.read(fd, &chunk, chunk.count)
                if n > 0 {
                    stderrBuffer.append(contentsOf: chunk[..<n])
                    if stderrBuffer.count > 4096 {
                        stderrBuffer.removeFirst(stderrBuffer.count - 4096)
                    }
                } else if n == 0 {
                    stderrSource.cancel()
                    break
                } else if errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                } else if errno != EINTR {
                    stderrSource.cancel()
                    break
                }
            }
        }
        stderrSource.setCancelHandler {
            try? stderrHandle.close()
        }

        let stdoutSource = DispatchSource.makeReadSource(fileDescriptor: stdoutHandle.fileDescriptor, queue: readQueue)
        stdoutSource.setEventHandler { [weak self] in
            var chunk = [UInt8](repeating: 0, count: 65536)
            let fd = stdoutHandle.fileDescriptor
            var lines: [Data] = []
            var eof = false
            var overflow = false

            while true {
                let n = Darwin.read(fd, &chunk, chunk.count)
                if n > 0 {
                    lineBuffer.append(contentsOf: chunk[..<n])
                    if lineBuffer.count > 8 * 1024 * 1024 {
                        lineBuffer.removeAll()
                        overflow = true
                        break
                    }
                    while let end = lineBuffer.firstIndex(of: 0x0a) {
                        let line = Data(lineBuffer[..<end])
                        lineBuffer.removeSubrange(...end)
                        if !line.isEmpty { lines.append(line) }
                    }
                } else if n == 0 {
                    eof = true
                    break
                } else if errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                } else if errno != EINTR {
                    eof = true
                    break
                }
            }

            if !lines.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    for line in lines {
                        self.receive(line)
                    }
                }
            }

            if overflow {
                stdoutSource.cancel()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.failAll(BridgeError.invalidResponse)
                    self.stop()
                    self.onUnexpectedExit?(nil)
                }
            } else if eof {
                let tail = String(decoding: stderrBuffer, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                stdoutSource.cancel()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.failAll(BridgeError.stopped)
                    self.stop()
                    self.onUnexpectedExit?(tail.isEmpty ? nil : tail)
                }
            }
        }
        stdoutSource.setCancelHandler {
            try? stdoutHandle.close()
        }

        self.process = process
        self.stdinHandle = stdinHandle
        self.stdoutSource = stdoutSource
        self.stderrSource = stderrSource

        stderrSource.resume()
        stdoutSource.resume()
        do {
            try process.run()
        } catch {
            stop()
            throw error
        }
    }

    func request(_ request: HelperRequest) async throws -> HelperResponse {
        guard process?.isRunning == true, let stdinHandle else { throw BridgeError.stopped }
        // Local navigation history is not part of the bounded helper control frame.
        var wireRequest = request
        wireRequest.site?.workspace = nil
        var data = try JSONEncoder().encode(wireRequest)
        data.append(0x0a)
        let token = generation
        let requestID = request.id

        return try await withCheckedThrowingContinuation { continuation in
            pending[requestID] = continuation
            writeQueue.async { [weak self] in
                do {
                    try stdinHandle.write(contentsOf: data)
                } catch {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.generation == token else { return }
                        self.timeouts.removeValue(forKey: requestID)?.cancel()
                        self.pending.removeValue(forKey: requestID)?.resume(throwing: error)
                        self.stop()
                        self.onUnexpectedExit?(nil)
                    }
                }
            }
            if ["connect", "list", "ping", "cancel"].contains(request.method) {
                let timeoutSeconds: UInt64 = request.method == "connect" ? 130 : 45
                timeouts[requestID] = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: timeoutSeconds * 1_000_000_000)
                    guard !Task.isCancelled else { return }
                    guard let self, self.generation == token, self.pending[requestID] != nil else { return }
                    self.failAll(BridgeError.timeout)
                    self.stop()
                    self.onUnexpectedExit?(nil)
                }
            }
        }
    }

    func stop() {
        generation = UUID()
        failAll(BridgeError.stopped)

        stdoutSource?.cancel()
        stdoutSource = nil
        stderrSource?.cancel()
        stderrSource = nil

        if let handle = stdinHandle {
            stdinHandle = nil
            writeQueue.async {
                try? handle.close()
            }
        }

        if let process, process.isRunning {
            process.terminationHandler = nil
            process.terminate()
            // The Go bridge cancels and reaps its ssh process group on SIGTERM/stdin EOF.
        }
        process = nil
    }

    private func receive(_ data: Data) {
        guard let response = try? JSONDecoder().decode(HelperResponse.self, from: data) else {
            failAll(BridgeError.invalidResponse)
            stop()
            onUnexpectedExit?(nil)
            return
        }
        if response.event != nil {
            onEvent?(response)
            return
        }
        timeouts.removeValue(forKey: response.id)?.cancel()
        guard let continuation = pending.removeValue(forKey: response.id) else { return }
        if response.ok {
            continuation.resume(returning: response)
        } else {
            continuation.resume(throwing: BridgeError.remote(response.error ?? "操作失败", code: response.code, diagnostic: response.diagnostic))
        }
    }

    private func failAll(_ error: Error) {
        let tasks = timeouts.values
        timeouts.removeAll()
        for task in tasks { task.cancel() }

        let continuations = pending.values
        pending.removeAll()
        for continuation in continuations { continuation.resume(throwing: error) }
    }

    private static func setNonBlocking(_ fd: Int32) {
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
    }
}
