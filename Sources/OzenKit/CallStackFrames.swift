import Foundation

public enum CallStackFrames {
    public static func top(fromJSON data: Data, limit: Int = CrashDiagnostic.keptFrames) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let stacks = root["callStacks"] as? [[String: Any]] else { return [] }
        let stack = stacks.first { ($0["threadAttributed"] as? Bool) == true } ?? stacks.first
        var chain: [String] = []
        var frame = (stack?["callStackRootFrames"] as? [[String: Any]])?.first
        while let current = frame {
            if let name = current["binaryName"] as? String {
                let offset = (current["offsetIntoBinaryTextSegment"] as? NSNumber)?.intValue ?? 0
                chain.append("\(name) +0x\(String(offset, radix: 16))")
            }
            frame = (current["subFrames"] as? [[String: Any]])?.first
        }
        return Array(chain.reversed().prefix(limit))
    }
}
