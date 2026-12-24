import Foundation
import Testing
@testable import OzenKit

@Suite("EmbeddingClusterer")
struct EmbeddingClustererTests {

    @Test("the very first embedding opens a new, unnamed cluster")
    func firstEmbeddingOpensCluster() {
        var clusterer = EmbeddingClusterer()
        let id = clusterer.assign(embedding: [1, 0, 0])
        #expect(id == 0)
        #expect(clusterer.clusters.count == 1)
        #expect(clusterer.displayName(forClusterID: id) == "דובר 1")
    }

    @Test("near-identical embeddings join the same cluster instead of opening a new one")
    func similarEmbeddingsMerge() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.9)
        let first = clusterer.assign(embedding: [1, 0, 0])
        let second = clusterer.assign(embedding: [0.98, 0.02, 0])
        #expect(first == second)
        #expect(clusterer.clusters.count == 1)
    }

    @Test("clearly different embeddings open separate clusters")
    func dissimilarEmbeddingsSplit() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.9)
        let a = clusterer.assign(embedding: [1, 0, 0])
        let b = clusterer.assign(embedding: [0, 1, 0])
        #expect(a != b)
        #expect(clusterer.clusters.count == 2)
    }

    @Test("enrolling a name seeds a cluster that later matching audio lands in")
    func enrollmentNamesFutureMatches() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.9)
        let grandmaID = clusterer.enroll(name: "סבתא", embedding: [1, 0, 0])
        let laterMatch = clusterer.assign(embedding: [0.99, 0.01, 0])

        #expect(laterMatch == grandmaID)
        #expect(clusterer.displayName(forClusterID: laterMatch) == "סבתא")
    }

    @Test("naming an already-inferred cluster after the fact updates its display name")
    func tagAfterTheFact() {
        var clusterer = EmbeddingClusterer()
        let id = clusterer.assign(embedding: [1, 0, 0])
        #expect(clusterer.displayName(forClusterID: id) == "דובר 1")

        clusterer.nameCluster(id: id, name: "דנה")
        #expect(clusterer.displayName(forClusterID: id) == "דנה")
    }

    @Test("an unknown or nil cluster id reports as an unknown speaker rather than crashing")
    func unknownClusterIsSafe() {
        let clusterer = EmbeddingClusterer()
        #expect(clusterer.displayName(forClusterID: nil) == EmbeddingClusterer.unknownSpeakerName)
        #expect(clusterer.displayName(forClusterID: 99) == EmbeddingClusterer.unknownSpeakerName)
    }

    @Test("cosine similarity of a vector with itself is 1")
    func cosineSimilaritySelf() {
        let v: [Float] = [3, 4, 0]
        #expect(abs(cosineSimilarity(v, v) - 1.0) < 0.0001)
    }

    @Test("cosine similarity of orthogonal vectors is 0")
    func cosineSimilarityOrthogonal() {
        #expect(cosineSimilarity([1, 0], [0, 1]) == 0)
    }

    @Test("cosine similarity of mismatched-length or empty vectors is 0, not a crash")
    func cosineSimilarityMismatchedIsSafe() {
        #expect(cosineSimilarity([1, 0], [1, 0, 0]) == 0)
        #expect(cosineSimilarity([], []) == 0)
    }

    @Test("an all-zero embedding, silence or a failed embedder, is like no voice at all")
    func cosineSimilarityOfZeroIsZero() {
        #expect(cosineSimilarity([0, 0, 0], [1, 0, 0]) == 0)
        #expect(cosineSimilarity([1, 0, 0], [0, 0, 0]) == 0)
    }

    @Test("generic labels are Hebrew, because that is what the caption screen shows")
    func hebrewLabels() {
        var clusterer = EmbeddingClusterer()
        let id = clusterer.assign(embedding: [1, 0, 0])
        #expect(clusterer.displayName(forClusterID: id) == "דובר 1")
        #expect(clusterer.displayName(forClusterID: nil) == "דובר לא ידוע")
    }

    @Test("renaming a profile relabels its clusters, and forgetting it returns them to a generic label")
    func renameAndForget() {
        var clusterer = EmbeddingClusterer()
        let avi = clusterer.enroll(name: "אבי", embedding: [1, 0, 0])
        let ruti = clusterer.enroll(name: "רותי", embedding: [0, 1, 0])
        clusterer.renameClusters(named: "אבי", to: "אביגדור")
        #expect(clusterer.displayName(forClusterID: avi) == "אביגדור")
        #expect(clusterer.displayName(forClusterID: ruti) == "רותי")

        clusterer.forgetName("אביגדור")
        #expect(clusterer.displayName(forClusterID: avi) == EmbeddingClusterer.genericName(number: 1))
        #expect(clusterer.displayName(forClusterID: ruti) == "רותי")
    }

    @Test("an enrolled voice moves only a little toward a noisy first live window")
    func enrolledReferenceIsHeavy() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.7)
        let id = clusterer.enroll(name: "סבתא", embedding: [1, 0, 0])
        let assigned = clusterer.assign(embedding: [0.8, 0.6, 0])
        #expect(assigned == id)
        let centroid = clusterer.clusters[0].centroid
        let weight = Float(EmbeddingClusterer.enrollmentWeight)
        #expect(abs(centroid[1] - 0.6 / (weight + 1)) < 0.0001)
        #expect(clusterer.clusters[0].sampleCount == EmbeddingClusterer.enrollmentWeight + 1)

        // A voice found live still starts at one sample.
        let live = clusterer.assign(embedding: [0, 0, 1])
        #expect(clusterer.clusters.first { $0.id == live }?.sampleCount == 1)
    }

    @Test("generic labels are in English when the app is")
    func englishLabels() {
        Localization.$override.withValue(.english) {
            var clusterer = EmbeddingClusterer()
            let id = clusterer.assign(embedding: [1, 0, 0])
            #expect(clusterer.displayName(forClusterID: id) == "Speaker 1")
            #expect(clusterer.displayName(forClusterID: nil) == "Unknown speaker")
            #expect(EmbeddingClusterer.genericName(number: 3) == "Speaker 3")
        }
    }
}

