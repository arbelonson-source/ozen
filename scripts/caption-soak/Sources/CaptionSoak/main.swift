// A soak of the shared caption pipeline: `swift run -c release
// --package-path scripts/caption-soak CaptionSoak --minutes 120`.
// A manual tool, not part of CI; see docs/caption-soak.md.
import CHeap
import Foundation
#if canImport(Glibc)
import Glibc
#endif
import OzenKit

func argumentError(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + " See docs/caption-soak.md.\n").utf8))
    exit(2)
}

func parseArguments() -> (values: [String: String], flags: Set<String>) {
    let valueOptions: Set<String> = ["--minutes", "--every", "--phase", "--conversation", "--idle-after-stop"]
    let flagOptions: Set<String> = [
        "--check-final-save", "--cleanup", "--clear-between-conversations", "--fixed-engine", "--check-shutdown", "--help",
    ]
    var arguments = CommandLine.arguments.dropFirst()
    var values: [String: String] = [:]
    var flags: Set<String> = []
    while let argument = arguments.popFirst() {
        if flagOptions.contains(argument) {
            flags.insert(argument)
        } else if valueOptions.contains(argument) {
            guard let value = arguments.first, !value.hasPrefix("--") else {
                argumentError("\(argument) expects an integer.")
            }
            values[argument] = arguments.removeFirst()
        } else {
            argumentError("Unknown option \(argument).")
        }
    }
    return (values, flags)
}

func option(_ name: String, _ rawValue: String?, _ fallback: Int, minimum: Int = 1, maximum: Int) -> Int {
    guard let rawValue else { return fallback }
    guard let value = Int(rawValue), value >= minimum else {
        argumentError("\(name) expects an integer of at least \(minimum).")
    }
    guard value <= maximum else {
        argumentError("\(name) cannot exceed \(maximum).")
    }
    return value
}

func say(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

func nextSampleMinute(after minute: Int, duration: Int, interval: Int) -> Int {
    minute + min(interval, duration - minute)
}

func shutdownIsClean(openings: [Int], liveStreams: Int) -> Bool {
    guard let initial = openings.first else { return false }
    return liveStreams == 0 && openings.allSatisfy { $0 == initial }
}

func processStatus() -> [String: Int] {
    guard let text = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8) else { return [:] }
    var fields: [String: Int] = [:]
    for line in text.split(separator: "\n") {
        let parts = line.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let value = parts[1].split(whereSeparator: \.isWhitespace).first.flatMap({ Int($0) })
        else { continue }
        fields[String(parts[0])] = value
    }
    return fields
}

func memoryMB(_ kilobytes: Int?) -> String {
    kilobytes.map { String(format: "%.1f", Double($0) / 1_024) } ?? ""
}

func openFiles() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/fd").count) ?? -1 }

