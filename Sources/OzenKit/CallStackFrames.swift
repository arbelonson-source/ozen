import Foundation

public enum CallStackFrames {
    public static func top(fromJSON data: Data, limit: Int = CrashDiagnostic.keptFrames) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let root = (object["callStackTree"] as? [String: Any]) ?? object
        guard let stacks = root["callStacks"] as? [[String: Any]] else { return [] }
        let stack = stacks.first { ($0["threadAttributed"] as? Bool) == true } ?? stacks.first
        var chain: [String] = []
        var frame = busiest(stack?["callStackRootFrames"] as? [[String: Any]])
        while let current = frame {
            if let name = current["binaryName"] as? String {
                let offset = (current["offsetIntoBinaryTextSegment"] as? NSNumber)?.intValue ?? 0
                chain.append("\(name) +0x\(String(offset, radix: 16))")
            }
            frame = busiest(current["subFrames"] as? [[String: Any]])
        }
        return Array(chain.reversed().prefix(limit))
    }

    private static func busiest(_ frames: [[String: Any]]?) -> [String: Any]? {
        frames?.enumerated().max { left, right in
            let l = (left.element["sampleCount"] as? NSNumber)?.intValue ?? 0
            let r = (right.element["sampleCount"] as? NSNumber)?.intValue ?? 0
            return l == r ? left.offset > right.offset : l < r
        }?.element
    }
}
