import Foundation

/// Accumulates newline-delimited protocol frames with a bounded buffer cap.
public struct LineFramer: Sendable {
    public enum Result: Equatable, Sendable {
        case lines([Data])
        case overflow
    }

    public let maxBufferBytes: Int
    private var buffer = Data()

    public init(maxBufferBytes: Int = 8 * 1024 * 1024) {
        self.maxBufferBytes = maxBufferBytes
    }

    public mutating func append(_ chunk: Data) -> Result {
        buffer.append(chunk)
        if buffer.count > maxBufferBytes {
            buffer.removeAll()
            return .overflow
        }
        var lines: [Data] = []
        while let end = buffer.firstIndex(of: 0x0a) {
            let line = Data(buffer[..<end])
            buffer.removeSubrange(...end)
            if !line.isEmpty {
                lines.append(line)
            }
        }
        return .lines(lines)
    }

    public mutating func reset() {
        buffer.removeAll()
    }
}
