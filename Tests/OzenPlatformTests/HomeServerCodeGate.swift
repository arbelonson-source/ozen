@MainActor
enum HomeServerCodeGate {
    private static var busy = false
    private static var waiting: [CheckedContinuation<Void, Never>] = []

    static func enter() async {
        if busy {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            busy = true
        }
    }

    static func leave() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}
