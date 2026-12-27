import Foundation

/// One inferred (or enrolled) speaker. `name` is nil until either the user
/// enrolls a real profile ahead of time or tags this cluster after the fact
/// — until then the UI shows "dover N" ("speaker N"), N being `number`.
public struct SpeakerCluster: Sendable, Equatable, Identifiable {
    public let id: Int
    public var centroid: [Float]
    public var sampleCount: Int
    public var name: String?
    /// Which unnamed voice of its conversation this is, from 1. Not the id:
    /// ids never repeat, and enrolled people take ids too, so numbering by
    /// id had the first stranger of the day show up as speaker 3, and a
    /// week of listening reach speaker 140.
    public var number: Int = 0
}

/// Online, embedding-agnostic speaker clustering: nearest-centroid
/// assignment by cosine similarity, opening a new cluster when nothing is
/// close enough. Deliberately decoupled from *how* an embedding is produced
/// (see `SpeakerEmbedder` in OzenPlatform for the v1 MFCC-based embedder) so
/// the clustering logic itself — the part with actual room for bugs — can
/// be verified with synthetic vectors and no audio pipeline at all.
public struct EmbeddingClusterer: Sendable {
    public private(set) var clusters: [SpeakerCluster] = []
    public var similarityThreshold: Float
    /// How far below the threshold a window has to score, against every
    /// voice heard so far, before it opens a new speaker at once. Between the
    /// threshold and this margin the window is doubtful: a short window of
    /// one steady voice in a noisy or quiet room scores there all the time,
    /// and used to open a "new speaker" every time it did (twelve of them
    /// from one person). A doubtful window is held, counted with the nearest
    /// voice, and only opens a speaker if the very next window agrees with it.
    /// At 0.25, a voice close to the phone still scored under it often
    /// enough to open speakers who weren't there; at 0.40, across 36 recorded
    /// conversations, a speaker more than the truth fell from 1.7 to 1.4 per
    /// conversation up close and from 0.34 to 0.12 across a room, with
    /// labels right at least as often.
    public var newSpeakerMargin: Float = 0.40
    /// The same, when the nearest voice is a known person. A doubtful window
    /// counted with them shows their name, not just a number: at 0.40 here
    /// too, in 600 simulated families (four people enrolled, two guests, 60
    /// lines each), a guest's line carried a family name 24.9% of the time
    /// instead of 22.9%.
    public var namedSpeakerMargin: Float = 0.25
    /// A doubtful window waiting for the next one to agree with it.
    private var doubtful: [Float]?
    /// Whether the last `assign` counted its window with the nearest voice
    /// only as a doubtful guess (no voice matched it well, and it was not
    /// clearly a new one). The pipeline uses it to start looking for a
    /// change of speaker at that window.
    public private(set) var lastWindowDoubtful = false
    /// Whether the last `assign` opened a speaker because two doubtful
    /// windows in a row agreed, not because one window matched nobody at
    /// all (a cough or a door can do that alone).
    public private(set) var lastWindowOpenedByPair = false
    public private(set) var lastWindowOpened = false
    private var nextID = 0
    /// Numbers currently shown as "Speaker N" somewhere on screen (active or
    /// retired, since a retired cluster's past lines keep their label). A
    /// plain always-increasing counter reached "Speaker 140" on a TV that
    /// never gave the 90 minutes of silence a new conversation needs, since
    /// `activeUnnamedLimit`/`retiredLimit` cap how many voices are *kept*
    /// but not how high the counter climbed. The lowest free number is
    /// reused instead, once its old line ages out of `retired` for good.
    private var usedNumbers: Set<Int> = []
    /// Unnamed voices from conversations that have ended. New speech is no
    /// longer matched against them, but lines still on screen keep their
    /// labels.
    private var retired: [SpeakerCluster] = []
    static let retiredLimit = 200
    /// The numbers of the unnamed voices that dropped out of `retired`,
    /// without their voice prints, for as long as a line can show them.
    /// Without it a day of television took the labels off the morning's
    /// lines, and naming one person saved the conversations of days before
    /// again with "Unknown speaker" on every line of the others.
    private var forgottenNumbers: [Int: Int] = [:]
    /// The first id opened in this conversation: a voice from an earlier one
    /// has a number of that conversation, not one of `usedNumbers`.
    private var firstIDOfConversation = 0
    /// Unnamed voices listened for at once. A conversation only ends after
    /// a quiet stretch, and a television never gives one: every voice it
    /// played stayed a speaker for good, and a new person in the room could
    /// be matched to a presenter from hours before. Past this, the voice
    /// heard longest ago is retired the way an ended conversation's are.
    static let activeUnnamedLimit = 12
    /// When each voice was last given a window, in windows since launch.
    private var lastHeard: [Int: Int] = [:]
    private var windowsHeard = 0