@Suite("EmbeddingClusterer numbering across conversations")
struct EmbeddingClustererConversationTests {
    @Test("past twelve unnamed voices, the one heard longest ago stops being listened for; named ones stay")
    func crowdedRoomRetiresOldestVoice() {
        func voice(_ index: Int) -> [Float] {
            var vector = [Float](repeating: 0, count: 16)
            vector[index] = 1
            return vector
        }
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.9)
        clusterer.enroll(name: "Savta", embedding: voice(15))
        let ids = (0..<12).map { clusterer.assign(embedding: voice($0)) }
        #expect(clusterer.assign(embedding: voice(0)) == ids[0])

        let thirteenth = clusterer.assign(embedding: voice(12))
        let unnamed = clusterer.clusters.filter { $0.name == nil }.map(\.id)
        #expect(unnamed.count == EmbeddingClusterer.activeUnnamedLimit)
        #expect(!unnamed.contains(ids[1]))
        #expect(unnamed.contains(ids[0]))
        #expect(unnamed.contains(thirteenth))
        #expect(clusterer.clusters.contains { $0.name == "Savta" })
        #expect(clusterer.displayName(forClusterID: ids[1]) == EmbeddingClusterer.genericName(number: 2))
    }

    @Test("forgetting one voice under a shared name leaves the other one named")
    func forgetOneOfTwoPrints() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.9)
        let good = clusterer.enroll(name: "Savta", embedding: [1, 0, 0])
        let wrong = clusterer.enroll(name: "Savta", embedding: [0, 1, 0])
        clusterer.forgetName(ofCluster: wrong)
        #expect(clusterer.clusters.first { $0.id == good }?.name == "Savta")
        #expect(clusterer.clusters.first { $0.id == wrong }?.name == nil)
        #expect(clusterer.assign(embedding: [0, 1, 0]) == wrong)
        #expect(clusterer.displayName(forClusterID: wrong) == EmbeddingClusterer.genericName(number: 1))
    }

    @Test("the first stranger is speaker 1 even with enrolled people ahead of them")
    func numberingSkipsEnrolled() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.9)
        clusterer.enroll(name: "Avi", embedding: [1, 0, 0])
        clusterer.enroll(name: "Ruti", embedding: [0, 1, 0])
        let stranger = clusterer.assign(embedding: [0, 0, 1])
        #expect(clusterer.displayName(forClusterID: stranger) == EmbeddingClusterer.genericName(number: 1))
    }

    @Test("a new conversation numbers voices from 1 again, old lines keep their labels, named voices carry on")
    func newConversation() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.9)
        let grandma = clusterer.enroll(name: "Savta", embedding: [1, 0, 0])
        let first = clusterer.assign(embedding: [0, 1, 0])
        let second = clusterer.assign(embedding: [0, 0, 1])
        #expect(clusterer.displayName(forClusterID: second) == EmbeddingClusterer.genericName(number: 2))

        clusterer.startNewConversation()
        #expect(clusterer.displayName(forClusterID: first) == EmbeddingClusterer.genericName(number: 1))
        #expect(clusterer.displayName(forClusterID: second) == EmbeddingClusterer.genericName(number: 2))

        // The same voice as before is a new speaker 1 in the new conversation.
        let again = clusterer.assign(embedding: [0, 0, 1])
        #expect(again != second)
        #expect(clusterer.displayName(forClusterID: again) == EmbeddingClusterer.genericName(number: 1))
        #expect(clusterer.assign(embedding: [0.99, 0.01, 0]) == grandma)
    }

    @Test("naming a speaker from an ended conversation makes them a voice listened for again")
    func nameRetired() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.9)
        let dana = clusterer.assign(embedding: [0, 1, 0])
        clusterer.startNewConversation()
        clusterer.nameCluster(id: dana, name: "Dana")
        #expect(clusterer.displayName(forClusterID: dana) == "Dana")
        #expect(clusterer.assign(embedding: [0.01, 0.99, 0]) == dana)
    }

    @Test("only so many ended voices are kept, and a line of an older one still shows its number")
    func retiredLimit() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.99)
        let oldest = clusterer.assign(embedding: [1, 0])
        clusterer.startNewConversation()
        for index in 0..<EmbeddingClusterer.retiredLimit {
            clusterer.assign(embedding: [Float(index + 2), 1])
            clusterer.startNewConversation()
        }
        #expect(clusterer.clusters.isEmpty)
        clusterer.nameCluster(id: oldest, name: "Dana")
        #expect(clusterer.clusters.isEmpty)
        #expect(clusterer.displayName(forClusterID: oldest) == EmbeddingClusterer.genericName(number: 1))
    }

    @Test("a television that never gives 90 quiet minutes still wraps its numbering back to 1 instead of climbing past 200")
    func continuousAudioWrapsNumbering() {
        func voice(_ index: Int) -> [Float] {
            var vector = [Float](repeating: 0, count: 221)
            vector[index] = 1
            return vector
        }
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.9)
        var numbers: [Int] = []
        for index in 0..<220 {
            let id = clusterer.assign(embedding: voice(index))
            numbers.append(clusterer.clusters.first { $0.id == id }!.number)
        }
        // Once the 200 oldest labels still on screen have aged out, the
        // 214th distinct voice reuses number 1 instead of becoming 214.
        #expect(numbers[213] == 1)
        #expect(numbers.max()! <= EmbeddingClusterer.activeUnnamedLimit + EmbeddingClusterer.retiredLimit + 1)
    }
}

