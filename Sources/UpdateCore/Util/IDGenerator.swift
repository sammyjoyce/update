import Foundation

public enum IDGenerator {
    /// Generate a stable app_id from a bundle path.
    /// The same path gives the same id in every run, so ignore rules and skips survive a scan.
    public static func appId(forPath path: String) -> String {
        let hash = stableHash(path)
        return "app_\(hash)"
    }

    /// Generate a unique plan ID.
    public static func generatePlanId() -> String {
        "plan_\(compactUUID())"
    }

    /// Generate a unique trace ID.
    public static func generateTraceId() -> String {
        "trace_\(compactUUID())"
    }

    private static func compactUUID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(24).description
    }

    /// FNV-1a. Swift's own Hasher gives another value in every run.
    private static func stableHash(_ input: String) -> String {
        let hash = input.utf8.reduce(14_695_981_039_346_656_037 as UInt64) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return String(hash, radix: 36).padding(toLength: 16, withPad: "0", startingAt: 0)
    }
}