    public init(similarityThreshold: Float = 0.75) {
        self.similarityThreshold = similarityThreshold
    }

    /// Assigns an embedding to the best matching cluster (updating its
    /// running centroid), or opens a new cluster if nothing is close
    /// enough. Returns the cluster id.
    @discardableResult
    public mutating func assign(embedding: [Float]) -> Int {
        lastWindowDoubtful = false
        lastWindowOpenedByPair = false
        lastWindowOpened = false
        let id = match(embedding: Self.direction(of: embedding))
        windowsHeard += 1
        lastHeard[id] = windowsHeard
        retireOldestIfCrowded(keeping: id)
        return id
    }

    private mutating func retireOldestIfCrowded(keeping kept: Int) {
        let unnamed = clusters.filter { $0.name == nil }
        guard unnamed.count > Self.activeUnnamedLimit,
              let oldest = unnamed.filter({ $0.id != kept }).min(by: { lastHeard[$0.id, default: 0] < lastHeard[$1.id, default: 0] })
        else { return }
        clusters.removeAll { $0.id == oldest.id }
        lastHeard[oldest.id] = nil
        retired.append(oldest)
        let evicted = Set(forgetOldestRetired().map(\.number))
        if !evicted.isEmpty {
            // Free a number only once nothing shows it: a voice from an
            // earlier conversation ageing out shares its number with one
            // numbered from 1 again since, maybe still talking.
            let shown = Set((clusters + retired).filter { $0.name == nil }.map(\.number))
            usedNumbers.subtract(evicted.subtracting(shown))
        }
    }

    /// Drops the voices past `retiredLimit`, keeping only their numbers.
    private mutating func forgetOldestRetired() -> [SpeakerCluster] {
        let dropped = Array(retired.prefix(max(0, retired.count - Self.retiredLimit)))
        retired.removeFirst(dropped.count)
        for cluster in dropped { forgottenNumbers[cluster.id] = cluster.number }
        return dropped
    }

    private mutating func match(embedding: [Float]) -> Int {
        // A voice print of a different length (a profile saved by an older
        // build's embedder) can't be averaged into this one, whatever the
        // threshold says.
        guard let (bestIndex, bestSimilarity) = bestMatch(for: embedding),
              clusters[bestIndex].centroid.count == embedding.count
        else {
            doubtful = nil
            return openCluster(with: embedding, name: nil)
        }
        if bestSimilarity >= similarityThreshold {
            doubtful = nil
            updateCentroid(at: bestIndex, with: embedding)
            return clusters[bestIndex].id
        }
        // Clearly nobody heard so far.
        let margin = clusters[bestIndex].name == nil ? newSpeakerMargin : namedSpeakerMargin
        if bestSimilarity < similarityThreshold - margin {
            doubtful = nil
            return openCluster(with: embedding, name: nil)
        }
        // Doubtful. If the window before it was doubtful in the same way, that
        // is two windows of a voice that isn't any of these: a new speaker.
        if let held = doubtful,
           held.count == embedding.count,
           cosineSimilarity(held, embedding) >= similarityThreshold {
            doubtful = nil
            lastWindowOpenedByPair = true
            let merged = zip(held, embedding).map { ($0 + $1) / 2 }
            return openCluster(with: merged, name: nil, sampleCount: 2)
        }
        // Otherwise it is most likely the nearest voice on a bad window. It
        // is left out of that voice's average so it can't drag it away.
        doubtful = embedding
        lastWindowDoubtful = true
        return clusters[bestIndex].id
    }