@Suite("EmbeddingClusterer with bad input")
struct EmbeddingClustererBadInputTests {
    @Test("a voice print of another length never merges, even with the threshold at zero")
    func mismatchedLengths() {
        var clusterer = EmbeddingClusterer()
        clusterer.similarityThreshold = 0
        let old = clusterer.enroll(name: "שרה", embedding: [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        let live = clusterer.assign(embedding: [1, 0, 0])
        #expect(live != old)
        #expect(clusterer.clusters.count == 2)
    }
}

@Suite("AppSettings speaker threshold from a file")
struct AppSettingsThresholdDecodingTests {
    @Test("a threshold outside the slider's range is brought back to its nearest edge")
    func clamped() throws {
        func decode(_ value: String) throws -> Float {
            try JSONDecoder().decode(AppSettings.self, from: Data(#"{"speakerSimilarityThreshold":\#(value)}"#.utf8)).speakerSimilarityThreshold
        }
        #expect(try decode("0") == 0.2)
        #expect(try decode("-3") == 0.2)
        #expect(try decode("7") == 0.95)
        #expect(try decode("0.8") == 0.8)
    }

    @Test("an old file's untouched 0.75 becomes today's default; a choice made since is kept")
    func oldDefaultMigrates() throws {
        func decode(_ json: String) throws -> AppSettings {
            try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        }
        #expect(try decode(#"{"speakerSimilarityThreshold":0.75}"#).speakerSimilarityThreshold == AppSettings.default.speakerSimilarityThreshold)
        #expect(try decode(#"{"speakerSimilarityThreshold":0.6}"#).speakerSimilarityThreshold == 0.6)

        var chosen = AppSettings.default
        chosen.speakerSimilarityThreshold = 0.75
        let saved = try JSONEncoder().encode(chosen)
        #expect(try JSONDecoder().decode(AppSettings.self, from: saved).speakerSimilarityThreshold == 0.75)
    }
}

@Suite("EmbeddingClusterer doubtful windows")
struct EmbeddingClustererDoubtfulTests {
    /// A unit vector at the given cosine from [1, 0, 0].
    private func vector(cosine c: Float, side: Float = 1) -> [Float] {
        [c, side * (1 - c * c).squareRoot(), 0]
    }

    @Test("one voice with the odd bad window stays one speaker")
    func oneVoiceStaysOne() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.45)
        let first = clusterer.assign(embedding: [1, 0, 0])
        // Every other window is a poor one, at 0.30, on alternating sides so
        // no two of them agree with each other: twelve "speakers" before.
        for i in 0..<24 {
            let window = i.isMultiple(of: 2) ? vector(cosine: 0.30, side: 1) : [1, 0, 0]
            let sides: Float = (i / 2).isMultiple(of: 2) ? 1 : -1
            let id = clusterer.assign(embedding: i.isMultiple(of: 2) ? vector(cosine: 0.30, side: sides) : window)
            #expect(id == first)
        }
        #expect(clusterer.clusters.count == 1)
    }

    @Test("a voice that is clearly nobody so far opens a speaker at once")
    func clearlyDifferentIsImmediate() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.45)
        let first = clusterer.assign(embedding: [1, 0, 0])
        let second = clusterer.assign(embedding: [0, 1, 0])
        #expect(second != first)
        #expect(clusterer.clusters.count == 2)
    }

