import Foundation
import Testing
@testable import OzenKit

@Suite("Speaker split shared cases")
struct SpeakerClustersSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/speaker-clusters.json")

    private static func vector(_ value: Any?) -> [Float] {
        (value as! [NSNumber]).map(\.floatValue)
    }

    private static func stranger(_ index: Int) -> [Float] {
        var vector = [Float](repeating: 0, count: 300)
        vector[index] = 1
        return vector
    }

    @Test("the same voices are the same speakers, doubts and numbers as in the shared table")
    func sharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let cases = table["cases"] as! [[String: Any]]
        for item in cases {
            let note = item["note"] as! String
            var clusterer = EmbeddingClusterer(similarityThreshold: (item["threshold"] as? NSNumber)?.floatValue ?? 0.75)
            let expect = item["expect"] as! [String: Any]
            let wanted = expect["steps"] as! [[String: Any]]
            for (index, op) in (item["ops"] as! [[String: Any]]).enumerated() {
                let step = wanted[index]
                switch op["op"] as! String {
                case "assign":
                    let id = clusterer.assign(embedding: Self.vector(op["v"]))
                    #expect(id == step["id"] as! Int, "\(note): speaker at step \(index + 1)")
                    #expect(clusterer.lastWindowDoubtful == ((step["doubtful"] as! Int) == 1), "\(note): doubtful at step \(index + 1)")
                    #expect(clusterer.lastWindowOpenedByPair == ((step["pair"] as! Int) == 1), "\(note): pair at step \(index + 1)")
                    #expect(clusterer.lastWindowOpened == ((step["opened"] as! Int) == 1), "\(note): opened at step \(index + 1)")
                case "enroll":
                    let id = clusterer.enroll(name: op["name"] as! String, embedding: Self.vector(op["v"]))
                    #expect(id == step["id"] as! Int, "\(note): enrolled speaker at step \(index + 1)")
                case "name":
                    clusterer.nameCluster(id: op["id"] as! Int, name: op["name"] as! String)
                case "forgetName":
                    clusterer.forgetName(op["name"] as! String)
                case "strangers":
                    for index in 0..<(op["count"] as! Int) { clusterer.assign(embedding: Self.stranger(index)) }
                case "conversations":
                    for index in 0..<(op["count"] as! Int) {
                        clusterer.assign(embedding: Self.stranger(index))
                        clusterer.startNewConversation()
                    }
                case "linesCleared":
                    clusterer.startNewConversation()
                    clusterer.linesCleared()
                case "newConversation":
                    clusterer.startNewConversation()
                case let unknown:
                    Issue.record("\(note): no such op \(unknown)")
                }
            }
            let names = clusterer.displayNames()
            for want in expect["labels"] as? [[String: Any]] ?? [] {
                let id = want["id"] as! Int
                let label = (want["label"] as? NSNumber).map { EmbeddingClusterer.genericName(number: $0.intValue) }
                    ?? want["label"] as? String ?? EmbeddingClusterer.unknownSpeakerName
                #expect(clusterer.displayName(forClusterID: id) == label, "\(note): label of speaker \(id)")
                #expect(names(id) == label, "\(note): saved label of speaker \(id)")
            }
            guard let left = expect["clusters"] as? [[String: Any]] else { continue }
            #expect(clusterer.clusters.count == left.count, "\(note): speakers left")
            for (cluster, want) in zip(clusterer.clusters, left) {
                #expect(cluster.id == want["id"] as! Int, "\(note): id")
                #expect(cluster.number == want["number"] as! Int, "\(note): number of speaker \(cluster.id)")
                #expect(cluster.sampleCount == want["samples"] as! Int, "\(note): windows of speaker \(cluster.id)")
                #expect(cluster.name == want["name"] as? String, "\(note): name of speaker \(cluster.id)")
            }
        }
        #expect(cases.count >= 39)
    }
}
