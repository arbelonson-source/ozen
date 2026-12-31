import Foundation
import Testing
@testable import OzenKit

@Suite("CrashDiagnostics")
struct CrashDiagnosticsTests {
    private let crash = CrashDiagnostic(
        kind: .crash,
        appVersion: "0.4.0 (57)",
        at: 1_764_000_000,
        exceptionType: 1,
        exceptionCode: 1,
        signal: 11,
        terminationReason: "Namespace SIGNAL, Code 11",
        frames: ["Ozen +0x1a2b3c", "libsystem_kernel.dylib +0x44", "/Users/dana/Library/Ozen +0x9", "f4", "f5", "f6", "f7"]
    )

    @Test("a crash becomes one plain English line with its details and only the top frames")
    func crashLine() throws {
        let lines = CrashDiagnosticsText.lines([crash], utcOffsetAt: { _ in 0 })
        try #require(lines.count == 1)
        let line = lines[0]
        #expect(line.contains("crash"))
        #expect(line.contains("app 0.4.0 (57)"))
        #expect(line.contains("2025-11-24 16:00:00"))
        #expect(line.contains("exception 1 code 1 signal 11"))
        #expect(line.contains("Namespace SIGNAL, Code 11"))
        #expect(line.contains("Ozen +0x1a2b3c"))
        #expect(!line.contains("f6"))
    }

    @Test("a path with a person's name is cut down to the file name")
    func noPaths() {
        let line = CrashDiagnosticsText.lines([crash], utcOffsetAt: { _ in 0 })[0]
        #expect(!line.contains("dana"))
        #expect(!line.contains("/Users"))
    }

    @Test("a hang names how long it lasted and an empty list says nothing was seen")
    func hangAndEmpty() {
        let hang = CrashDiagnostic(kind: .hang, appVersion: "0.4.0 (57)", at: 0, durationSeconds: 3.5, frames: [])
        #expect(CrashDiagnosticsText.lines([hang], utcOffsetAt: { _ in 0 })[0].contains("hang 3.5 s"))
        #expect(CrashDiagnosticsText.lines([], utcOffsetAt: { _ in 0 }) == [])
    }

    @Test("the store keeps the newest few entries within a small size and survives a reopen")
    func storeCaps() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("crash-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = CrashDiagnosticStore(fileURL: url)
        for index in 0..<(CrashDiagnosticStore.maximumEntries + 5) {
            store.add(CrashDiagnostic(kind: .cpu, appVersion: "v", at: TimeInterval(index), terminationReason: String(repeating: "x", count: 5000), frames: []))
        }
        let kept = CrashDiagnosticStore(fileURL: url).entries()
        #expect(kept.count == CrashDiagnosticStore.maximumEntries)
        #expect(kept.last?.at == TimeInterval(CrashDiagnosticStore.maximumEntries + 4))
        #expect((try Data(contentsOf: url)).count <= CrashDiagnosticStore.maximumBytes)
    }
}

@Suite("CrashDiagnosticsFixes")
struct CrashDiagnosticsFixesTests {
    @Test("a report saved before its folder exists is kept")
    func createsFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fresh-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CrashDiagnosticStore(fileURL: folder.appendingPathComponent("nested/crash.json"))
        store.add(CrashDiagnostic(kind: .crash, appVersion: "57", at: 5, frames: []))
        #expect(store.entries().count == 1)
    }

    @Test("each entry is shown with the offset that applied at its own time")
    func offsetPerEntry() {
        let summer = CrashDiagnostic(kind: .crash, appVersion: "1", at: 1_750_000_000, frames: [])
        let winter = CrashDiagnostic(kind: .crash, appVersion: "1", at: 1_764_000_000, frames: [])
        let lines = CrashDiagnosticsText.lines([summer, winter], utcOffsetAt: { $0 < 1_760_000_000 ? 10_800 : 7_200 })
        #expect(lines[0].hasPrefix("2025-06-15 18:06:40"))
        #expect(lines[1].hasPrefix("2025-11-24 18:00:00"))
    }
}

@Suite("CallStackFrames")
struct CallStackFramesTests {
    private let tree = """
    {"callStacks":[
      {"threadAttributed":false,"callStackRootFrames":[{"binaryName":"Other","offsetIntoBinaryTextSegment":1,"subFrames":[]}]},
      {"threadAttributed":true,"callStackRootFrames":[{"binaryName":"dyld","offsetIntoBinaryTextSegment":10,"subFrames":[
        {"binaryName":"Ozen","offsetIntoBinaryTextSegment":255,"subFrames":[
          {"binaryName":"libsystem_kernel.dylib","offsetIntoBinaryTextSegment":68,"subFrames":[]}]}]}]}
    ]}
    """

    @Test("the crashing thread's frames come out innermost first, as name and offset")
    func innermostFirst() {
        let frames = CallStackFrames.top(fromJSON: Data(tree.utf8))
        #expect(frames == ["libsystem_kernel.dylib +0x44", "Ozen +0xff", "dyld +0xa"])
    }

    @Test("text that is not a call stack gives no frames")
    func garbage() {
        #expect(CallStackFrames.top(fromJSON: Data("nope".utf8)) == [])
    }
}

@Suite("CallStackFramesDocumented")
struct CallStackFramesDocumentedTests {
    private let wrapped = """
    {"callStackTree":{"callStackPerThread":true,"callStacks":[
      {"threadAttributed":true,"callStackRootFrames":[{"binaryName":"dyld","offsetIntoBinaryTextSegment":1,"subFrames":[
        {"binaryName":"A","offsetIntoBinaryTextSegment":2,"subFrames":[
          {"binaryName":"B","offsetIntoBinaryTextSegment":3,"subFrames":[
            {"binaryName":"C","offsetIntoBinaryTextSegment":4,"subFrames":[
              {"binaryName":"D","offsetIntoBinaryTextSegment":5,"subFrames":[
                {"binaryName":"E","offsetIntoBinaryTextSegment":6,"subFrames":[
                  {"binaryName":"Fault","offsetIntoBinaryTextSegment":7,"subFrames":[]}]}]}]}]}]}]}]}
    ]}}
    """

    @Test("the documented callStackTree wrapper is read, and the limit keeps the faulting frame and its callers")
    func wrapperKeepsCrashSite() {
        let frames = CallStackFrames.top(fromJSON: Data(wrapped.utf8))
        #expect(frames == ["Fault +0x7", "E +0x6", "D +0x5", "C +0x4", "B +0x3"])
    }

    @Test("in a sampled tree the busiest branch is followed, not the first")
    func busiestBranch() {
        let json = """
        {"callStackTree":{"callStacks":[{"threadAttributed":true,"callStackRootFrames":[{"binaryName":"root","offsetIntoBinaryTextSegment":0,"sampleCount":10,"subFrames":[
          {"binaryName":"light","offsetIntoBinaryTextSegment":1,"sampleCount":1,"subFrames":[]},
          {"binaryName":"heavy","offsetIntoBinaryTextSegment":2,"sampleCount":9,"subFrames":[]}]}]}]}}
        """
        #expect(CallStackFrames.top(fromJSON: Data(json.utf8)) == ["heavy +0x2", "root +0x0"])
    }
}