func threadNames() -> String {
    let tasks = (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task")) ?? []
    var counts: [String: Int] = [:]
    for task in tasks {
        let name = (try? String(contentsOfFile: "/proc/self/task/\(task)/comm", encoding: .utf8)) ?? "?"
        counts[name.trimmingCharacters(in: .whitespacesAndNewlines), default: 0] += 1
    }
    return counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
}

func cpuSeconds() -> Double {
    var use = rusage()
    getrusage(__rusage_who_t(RUSAGE_SELF.rawValue), &use)
    return Double(use.ru_utime.tv_sec + use.ru_stime.tv_sec) + Double(use.ru_utime.tv_usec + use.ru_stime.tv_usec) / 1_000_000
}

@MainActor
final class Soak {
    let microphone = SoakMicrophone()
    let network = SoakNetwork()
    let services = Services()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-caption-soak-\(UUID())")
    let store: TranscriptHistoryStore
    let writer: TranscriptHistoryWriter
    let journal: SessionJournal
    let pipeline: CaptionPipeline
    var announcer = CaptionAnnouncer()
    var settings = AppSettings.default
    var conversation = UUID()
    var conversationStart = Date().timeIntervalSince1970
    var offset = 0
    var conversations = 1
    var spoken = 0
    var keywordHits = 0
    var soundAlerts = 0
    private(set) var saveRequests = 0
    var counts: [String: Int] = [:]
    var phases: [String: Int] = [:]

    init() {
        store = TranscriptHistoryStore(directoryURL: folder.appendingPathComponent("history"))
        writer = TranscriptHistoryWriter(store: store)
        journal = SessionJournal(fileURL: folder.appendingPathComponent("journal.log"))
        let services = services
        pipeline = CaptionPipeline(
            audio: microphone,
            engineFactory: { SoakEngine(kind: $0.engine, services: services) },
            embedder: PitchEmbedder(),
            soundDetector: SoakSoundDetector(),
            network: network
        )
        pipeline.cloudRecheckSeconds = 15
        pipeline.homeServerRecheckSeconds = 15
        pipeline.watched = true
        settings.homeServerAddress = "10.0.0.5"
        settings.keywordAlerts = [KeywordAlert(phrase: "רופא"), KeywordAlert(phrase: "doctor")]
        pipeline.onCaptionsChanged = { [weak self] in
            guard let self else { return }
            spoken += announcer.announcement(for: pipeline.segments, speakerName: { _ in nil }, isUncertain: { _ in false }) == nil ? 0 : 1
        }
        pipeline.onPhaseChange = { [weak self] phase in
            let name = String(String(describing: phase).prefix { $0 != "(" })
            self?.phases[name, default: 0] += 1
        }
        pipeline.onEvent = { [weak self] event in
            let line = event.description
            self?.journal.append(line, at: Date().timeIntervalSince1970)
            if line.contains("switching back") || line.contains("answers again, starting") { self?.did("switched back") }
        }
        pipeline.onKeywordHits = { [weak self] hits, _ in self?.keywordHits += hits.count }
        pipeline.onSoundAlert = { [weak self] _ in self?.soundAlerts += 1 }
    }

    func did(_ what: String) { counts[what, default: 0] += 1 }

    func save(ended: Bool) {
        let lines = Array(pipeline.segments.dropFirst(offset))
        guard let first = lines.first else { return }
        saveRequests += 1
        let names = pipeline.speakerNames()
        let id = conversation
        let start = max(conversationStart, first.startTimestamp)
        let engine = (pipeline.activeSettings ?? settings).engine
        let end = ended ? Date().timeIntervalSince1970 : nil
        let record: @Sendable () -> TranscriptSessionRecord = {
            TranscriptSessionRecord.make(from: lines, speakerName: { names($0) }, id: id, startedAt: start, endedAt: end, engine: engine, modelVariant: nil, inputName: "iPhone Microphone", languageCode: "he")
        }
        if ended { writer.saveNow(record()) } else { writer.saveInBackground(making: record) }
    }

    func newConversation(clearTranscript: Bool) {
        save(ended: true)
        if clearTranscript { pipeline.clearTranscript() }
        offset = pipeline.segments.count
        conversation = UUID()
        conversationStart = Date().timeIntervalSince1970
        conversations += 1
        pipeline.startNewConversation()
    }

    func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    func phases(of length: Double) async throws {
        try Task.checkCancellation()
        let kinds: [TranscriptionEngineKind] = [.cloud, .homeServer, .whisperKit]
        var turn = 0
        await pipeline.start(settings: with(.cloud))
        while !Task.isCancelled {
            let kind = kinds[turn % kinds.count]
            let next = with(kind)
            if turn % 4 == 3 {
                pipeline.stop()
                save(ended: true)
                did("stop and start")
                try await Task.sleep(for: .seconds(2))
                await pipeline.start(settings: next)
            } else {
                did("restart")
                await pipeline.restart(settings: next)
            }
            try await Task.sleep(for: .seconds(length * 0.25))
            did("drop \(kind.rawValue)")
            if kind == .cloud { network.report(connected: false) }
            services.drop(kind)
            if kind == .whisperKit {
                try await Task.sleep(for: .seconds(3))
                services.restore(kind)
            }
            try await Task.sleep(for: .seconds(length * 0.3))
            services.restore(kind)
            if kind == .cloud { network.report(connected: true) }
            did("return")
            try await Task.sleep(for: .seconds(length * 0.2))
            switch turn % 5 {
            case 1:
                did("pause and resume")
                pipeline.pause()
                try await Task.sleep(for: .seconds(5))
                await pipeline.resume()
            case 2:
                did("phone call")
                pipeline.systemInterruptionChanged(active: true)
                try await Task.sleep(for: .seconds(5))
                pipeline.systemInterruptionChanged(active: false)
            case 3:
                did("sounds only")
                await pipeline.listenForSoundsOnly()
                try await Task.sleep(for: .seconds(10))
                await pipeline.start(settings: next)
            case 4:
                did("memory warning and microphone switch")
                pipeline.handleMemoryWarning()
                _ = pipeline.selectInput(uid: turn % 10 == 4 ? "usb" : "builtin")
            default:
                if let line = pipeline.segments.last(where: { $0.isCommitted && $0.speakerClusterID != nil }) {
                    did("name a speaker")
                    _ = pipeline.nameSpeaker(of: line, name: ["Dana", "Yossi", "Noa"][turn % 3])
                }
            }
            try await Task.sleep(for: .seconds(length * 0.25))
            turn += 1
        }
    }

    func with(_ kind: TranscriptionEngineKind) -> AppSettings {
        settings.engine = kind
        return settings
    }

    func autosaves(breakEvery: Double, clearTranscript: Bool, interval: Double = 20) async {
        var since = ContinuousClock.now
        while !Task.isCancelled {
            await wait(interval)
            guard !Task.isCancelled else { return }
            if ContinuousClock.now - since >= .seconds(breakEvery) {
                since = .now
                newConversation(clearTranscript: clearTranscript)
            } else {
                save(ended: false)
            }
        }
    }

    struct Sample {
        var rss, heap, threads, files, lines, saved: Int
        var text: String
    }

    func sample(_ minute: String, previousCPU: inout Double) -> Sample {
        writer.waitUntilIdle()
        let summaries = store.listSummaries()
        _ = store.search("doctor")
        _ = store.load(id: conversation)
        _ = journal.entries()
        let saved = summaries.reduce(0) { $0 + $1.segmentCount }
        let history = folder.appendingPathComponent("history")
        let bytes = (try? FileManager.default.contentsOfDirectory(at: history, includingPropertiesForKeys: [.fileSizeKey]))?
            .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) } ?? 0
        let cpu = cpuSeconds()
        let status = processStatus()
        let allocation = ozen_heap_snapshot()
        let heap = allocation.live_bytes >= 0 ? allocation.live_bytes / 1_024 : nil
        let freeArena = allocation.free_arena_bytes >= 0 ? allocation.free_arena_bytes / 1_024 : nil
        let rss = status["VmRSS"], threads = status["Threads"] ?? -1, files = openFiles()
        let lines = pipeline.segments.count
        let totals = services.totals
        let text = [
            minute, memoryMB(rss), memoryMB(heap), "\(threads)", "\(files)",
            String(format: "%.0f", cpu - previousCPU), "\(lines)", "\(saved)", "\(summaries.count)", "\(bytes / 1_024)",
            "\(services.enginesAlive)", "\(totals.openStreams)", "\(pipeline.speakerClusters.count)", "\(pipeline.eventLog.events.count)",
            "\(totals.generatedFinals)", "\(totals.engineChanges)",
            memoryMB(status["RssAnon"]), memoryMB(status["RssFile"]), memoryMB(status["RssShmem"]), "\(totals.peakStreams)", memoryMB(freeArena),
        ].joined(separator: ",")
        previousCPU = cpu
        return Sample(rss: rss ?? -1, heap: heap ?? -1, threads: threads, files: files, lines: lines, saved: saved, text: text)
    }

    func note() {
        say("  threads: \(threadNames())")
        say("  done: \(counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
        say("  phases: \(phases.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
        say("  engines built \(services.built), streams opened \(services.streamsOpened), captures \(microphone.captures), keyword hits \(keywordHits), sound alerts \(soundAlerts), announcements \(spoken), covering \(pipeline.isCoveringForCloud), phase \(String(describing: pipeline.phase).prefix(60))")
    }
}

@MainActor
func checkRepeatedCleanup() async -> Bool {
    let soak = Soak()
    defer { try? FileManager.default.removeItem(at: soak.folder) }
    var openFilesAfterStop: [Int] = []
    var clean = true
    for session in 1...2 {
        await soak.pipeline.start(settings: soak.with(.cloud))
        await soak.wait(5)
        say("session \(session) running: \(soak.services.streamsOpen) streams, \(openFiles()) open files")
        clean = clean && soak.services.streamsOpen == 1

        soak.pipeline.stop()
        soak.save(ended: true)
        soak.pipeline.clearTranscript()
        soak.pipeline.startNewConversation()
        await soak.wait(2)
        let files = openFiles()
        openFilesAfterStop.append(files)
        say("session \(session) stopped: \(soak.services.streamsOpen) streams, \(files) open files")
        clean = clean && soak.services.streamsOpen == 0 && soak.pipeline.phase == .idle && files >= 0
    }
    return clean && openFilesAfterStop[1] <= openFilesAfterStop[0]
}

@MainActor
func checkFinalSave() async -> Bool {
    let soak = Soak()
    defer { try? FileManager.default.removeItem(at: soak.folder) }
    await soak.pipeline.start(settings: soak.with(.whisperKit))
    await soak.wait(5)

    let saver = Task { await soak.autosaves(breakEvery: 60, clearTranscript: false, interval: 2) }
    await soak.wait(1.5)
    saver.cancel()
    await saver.value
    let requestsAfterCancel = soak.saveRequests

    soak.pipeline.stop()
    let remainingLines = soak.pipeline.segments.count
    soak.save(ended: true)
    soak.writer.waitUntilIdle()
    let saved = soak.store.listSummaries()
    say("save requests after cancellation: \(requestsAfterCancel), after final save: \(soak.saveRequests)")
    say("saved conversations: \(saved.count), remaining lines: \(remainingLines), saved lines: \(saved.first?.segmentCount ?? 0)")
    return requestsAfterCancel == 0 && soak.saveRequests == 1 && remainingLines > 0 &&
        saved.count == 1 && saved.first?.id == soak.conversation &&
        saved.first?.segmentCount == remainingLines && saved.first?.endedAt != nil
}

let arguments = parseArguments()
if arguments.flags.contains("--help") {
    say("""
    CaptionSoak measures the Swift caption pipeline on Linux.

    Timed mode:
      --minutes N                      Run duration in minutes (default 120).
      --every N                        Sample interval in minutes (default 10).
      --phase N                        Seconds per engine phase (default 180).
      --conversation N                 Minutes between conversations (default 30).
      --clear-between-conversations    Clear the displayed transcript after saving.
      --fixed-engine                   Keep the simulated phone engine running.
      --idle-after-stop N              Sample again after N seconds idle.
      --check-shutdown                 Fail if a stream opens after cancellation or stays open.

    Short checks:
      --cleanup                        Start and stop the same pipeline twice.
      --check-final-save               Verify one final save after cancelling autosave.
      --help                           Show these options and exit.

    Examples:
      CaptionSoak --minutes 1 --every 1 --check-shutdown
      CaptionSoak --cleanup
      CaptionSoak --check-final-save
    """)
    exit(0)
}
if arguments.flags.contains("--cleanup"), arguments.flags.contains("--check-final-save") {
    argumentError("--cleanup and --check-final-save cannot be used together.")
}
// Keep every time option within the signed nanosecond range of a clock interval.
let maxSeconds = Int.max / 1_000_000_000
let maxMinutes = maxSeconds / 60
let minutes = option("--minutes", arguments.values["--minutes"], 120, maximum: maxMinutes)
let every = option("--every", arguments.values["--every"], 10, maximum: maxMinutes)
let phaseSeconds = option("--phase", arguments.values["--phase"], 180, maximum: maxSeconds)
let breakMinutes = option("--conversation", arguments.values["--conversation"], 30, maximum: maxMinutes)
let idleSeconds = option("--idle-after-stop", arguments.values["--idle-after-stop"], 0, minimum: 0, maximum: maxSeconds)

if arguments.flags.contains("--check-final-save") {
    exit(await checkFinalSave() ? 0 : 1)
}
if arguments.flags.contains("--cleanup") {
    exit(await checkRepeatedCleanup() ? 0 : 1)
}
let clearTranscript = arguments.flags.contains("--clear-between-conversations")
let fixedEngine = arguments.flags.contains("--fixed-engine")

let soak = Soak()
let engines = fixedEngine ? "one phone engine" : "a new engine every \(phaseSeconds) s"
say("caption soak: \(minutes) min, a sample every \(every) min, \(engines), a new conversation every \(breakMinutes) min")
say("minute,rssMB,heapMB,threads,openFiles,cpuSeconds,linesHeld,linesSaved,conversations,historyKB,enginesAlive,streamsOpen,speakers,events,generatedFinals,engineChanges,rssAnonMB,rssFileMB,rssSharedMB,peakStreams,freeArenaMB")
var cpu = 0.0
var samples = [soak.sample("0", previousCPU: &cpu)]
say(samples[0].text)
let driver = Task {
    if fixedEngine {
        await soak.pipeline.start(settings: soak.with(.whisperKit))
    } else {
        try? await soak.phases(of: Double(phaseSeconds))
    }
}
let saver = Task { await soak.autosaves(breakEvery: Double(breakMinutes * 60), clearTranscript: clearTranscript) }
let started = ContinuousClock.now
var minute = 0
while minute < minutes {
    minute = nextSampleMinute(after: minute, duration: minutes, interval: every)
    try? await Task.sleep(until: started + .seconds(Double(minute) * 60), clock: .continuous)
    samples.append(soak.sample("\(minute)", previousCPU: &cpu))
    say(samples.last!.text)
    soak.note()
}
let beforeCancel = soak.services.streamsOpened
say("before cancelling the driver: \(beforeCancel) streams opened")
driver.cancel()
saver.cancel()
await driver.value
await saver.value
let beforeStop = soak.services.streamsOpened
say("after awaiting cancelled tasks, before stop: \(beforeStop) streams opened")
soak.pipeline.stop()
let afterStop = soak.services.streamsOpened
say("immediately after stop: \(afterStop) streams opened")
soak.save(ended: true)
await soak.wait(5)
soak.pipeline.clearTranscript()
soak.pipeline.startNewConversation()
if idleSeconds > 0 {
    say("immediately after stop and clearing the screen:")
    say(soak.sample("clear", previousCPU: &cpu).text)
    await soak.wait(Double(idleSeconds))
    say("after \(idleSeconds) s idle:")
    say(soak.sample("idle", previousCPU: &cpu).text)
    say("after idle: \(soak.services.streamsOpened) streams opened")
} else {
    await soak.wait(5)
    say("after stop and clearing the screen:")
    say(soak.sample("end", previousCPU: &cpu).text)
}
soak.note()
if samples.count > 2 {
    let base = samples[1], last = samples.last!
    say("from the first sample to the last: RSS \((last.rss - base.rss) / 1_024) MB, heap \((last.heap - base.heap) / 1_024) MB for \(last.lines - base.lines) more lines, threads \(last.threads - base.threads), open files \(last.files - base.files)")
}
try? FileManager.default.removeItem(at: soak.folder)
let openings = [beforeCancel, beforeStop, afterStop, soak.services.streamsOpened]
if arguments.flags.contains("--check-shutdown"), !shutdownIsClean(openings: openings, liveStreams: soak.services.streamsOpen) {
    say("shutdown check failed: stream openings \(openings), live streams \(soak.services.streamsOpen)")
    exit(1)
}
exit(0)
