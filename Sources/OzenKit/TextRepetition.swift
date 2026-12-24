import Foundation

enum TextRepetition {
    private static let headerHalfBits = 132
    private static let letterHalfBits = 15
    private static let copyHalfBits = 24

    static func score(_ text: String) -> Float {
        let bytes = Array(text.utf8)
        guard !bytes.isEmpty else { return 0 }
        var cost = headerHalfBits
        var index = 0
        while index < bytes.count {
            var length = 0
            var distance = 0
            var earlier = index - 1
            while earlier >= 0, length < 258, index + length < bytes.count {
                if bytes[earlier + length] == bytes[index + length] {
                    var alike = 0
                    while alike < 258, index + alike < bytes.count, bytes[earlier + alike] == bytes[index + alike] { alike += 1 }
                    if alike > length {
                        length = alike
                        distance = index - earlier
                    }
                }
                earlier -= 1
            }
            if length >= 3 {
                cost += copyHalfBits + 2 * (halvings(length - 3, until: 8) + halvings(distance - 1, until: 4))
                index += length
            } else {
                cost += letterHalfBits
                index += 1
            }
        }
        return Float(16 * bytes.count) / Float(cost)
    }

    static func saidOver(_ words: [String]) -> (size: Int, copies: Int, rest: Int)? {
        guard words.count >= 2 else { return nil }
        for size in 1...(words.count / 2) where (size..<words.count).allSatisfy({ words[$0] == words[$0 - size] }) {
            return (size, words.count / size, words.count % size)
        }
        return nil
    }

    private static func halvings(_ value: Int, until limit: Int) -> Int {
        var value = value
        var count = 0
        while value >= limit {
            value /= 2
            count += 1
        }
        return count
    }
}