    /// Seeds a cluster with a known name from a reference embedding
    /// recorded during enrollment, before any live audio has arrived for
    /// that person. When that person was already heard as an unnamed
    /// speaker, that cluster is named instead of a second one opened.
    ///
    /// The reference counts as several samples: it was recorded on purpose,
    /// close to the microphone, in a quiet moment, while live windows carry
    /// room noise and cross-talk. Counting it as one would let the very
    /// first live window move the profile halfway.
    @discardableResult
    public mutating func enroll(name: String, embedding: [Float], weight: Int = EmbeddingClusterer.enrollmentWeight) -> Int {
        let direction = Self.direction(of: embedding)
        let count = max(1, weight)
        guard let index = liveUnnamedIndex(closestTo: direction) else {
            return openCluster(with: direction, name: name, sampleCount: count)
        }
        let had = Float(clusters[index].sampleCount)
        let blended = zip(clusters[index].centroid, direction).map { ($0 * had + $1 * Float(count)) / (had + Float(count)) }
        usedNumbers.remove(clusters[index].number)
        clusters[index].centroid = blended
        clusters[index].sampleCount += count
        clusters[index].name = name
        clusters[index].number = 0
        return clusters[index].id
    }

    private func liveUnnamedIndex(closestTo direction: [Float]) -> Int? {
        var matches: [(index: Int, similarity: Float)] = []
        for (index, cluster) in clusters.enumerated() where cluster.name == nil && cluster.centroid.count == direction.count {
            let similarity = cosineSimilarity(cluster.centroid, direction)
            if similarity >= similarityThreshold { matches.append((index, similarity)) }
        }
        guard let top = matches.map(\.similarity).max() else { return nil }
        let best = matches
            .filter { top - $0.similarity <= 0.01 }
            .max {
                let (a, b) = (lastHeard[clusters[$0.index].id, default: 0], lastHeard[clusters[$1.index].id, default: 0])
                return a != b ? a < b : $0.similarity < $1.similarity
            }
        return best?.index
    }

    /// A named cluster seeded from one line's own voice, never merged into
    /// a voice heard before: the line was just said to be somebody else.
    mutating func enrollWithoutMerging(name: String, embedding: [Float]) -> Int {
        openCluster(with: Self.direction(of: embedding), name: name, sampleCount: 1)
    }

    /// A voice print scaled to length 1. Cosine similarity ignores length,
    /// but the running average doesn't: the length varied from 16 to 29
    /// within one recorded conversation, and the longest prints pulled a
    /// voice toward themselves.
    static func direction(of embedding: [Float]) -> [Float] {
        let length = embedding.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard length > 0, length.isFinite else { return embedding }
        return embedding.map { $0 / length }
    }

    public static let enrollmentWeight = 6

    /// Tags an existing (already-inferred) cluster with a name after the
    /// fact — the "who is this?" flow on a transcript segment. Its number is
    /// free for the next stranger, as after `enroll`: left taken, the next
    /// one was Speaker 2 with no Speaker 1 anywhere.
    public mutating func nameCluster(id: Int, name: String) {
        if let index = clusters.firstIndex(where: { $0.id == id }) {
            if clusters[index].name == nil { usedNumbers.remove(clusters[index].number) }
            clusters[index].name = name
            clusters[index].number = 0
        } else if let index = retired.firstIndex(where: { $0.id == id }) {
            // Someone named from an earlier conversation's line is a known
            // voice now, and is listened for again.
            var cluster = retired.remove(at: index)
            if cluster.id >= firstIDOfConversation { usedNumbers.remove(cluster.number) }
            cluster.name = name
            cluster.number = 0
            clusters.append(cluster)
        }
    }

    /// A conversation ended (a long quiet stretch, or the screen cleared):
    /// the unnamed voices of the next one are numbered from 1 again, and
    /// aren't matched against the last one's. Named voices carry on.
    public mutating func startNewConversation() {
        doubtful = nil
        let ended = clusters.filter { $0.name == nil }
        retired.append(contentsOf: ended)
        _ = forgetOldestRetired()
        clusters.removeAll { $0.name == nil }
        for cluster in ended { lastHeard[cluster.id] = nil }
        usedNumbers.removeAll()
        firstIDOfConversation = nextID
    }

    /// The screen was cleared: no line is left to show the number of a
    /// voice that is no longer kept.
    public mutating func linesCleared() {
        forgottenNumbers = [:]
    }

    /// Exactly what the caption rows and the saved history show, in
    /// whichever language the app is in.
    public static var unknownSpeakerName: String { tr("דובר לא ידוע", "Unknown speaker") }

    public static func genericName(number: Int) -> String {
        tr("דובר %1", "Speaker %1", args: ["\(number)"])
    }

