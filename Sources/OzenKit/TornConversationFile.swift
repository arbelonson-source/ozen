import Foundation

enum TornConversationFile {
    static func recovered(from data: Data) -> Data? {
        let bytes = [UInt8](data)
        let segmentsKey = Array("segments".utf8)
        var depth = 0
        var inString = false
        var escaped = false
        var expectKey = false
        var keyStart = 0
        var topKey: [UInt8] = []
        var cut = 0
        var closing = ""
        var lines = 0
        for (index, byte) in bytes.enumerated() {
            if inString {
                if escaped {
                    escaped = false
                } else if byte == 0x5C {
                    escaped = true
                } else if byte == 0x22 {
                    inString = false
                    if depth == 1, expectKey {
                        topKey = Array(bytes[(keyStart + 1)..<index])
                        expectKey = false
                    } else if depth == 1 {
                        cut = index + 1
                        closing = "}"
                    }
                }
                continue
            }
            switch byte {
            case 0x20, 0x09, 0x0A, 0x0D:
                continue
            case 0x22:
                if depth == 0 { return nil }
                inString = true
                keyStart = index
            case 0x7B, 0x5B:
                if depth == 0 && byte != 0x7B { return nil }
                depth += 1
                if depth == 1 { expectKey = true }
            case 0x7D, 0x5D:
                depth -= 1
                if depth <= 0 { return nil }
                if depth == 1 {
                    cut = index + 1
                    closing = "}"
                } else if depth == 2, topKey == segmentsKey, byte == 0x7D {
                    cut = index + 1
                    closing = "]}"
                    lines += 1
                }
            case 0x2C:
                if depth == 1 {
                    cut = index
                    closing = "}"
                    expectKey = true
                }
            default:
                if depth == 0 { return nil }
            }
        }
        guard depth >= 1, lines > 0 else { return nil }
        return Data(bytes[0..<cut]) + Data(closing.utf8)
    }
}
