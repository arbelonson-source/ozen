import Foundation
import OzenKit

let arguments = CommandLine.arguments
let folder = URL(fileURLWithPath: arguments[1])
let outPath = arguments[2]
let chunk = 1600
let rate = 16000.0

let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    .filter { $0.hasSuffix(".pcm") }
    .sorted()

var lines = ["name\talerted\tfirst_second"]
for name in names {
    let data = try Data(contentsOf: folder.appendingPathComponent(name))
    let count = data.count / 2
    let samples: [Float] = data.withUnsafeBytes { raw in
        (0..<count).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768 }
    }
    let pattern = SmokeAlarmPattern()
    var first = -1.0
    var start = 0
    while start < count {
        let end = min(start + chunk, count)
        if pattern.add(Array(samples[start..<end])) && first < 0 { first = Double(end) / rate }
        start = end
    }
    let stem = String(name.dropLast(4))
    lines.append("\(stem)\t\(first >= 0 ? 1 : 0)\t\(String(format: "%.1f", first))")
}
try (lines.joined(separator: "\n") + "\n").write(toFile: outPath, atomically: true, encoding: .utf8)