    public func displayName(forClusterID id: Int?) -> String {
        guard let id else { return Self.unknownSpeakerName }
        guard let cluster = clusters.first(where: { $0.id == id }) ?? retired.last(where: { $0.id == id }) else {
            return forgottenNumbers[id].map(Self.genericName) ?? Self.unknownSpeakerName
        }
        return cluster.name ?? Self.genericName(number: cluster.number)
    }

    /// `displayName(forClusterID:)` as every voice is named at this moment,
    /// to be read on another thread while voices are named and heard here.
    public func displayNames() -> @Sendable (Int?) -> String {
        var generic: [Int: String] = [:]
        var names: [Int: String] = [:]
        func label(number: Int) -> String {
            if let known = generic[number] { return known }
            let name = Self.genericName(number: number)
            generic[number] = name
            return name
        }
        func label(_ cluster: SpeakerCluster) -> String {
            cluster.name ?? label(number: cluster.number)
        }
        for (id, number) in forgottenNumbers { names[id] = label(number: number) }
        for cluster in retired { names[cluster.id] = label(cluster) }
        for cluster in clusters.reversed() { names[cluster.id] = label(cluster) }
        let unknown = Self.unknownSpeakerName
        let fixed = names
        return { id in id.flatMap { fixed[$0] } ?? unknown }
    }

    /// A saved profile was renamed: every cluster showing the old name
    /// shows the new one from now on.
    public mutating func renameClusters(named oldName: String, to newName: String) {
        for index in clusters.indices where clusters[index].name == oldName {
            clusters[index].name = newName
        }
    }

    /// A saved profile was deleted: clusters labeled with its name go back
    /// to a generic label instead of naming someone who was removed.
    /// One voice stops being a known person, whatever it was called: a
    /// saved voice print deleted while another under the same name stays.
    public mutating func forgetName(ofCluster id: Int) {
        guard let index = clusters.firstIndex(where: { $0.id == id }), clusters[index].name != nil else { return }
        clusters[index].name = nil
        clusters[index].number = assignNumber()
    }

    public mutating func forgetName(_ name: String) {
        for index in clusters.indices where clusters[index].name == name {
            clusters[index].name = nil
            clusters[index].number = assignNumber()
        }
    }

    private func bestMatch(for embedding: [Float]) -> (index: Int, similarity: Float)? {
        guard !clusters.isEmpty else { return nil }
        var bestIndex = 0
        var bestSimilarity = cosineSimilarity(embedding, clusters[0].centroid)
        for index in clusters.indices.dropFirst() {
            let similarity = cosineSimilarity(embedding, clusters[index].centroid)
            if similarity > bestSimilarity {
                bestSimilarity = similarity
                bestIndex = index
            }
        }
        return (bestIndex, bestSimilarity)
    }

    private mutating func openCluster(with embedding: [Float], name: String?, sampleCount: Int = 1) -> Int {
        let id = nextID
        nextID += 1
        lastWindowOpened = true
        var cluster = SpeakerCluster(id: id, centroid: embedding, sampleCount: sampleCount, name: name)
        if name == nil {
            cluster.number = assignNumber()
        }
        clusters.append(cluster)
        return id
    }

    /// The lowest positive "Speaker N" number not already shown on screen.
    private mutating func assignNumber() -> Int {
        var candidate = 1
        while usedNumbers.contains(candidate) { candidate += 1 }
        usedNumbers.insert(candidate)
        return candidate
    }

    private mutating func updateCentroid(at index: Int, with embedding: [Float]) {
        let count = Float(clusters[index].sampleCount)
        var centroid = clusters[index].centroid
        for i in centroid.indices {
            centroid[i] = (centroid[i] * count + embedding[i]) / (count + 1)
        }
        clusters[index].centroid = centroid
        clusters[index].sampleCount += 1
    }
}

/// Cosine similarity in [-1, 1]; 0 for mismatched/empty vectors so callers
/// never need to special-case a NaN.
public func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
    guard a.count == b.count, !a.isEmpty else { return 0 }
    var dot: Float = 0
    var normA: Float = 0
    var normB: Float = 0
    for i in a.indices {
        dot += a[i] * b[i]
        normA += a[i] * a[i]
        normB += b[i] * b[i]
    }
    guard normA > 0, normB > 0 else { return 0 }
    return dot / (normA.squareRoot() * normB.squareRoot())
}
