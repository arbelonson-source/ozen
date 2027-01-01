import Testing
@testable import OzenKit

@MainActor
struct DangerDeliveryTests {
    @Test func releasedDangerAlertsSurvive() async {
        let ids = ["gunshot_gunfire", "artillery_fire", "siren", "smoke_detector", "civil_defense_siren", "glass_breaking", "ambulance_siren", "screaming", "police_siren", "fire", "fire_engine_siren", "carbon_monoxide_alarm"]
        let scores = [0.29, 0.4, 0.59, 0.6, 0.79, 0.849, 0.85, 0.95]
        var seed = 490
        func draw(_ n: Int) -> Int {
            seed = seed * 48271 % 2147483647
            return seed % n
        }
        var failures = 0
        var expectedCount = 0
        var awayCount = 0
        // Android runs all 2048 rounds. Here each reading takes about a
        // millisecond on the main actor, ten times that on a small Linux
        // machine, and the other tests need it too.
        let (pipeline, _, _) = makePipeline()
        for round in 0..<256 {
            await Task.yield()
            pipeline.soundPolicy = SoundEventPolicy()
            var released = SoundEventPolicy()
            var oldNotes = BackgroundAlertPolicy()
            var newNotes = BackgroundAlertPolicy()
            var delivered: [SoundAlert] = []
            pipeline.onSoundAlert = { delivered.append($0) }
            let prefs = SoundAlertPreferences(mutedIdentifiers: [ids[draw(ids.count)]], sensitiveIdentifiers: [ids[draw(ids.count)]])
            released.preferences = prefs
            pipeline.soundPolicy.preferences = prefs
            let first = draw(2)
            let cooldown = SoundEventPolicy.defaultCooldownSeconds
            for offset in [0.0, 1, 1.5, 3, cooldown - 0.1, cooldown, cooldown + 1, 45] {
                let time = 1000 * Double(round + 1) + offset
                let active = draw(2) == 0
                let index = offset == 0 || offset == cooldown ? first : draw(ids.count)
                var raw = [(ids[index], scores[draw(scores.count)])]
                if draw(2) == 0 { raw.append((ids[(index + 1) % ids.count], scores[draw(scores.count)])) }
                raw.append((["engine", "door", "door_slam", "air_conditioner"][draw(4)], scores[draw(scores.count)]))
                let expected = raw.filter { ids.contains($0.0) && $0.1 >= 0.3 }.sorted { $0.1 > $1.1 }.compactMap {
                    released.evaluate(SoundObservation(identifier: $0.0, confidence: $0.1, timestamp: time))
                }
                delivered.removeAll()
                pipeline.handle(soundReading: SoundEventCatalog.matchingObservations(from: raw, minimumConfidence: 0.3, timestamp: time))
                let actual = delivered.filter { $0.event.importance == .critical }
                expectedCount += expected.count
                let before = expected.compactMap { oldNotes.notification(for: $0, appIsActive: active, now: time)?.identifier }
                awayCount += before.count
                let after = actual.compactMap { newNotes.notification(for: $0, appIsActive: active, now: time)?.identifier }
                if expected.map({ $0.event.identifier }) != actual.map({ $0.event.identifier }) ||
                    actual.contains(where: { $0.timestamp != time }) || before != after { failures += 1 }
            }
        }
        #expect(expectedCount == 1258)
        #expect(awayCount == 619)
        #expect(failures == 0)
    }
}