    @Test("two doubtful windows that agree with each other are a new speaker")
    func twoAgreeingWindowsOpenASpeaker() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.45)
        let first = clusterer.assign(embedding: [1, 0, 0])
        let doubtful = vector(cosine: 0.30)
        // The first is counted with the nearest voice, the second confirms it.
        #expect(clusterer.assign(embedding: doubtful) == first)
        let second = clusterer.assign(embedding: doubtful)
        #expect(second != first)
        #expect(clusterer.clusters.count == 2)
        // And it is a speaker from then on.
        #expect(clusterer.assign(embedding: doubtful) == second)
    }

    @Test("a good window in between drops the doubt")
    func goodWindowDropsTheDoubt() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.45)
        let first = clusterer.assign(embedding: [1, 0, 0])
        let doubtful = vector(cosine: 0.30)
        _ = clusterer.assign(embedding: doubtful)
        _ = clusterer.assign(embedding: [1, 0, 0])
        #expect(clusterer.assign(embedding: doubtful) == first)
        #expect(clusterer.clusters.count == 1)
    }

    @Test("a window well short of every voice still waits for a second one")
    func farWindowWaits() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.45)
        let first = clusterer.assign(embedding: [1, 0, 0])
        // A voice close to the phone scores this low often enough that
        // opening a speaker on it at once showed people who weren't there.
        #expect(clusterer.assign(embedding: vector(cosine: 0.15)) == first)
        #expect(clusterer.clusters.count == 1)
        #expect(clusterer.assign(embedding: vector(cosine: 0.15)) != first)
    }

    @Test("a window well short of a known person opens a speaker at once instead of taking their name")
    func farFromANamedVoiceIsImmediate() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.45)
        let grandma = clusterer.enroll(name: "סבתא", embedding: [1, 0, 0])
        let stranger = clusterer.assign(embedding: vector(cosine: 0.15))
        #expect(stranger != grandma)
        #expect(clusterer.displayName(forClusterID: stranger) == "דובר 1")
    }

    @Test("a loud window counts no more than a quiet one in a voice's average")
    func loudnessCarriesNoWeight() {
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.45)
        _ = clusterer.assign(embedding: [20, 0, 0])
        _ = clusterer.assign(embedding: [0.6, 0.8, 0])
        #expect(cosineSimilarity(clusterer.clusters[0].centroid, [0.8, 0.4, 0]) > 0.9999)

        var enrolled = EmbeddingClusterer(similarityThreshold: 0.45)
        _ = enrolled.enroll(name: "סבתא", embedding: [20, 0, 0])
        _ = enrolled.assign(embedding: [0.6, 0.8, 0])
        let weight = Float(EmbeddingClusterer.enrollmentWeight)
        #expect(abs(enrolled.clusters[0].centroid[0] - (weight + 0.6) / (weight + 1)) < 0.0001)
    }

    @Test("two voices on screen never share a speaker number after an old conversation ages out")
    func numbersStayUniqueAfterOldConversationEvicted() {
        func oneHot(_ index: Int) -> [Float] {
            var v = [Float](repeating: 0, count: 400)
            v[index] = 1
            return v
        }
        var clusterer = EmbeddingClusterer(similarityThreshold: 0.75)
        _ = clusterer.assign(embedding: oneHot(0))
        clusterer.startNewConversation()
        let steady = clusterer.assign(embedding: oneHot(1))
        var duplicated: [Int] = []
        for k in 2..<400 {
            _ = clusterer.assign(embedding: oneHot(k))
            _ = clusterer.assign(embedding: oneHot(1))
            let numbers = clusterer.clusters.filter { $0.name == nil }.map(\.number)
            if Set(numbers).count != numbers.count { duplicated = numbers.sorted(); break }
        }
        #expect(clusterer.clusters.contains { $0.id == steady })
        #expect(duplicated.isEmpty, "duplicate speaker numbers on screen: \(duplicated)")
    }

    @Test("saving a name for someone already talking names the live voice")
    func enrollNamesLiveUnnamedCluster() {
        var clusterer = EmbeddingClusterer()
        var live = 0
        for _ in 0..<8 { live = clusterer.assign(embedding: [1, 0.3, 0]) }
        let enrolled = clusterer.enroll(name: "Dana", embedding: [1, 0.5, 0])
        let next = clusterer.assign(embedding: [1, 0.3, 0])
        #expect(enrolled == live)
        #expect(next == live)
        #expect(clusterer.displayName(forClusterID: next) == "Dana")
        #expect(clusterer.clusters.count == 1)
    }

    @Test("enrolling someone already heard as an unnamed speaker names that voice instead of opening a rival")
    func enrollingNamesTheUnnamedVoiceAlreadyHeard() {
        var clusterer = EmbeddingClusterer()
        var heard = 0
        for _ in 0..<8 { heard = clusterer.assign(embedding: [1, 0.3, 0]) }
        let enrolled = clusterer.enroll(name: "Dana", embedding: [1, 0.5, 0])
        let next = clusterer.assign(embedding: [1, 0.4, 0])
        #expect(enrolled == heard)
        #expect(next == heard)
        #expect(clusterer.displayName(forClusterID: next) == "Dana")
        #expect(clusterer.clusters.count == 1)
    }

    @Test("a clearly different print still opens its own cluster")
    func enrollDifferentPrintOpensNew() {
        var clusterer = EmbeddingClusterer()
        let live = clusterer.assign(embedding: [1, 0.3, 0])
        let enrolled = clusterer.enroll(name: "Dana", embedding: [0, 0, 1])
        #expect(enrolled != live)
        #expect(clusterer.clusters.count == 2)
        #expect(clusterer.displayName(forClusterID: live) == "דובר 1")
    }

    @Test("a print of another length never adopts a live voice")
    func enrollMismatchedLengthOpensNew() {
        var clusterer = EmbeddingClusterer()
        let live = clusterer.assign(embedding: [1, 0.3, 0])
        let enrolled = clusterer.enroll(name: "Dana", embedding: [1, 0.3, 0, 0])
        #expect(enrolled != live)
        #expect(clusterer.clusters.count == 2)
    }

    @Test("a second print for a name does not take over a named cluster")
    func enrollDoesNotStealNamedCluster() {
        var clusterer = EmbeddingClusterer()
        let first = clusterer.enroll(name: "Dana", embedding: [1, 0.3, 0])
        let second = clusterer.enroll(name: "Dana", embedding: [1, 0.3, 0])
        #expect(first != second)
        #expect(clusterer.clusters.count == 2)
    }

    @Test("with two live voices only the closer one is named")
    func enrollNamesOnlyTheCloserVoice() {
        var clusterer = EmbeddingClusterer()
        let near = clusterer.assign(embedding: [1, 0.3, 0])
        let far = clusterer.assign(embedding: [0, 0.3, 1])
        let enrolled = clusterer.enroll(name: "Dana", embedding: [1, 0.4, 0])
        #expect(enrolled == near)
        #expect(clusterer.displayName(forClusterID: near) == "Dana")
        #expect(clusterer.displayName(forClusterID: far) == "דובר 2")
    }

    @Test("a chain of near-ties does not drift to a clearly weaker voice")
    func enrollNearTieChainKeepsStrongest() {
        var clusterer = EmbeddingClusterer()
        clusterer.newSpeakerMargin = 0
        func voice(_ similarity: Float, _ angle: Float) -> [Float] {
            let side = (1 - similarity * similarity).squareRoot()
            return [similarity, side * cos(angle), side * sin(angle), 0]
        }
        let strongest = clusterer.assign(embedding: voice(0.901, 0))
        let middle = clusterer.assign(embedding: voice(0.895, 2.0944))
        let weakest = clusterer.assign(embedding: voice(0.889, 4.1888))
        #expect(Set([strongest, middle, weakest]).count == 3)
        let enrolled = clusterer.enroll(name: "Dana", embedding: [1, 0, 0, 0])
        #expect(enrolled == middle)
        #expect(enrolled != weakest)
    }

    @Test("enrolling a voice nobody unnamed resembles still adds a cluster")
    func enrollingAStrangerAddsACluster() {
        var clusterer = EmbeddingClusterer()
        _ = clusterer.assign(embedding: [1, 0.3, 0])
        clusterer.enroll(name: "Dana", embedding: [0, 1, 0])
        #expect(clusterer.clusters.count == 2)
    }

    @Test("enrolling never merges into a cluster that already has a name")
    func enrollingNeverReusesANamedCluster() {
        var clusterer = EmbeddingClusterer()
        let first = clusterer.enroll(name: "Dana", embedding: [1, 0, 0])
        let second = clusterer.enroll(name: "Yossi", embedding: [1, 0, 0])
        #expect(first != second)
        #expect(clusterer.clusters.map(\.name) == ["Dana", "Yossi"])
    }

    @Test("enrolling a print of another length is not merged into a heard voice")
    func enrollingADifferentLengthPrintIsNotMerged() {
        var clusterer = EmbeddingClusterer()
        _ = clusterer.assign(embedding: [1, 0, 0])
        clusterer.enroll(name: "Dana", embedding: [1, 0])
        #expect(clusterer.clusters.count == 2)
        #expect(clusterer.clusters.first?.name == nil)
    }

    @Test("the names a save reads on another thread are each voice's name at that moment, and stay so as voices are named after")
    func displayNamesStayAsTheyWere() {
        var clusterer = EmbeddingClusterer()
        let first = clusterer.assign(embedding: [1, 0, 0, 0])
        clusterer.startNewConversation()
        let second = clusterer.assign(embedding: [0, 1, 0, 0])
        let third = clusterer.assign(embedding: [0, 0, 1, 0])
        clusterer.nameCluster(id: third, name: "Dana")
        let voices: [Int?] = [first, second, third, nil, 999]
        let before = voices.map { clusterer.displayName(forClusterID: $0) }
        let names = clusterer.displayNames()
        clusterer.nameCluster(id: second, name: "Avi")
        clusterer.forgetName("Dana")
        #expect(voices.map(names) == before)
        #expect(voices.map { clusterer.displayName(forClusterID: $0) } != before)
        #expect(Array(before[1...2]) == [before[0], "Dana"])
    }

    @Test("a window that opens a voice at the active limit says so even though the count stays the same")
    func openingAtTheLimitIsReported() {
        var clusterer = EmbeddingClusterer()
        let dimensions = EmbeddingClusterer.activeUnnamedLimit + 2
        func voice(_ index: Int) -> [Float] {
            (0..<dimensions).map { $0 == index ? 1 : 0 }
        }
        for index in 0..<EmbeddingClusterer.activeUnnamedLimit {
            clusterer.assign(embedding: voice(index))
            #expect(clusterer.lastWindowOpened)
        }
        clusterer.assign(embedding: voice(0))
        #expect(!clusterer.lastWindowOpened)
        let before = clusterer.clusters.count
        clusterer.assign(embedding: voice(EmbeddingClusterer.activeUnnamedLimit))
        #expect(clusterer.clusters.count == before)
        #expect(clusterer.lastWindowOpened)
    }
}
