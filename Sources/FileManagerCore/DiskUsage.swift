import Foundation

public struct DiskUsage: Decodable, Sendable {
    public let total: Int64
    public let used: Int64
    public let available: Int64

    public init(total: Int64, used: Int64, available: Int64) {
        self.total = total; self.used = used; self.available = available
    }
    public var isValid: Bool { total > 0 && used >= 0 && used <= total && available >= 0 && available <= total - used }
    public var fraction: Double { isValid ? Double(used) / Double(total) : 0 }
    public var level: Int {
        guard isValid else { return 0 }
        let free = Double(available) / Double(total)
        return free <= 0.05 ? 2 : free <= 0.10 ? 1 : 0
    }
    public var label: String { "\(format(used)) / \(format(total))" }
    public var detail: String {
        "已用 \(format(used))，总量 \(format(total))，当前账号可用 \(format(available))" +
        (level == 2 ? "，空间严重不足" : level == 1 ? "，可用空间偏低" : "")
    }
    private func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
