import Testing
@testable import OzenKit
import Foundation
import Observation

@Suite("CaptionPipeline alerts")
@MainActor
struct CaptionPipelineAlertTests {
    @Test("a keyword in a caption fires once per utterance and marks the segment")
    func keywordFiresOncePerUtterance() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא")]
        await pipeline.start(settings: settings)
        let id = UUID()

        engine.emit(token(id, "היום"))
        engine.emit(token(id, "היום לסבתא"))
        engine.emit(token(id, "היום לסבתא יש"))
        engine.emit(token(id, "היום לסבתא יש אורחים", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })

        #expect(pipeline.keywordHits.count == 1)
        #expect(pipeline.keywordHits.first?.match.matchedText == "לסבתא")
        #expect(pipeline.keywordHits.first?.segmentID == id)
        #expect(pipeline.keywordHitSegmentIDs == [id])

        let id2 = UUID()
        engine.emit(token(id2, "סבתא שוב"))
        #expect(await eventually { pipeline.keywordHits.count == 2 })
    }

    @Test("an evening of name alerts keeps the newest 50, in order")
    func keywordHitsAreCapped() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא")]
        await pipeline.start(settings: settings)

        let ids = (0...50).map { _ in UUID() }
        for (number, id) in ids.enumerated() {
            engine.emit(token(id, "סבתא \(number)", final: true))
        }
        #expect(await eventually { pipeline.keywordHits.last?.segmentID == ids.last })
        #expect(pipeline.keywordHits.map(\.segmentID) == Array(ids.dropFirst()))
    }

    @Test("a word the finished text takes back no longer marks the line")
    func keywordTakenBack() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא")]
        await pipeline.start(settings: settings)
        let id = UUID()

        engine.emit(token(id, "היום סבתא"))
        #expect(await eventually { pipeline.keywordHitSegmentIDs == [id] })
        engine.emit(token(id, "היום שבת אורחים", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })

        #expect(pipeline.keywordHitSegmentIDs.isEmpty)
    }

    @Test("a live guess cut off half way through a word sets off no alert; the finished line decides")
    func cutOffLiveWordNoAlert() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "טל")]
        await pipeline.start(settings: settings)
        let phone = UUID()

        engine.emit(token(phone, "כדי שכשנלחץ על הטל..."))
        #expect(await eventually { pipeline.segments.first?.text == "כדי שכשנלחץ על הטל..." })
        #expect(pipeline.keywordHits.isEmpty)
        #expect(pipeline.keywordHitSegmentIDs.isEmpty)
        engine.emit(token(phone, "כדי שכשנלחץ על הטלפון, אז הוא זז.", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.keywordHits.isEmpty)

        // Her name as the last word of a line still calls her once it's finished.
        let call = UUID()
        engine.emit(token(call, "בוא הנה טל..."))
        #expect(await eventually { pipeline.segments.last?.text == "בוא הנה טל..." })
        #expect(pipeline.keywordHits.isEmpty)
        engine.emit(token(call, "בוא הנה טל...", final: true))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        #expect(pipeline.keywordHits.first?.segmentID == call)
    }

    @Test("a word a live guess dropped and the finished text brought back marks the line again, without a second alert")
    func keywordBackInFinalText() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא")]
        await pipeline.start(settings: settings)
        let id = UUID()

        engine.emit(token(id, "שלום סבתא"))
        #expect(await eventually { pipeline.keywordHitSegmentIDs == [id] })
        engine.emit(token(id, "שלום סבתה"))
        #expect(await eventually { pipeline.keywordHitSegmentIDs.isEmpty })
        engine.emit(token(id, "שלום סבתא", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })

        #expect(pipeline.keywordHitSegmentIDs == [id])
        #expect(pipeline.keywordHits.count == 1)
    }

    @Test("a name cut off with an ellipsis and then completed buzzes once, on the completing update")
    func nameCutOffThenCompletedBuzzesOnce() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        await pipeline.start(settings: settings)
        let id = UUID()

        engine.emit(token(id, "Dan…"))
        #expect(await eventually { pipeline.segments.first?.text == "Dan…" })
        #expect(pipeline.keywordHits.isEmpty)
        engine.emit(token(id, "Dana"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        engine.emit(token(id, "Dana is here", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.keywordHits.count == 1)
    }

    @Test("a name that grows from Da to Dana buzzes once")
    func nameGrowingFromShortStubBuzzesOnce() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        await pipeline.start(settings: settings)
        let id = UUID()

        engine.emit(token(id, "Da"))
        #expect(await eventually { pipeline.segments.first?.text == "Da" })
        #expect(pipeline.keywordHits.isEmpty)
        engine.emit(token(id, "Dana"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        engine.emit(token(id, "Dana come", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.keywordHits.count == 1)
    }

    @Test("a name heard live and then the same finished line buzzes once in all")
    func liveNameThenFinishedLineBuzzesOnce() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        await pipeline.start(settings: settings)
        let id = UUID()

        engine.emit(token(id, "Dana"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        engine.emit(token(id, "Dana", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.keywordHits.count == 1)
    }

    @Test("a French line with the name after an elided article buzzes, so the caption language reaches the matcher")
    func elidedNameInFrenchBuzzes() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.languageCode = "fr"
        settings.keywordAlerts = [KeywordAlert(phrase: "Olga")]
        await pipeline.start(settings: settings)

        engine.emit(token(UUID(), "c'est le sac d'Olga"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
    }

    @Test("changing the keyword list takes effect without a restart, and clearing the transcript clears hits")
    func keywordListChanges() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        engine.emit(token(UUID(), "דנה הגיעה"))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.keywordHits.isEmpty)

        pipeline.setKeywordAlerts([KeywordAlert(phrase: "דנה")])
        engine.emit(token(UUID(), "ודנה יצאה"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 1)

        pipeline.clearTranscript()
        #expect(pipeline.keywordHits.isEmpty)
        #expect(pipeline.keywordHitSegmentIDs.isEmpty)
    }

    @Test("an alert whose word is changed while a sentence is still coming fires on the new word in that sentence")
    func editedAlertFiresOnPendingSentence() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let alert = KeywordAlert(phrase: "דנה")
        pipeline.setKeywordAlerts([alert])
        let sentence = UUID()
        engine.emit(token(sentence, "דנה הגיעה"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })

        var edited = alert
        edited.phrase = "רותי"
        pipeline.setKeywordAlerts([edited])
        engine.emit(token(sentence, "דנה הגיעה עם רותי"))
        #expect(await eventually { pipeline.keywordHits.count == 2 })
    }

    @Test("after the screen is cleared mid-sentence, the word said again in that sentence alerts again")
    func clearedSentenceAlertsAgain() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.setKeywordAlerts([KeywordAlert(phrase: "דנה")])
        let sentence = UUID()
        engine.emit(token(sentence, "דנה הגיעה"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(sentence, "דנה הגיעה ודנה יצאה"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
    }

    @Test("a keyword added while listening still alerts after captions start again on their own")
    func keywordAddedMidSessionSurvivesRestart() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.setKeywordAlerts([KeywordAlert(phrase: "דנה")])

        pipeline.pause()
        await pipeline.resume()
        #expect(await eventually { pipeline.phase.isListening })
        engine.emit(token(UUID(), "דנה הגיעה"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
    }

    @Test("a classifier that keeps failing is reported by the pipeline, which stops saying sound detection runs")
    func soundClassifierKeepsFailing() async {
        let detector = FlakySoundDetector(broken: false)
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.stats.soundDetectionRunning)
        #expect(!pipeline.soundAlertsNotWorking)

        detector.setBroken(true)
        for _ in 0..<8 { audio.push([Float](repeating: 0.1, count: 1_024)) }
        #expect(await eventually { pipeline.soundAlertsNotWorking })
        #expect(!pipeline.stats.soundDetectionRunning)
        #expect(pipeline.phase.isListening)
    }

    @Test("sound alerts are reported working again once the classifier works")
    func soundClassifierComesBack() async {
        let detector = FlakySoundDetector(broken: true)
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        for _ in 0..<8 { audio.push([Float](repeating: 0.1, count: 1_024)) }
        #expect(await eventually { pipeline.soundAlertsNotWorking })

        detector.setBroken(false)
        for _ in 0..<10 { audio.push([Float](repeating: 0.1, count: 1_024)) }
        #expect(await eventually { !pipeline.soundAlertsNotWorking })
        #expect(pipeline.stats.soundDetectionRunning)
    }

    @Test("turning sound alerts off takes the not-working report away, and a healthy classifier never raises it")
    func soundAlertsOffClearsTheReport() async {
        let healthy = FlakySoundDetector(broken: false)
        let (steady, steadyAudio, _) = makePipeline(soundDetector: healthy)
        defer { steady.stop() }
        await steady.start(settings: .default)
        for _ in 0..<8 { steadyAudio.push([Float](repeating: 0.1, count: 1_024)) }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!steady.soundAlertsNotWorking)
        #expect(steady.stats.soundDetectionRunning)

        let detector = FlakySoundDetector(broken: true)
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { pipeline.soundAlertsNotWorking })
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        #expect(!pipeline.soundAlertsNotWorking)
    }

    @Test("sounds-only listening that ended with the classifier failing does not carry that into what comes next")
    func soundsOnlyEndingClearsTheNotWorkingReport() async {
        let detector = ReportingSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.isListeningForSoundsOnly)
        detector.report(false, run: detector.runs - 1)
        #expect(await eventually { pipeline.soundAlertsNotWorking })
        #expect(!pipeline.stats.soundDetectionRunning)

        pipeline.systemInterruptionChanged(active: true)
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(!pipeline.soundAlertsNotWorking)

        pipeline.systemInterruptionChanged(active: false)
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
        #expect(!pipeline.soundAlertsNotWorking)
        #expect(pipeline.stats.soundDetectionRunning)
    }

    @Test("a report from the classifier of an earlier run is ignored, and the current run's is not")
    func reportFromAnOldRunIsIgnored() async {
        let detector = ReportingSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let old = detector.runs - 1
        pipeline.stop()
        await pipeline.start(settings: .default)
        #expect(detector.runs - 1 > old)

        detector.report(false, run: old)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!pipeline.soundAlertsNotWorking)
        #expect(pipeline.stats.soundDetectionRunning)

        detector.report(false, run: detector.runs - 1)
        #expect(await eventually { pipeline.soundAlertsNotWorking })
    }

    @Test("sound observations become alerts through the policy, and audio reaches the detector")
    func soundAlerts() async throws {
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 100))
        #expect(await eventually { pipeline.soundAlerts.count == 1 })
        #expect(pipeline.soundAlerts.first?.event.name == "צלצול בדלת")

        // Same sound inside the cooldown: no second banner.
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.95, timestamp: 105))
        detector.push(SoundObservation(identifier: "speech", confidence: 0.99, timestamp: 106))
        detector.push(SoundObservation(identifier: "cough", confidence: 0.2, timestamp: 107))
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.8, timestamp: 108))
        try #require(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(pipeline.soundAlerts.last?.event.identifier == "smoke_detector")

        pipeline.dismissSoundAlert(id: pipeline.soundAlerts[0].id)
        #expect(pipeline.soundAlerts.count == 1)
        pipeline.clearSoundAlerts()
        #expect(pipeline.soundAlerts.isEmpty)
    }

    @Test("the screen's alert is the strongest of one reading, and a dismissed banner doesn't bring back the one before")
    func screenSoundAlert() async throws {
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 100))
        detector.push(SoundObservation(identifier: "knock", confidence: 0.9, timestamp: 150))
        try #require(await eventually { pipeline.soundAlerts.count == 2 })
        let knock = pipeline.soundAlerts[1]
        pipeline.dismissSoundAlert(id: knock.id)
        #expect(pipeline.screenSoundAlert?.id == knock.id)

        // One reading of a smoke alarm that also scores as an alarm clock.
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 200))
        detector.push(SoundObservation(identifier: "alarm_clock", confidence: 0.7, timestamp: 200))
        #expect(await eventually { pipeline.soundAlerts.count == 3 })
        #expect(pipeline.screenSoundAlert?.event.identifier == "smoke_detector")

        // A weaker sound heard later is news again.
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 230))
        #expect(await eventually { pipeline.soundAlerts.count == 4 })
        #expect(pipeline.screenSoundAlert?.event.identifier == "door_bell")
    }

    @Test("two equally urgent sounds in one reading: the surer one stays on screen and only it is announced")
    func sameReadingEqualImportance() async {
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var announced: [String] = []
        pipeline.onSoundAlert = { announced.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        // An air raid siren the classifier also scores, less surely, as a
        // police siren: the banner must not end up naming the police.
        detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: 300))
        detector.push(SoundObservation(identifier: "police_siren", confidence: 0.88, timestamp: 300))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(pipeline.screenSoundAlert?.event.identifier == "civil_defense_siren")
        #expect(announced == ["civil_defense_siren"])
    }

    @Test("a banner shown again after a covering screen closes gets only the rest of its time")
    func bannerTimeLeft() async throws {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: clock.now))
        #expect(await eventually { pipeline.screenSoundAlert != nil })
        let siren = try #require(pipeline.screenSoundAlert)
        clock.advance(3)
        #expect(abs(pipeline.bannerSecondsLeft(for: siren) - (siren.bannerSeconds - 3)) < 0.01)
        clock.advance(60)
        #expect(pipeline.bannerSecondsLeft(for: siren) == 0)
    }

    @Test("a line keeps the scale of the model that wrote it: switching to the noise-trained model doesn't re-judge the lines before")
    func lineKeepsItsScorer() async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        let a3 = "ozen-turbo-hebrew-a3-8bit"
        let line = "נפגשים מחר בבוקר אצל הרופא"
        var ivrit = AppSettings.default
        ivrit.whisperModelVariant = "ivrit-large-v3-turbo-8bit"
        var noiseTrained = ivrit
        noiseTrained.whisperModelVariant = a3

        await pipeline.start(settings: ivrit)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: line, isFinal: true, timestamp: 100, confidence: 0.82))
        #expect(await eventually { pipeline.segments.count == 1 })
        await pipeline.restart(settings: noiseTrained)
        #expect(await eventually { pipeline.phase.isListening })
        engine.emit(TranscriptToken(utteranceID: UUID(), text: line, isFinal: true, timestamp: 110, confidence: 0.82))
        try #require(await eventually { pipeline.segments.count == 2 })

        #expect(CaptionConfidence.isUncertain(pipeline.segments[0], engine: .whisperKit, model: a3) == false)
        #expect(CaptionConfidence.isUncertain(pipeline.segments[1], engine: .whisperKit, model: a3))
        #expect(pipeline.segments.map(\.scoredBy) == [
            CaptionConfidence.Scorer(engine: .whisperKit, model: "ivrit-large-v3-turbo-8bit"),
            CaptionConfidence.Scorer(engine: .whisperKit, model: a3),
        ])
    }

    @Test("each saved line carries the language it was heard in when the spoken language changes mid-way")
    func lineKeepsItsLanguage() async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var hebrew = AppSettings.default
        hebrew.languageCode = "he"
        var english = hebrew
        english.languageCode = "en"

        await pipeline.start(settings: hebrew)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 100))
        #expect(await eventually { pipeline.segments.count == 1 })
        await pipeline.restart(settings: english)
        #expect(await eventually { pipeline.phase.isListening })
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Good morning", isFinal: true, timestamp: 110))
        #expect(await eventually { pipeline.segments.count == 2 })

        let record = TranscriptSessionRecord.make(
            from: pipeline.segments, speakerName: { _ in nil }, id: UUID(), startedAt: 100, endedAt: nil,
            engine: .whisperKit, modelVariant: nil, inputName: nil, languageCode: "he"
        )
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        let lines = try #require(object["segments"] as? [[String: Any]])
        #expect(lines.map { $0["languageCode"] as? String } == ["he", "en"])
    }

    @Test("a lesser sound heard during a siren's banner still buzzes and is read out, but the siren keeps the banner and the rest of its time")
    func lesserSoundLeavesTheBanner() async throws {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        var announced: [String] = []
        pipeline.onSoundAlert = { announced.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: clock.now))
        #expect(await eventually { pipeline.screenSoundAlert != nil })
        let siren = try #require(pipeline.screenSoundAlert)
        clock.advance(5)
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.95, timestamp: clock.now))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })

        #expect(announced == ["civil_defense_siren", "door_bell"])
        #expect(pipeline.screenSoundAlert?.event.identifier == "door_bell")
        #expect(abs(pipeline.bannerSecondsLeft(for: siren) - (siren.bannerSeconds - 5)) < 0.01)
        #expect(pipeline.currentBannerSoundAlert?.id == siren.id)
        clock.advance(siren.bannerSeconds)
        #expect(pipeline.currentBannerSoundAlert == nil)
    }

    @Test("a siren banner tapped away leaves the banner to the next sound, heard before or after the tap")
    func dismissedSirenLeavesTheBanner() async throws {
        for doorbellFirst in [false, true] {
            let clock = TestClock()
            let detector = FakeSoundDetector()
            let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
            defer { pipeline.stop() }
            await pipeline.start(settings: .default)
            audio.push([Float](repeating: 0.1, count: 1_024))
            #expect(await eventually { detector.chunksSeen == 1 })

            detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: clock.now))
            #expect(await eventually { pipeline.screenSoundAlert != nil })
            let siren = try #require(pipeline.screenSoundAlert)
            if !doorbellFirst { pipeline.dismissSoundAlert(id: siren.id) }
            clock.advance(2)
            detector.push(SoundObservation(identifier: "door_bell", confidence: 0.95, timestamp: clock.now))
            #expect(await eventually { pipeline.screenSoundAlert?.event.identifier == "door_bell" })
            let doorbell = try #require(pipeline.screenSoundAlert)
            if doorbellFirst { pipeline.dismissSoundAlert(id: siren.id) }
            clock.advance(1)

            #expect(pipeline.currentBannerSoundAlert?.id == doorbell.id, "doorbell first: \(doorbellFirst)")
            #expect(abs(pipeline.bannerSecondsLeft(for: doorbell) - (doorbell.bannerSeconds - 1)) < 0.01)
        }
    }

    @Test("an alert past its banner time, like one heard while the app was away, is no longer the current one to buzz, flash or read out")
    func staleAlertIsNotCurrent() async throws {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: clock.now))
        #expect(await eventually { pipeline.screenSoundAlert != nil })
        let bell = try #require(pipeline.screenSoundAlert)
        #expect(pipeline.currentScreenSoundAlert?.id == bell.id)
        clock.advance(bell.bannerSeconds - 1)
        #expect(pipeline.currentScreenSoundAlert?.id == bell.id)
        clock.advance(2)
        #expect(pipeline.screenSoundAlert?.id == bell.id)
        #expect(pipeline.currentScreenSoundAlert == nil)
    }

    @Test("a clock set back after an alert never makes its banner last longer than its own time")
    func bannerTimeLeftAfterClockSetBack() async throws {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: clock.now))
        #expect(await eventually { pipeline.screenSoundAlert != nil })
        let siren = try #require(pipeline.screenSoundAlert)
        clock.advance(-600)
        #expect(pipeline.bannerSecondsLeft(for: siren) <= siren.bannerSeconds)
    }

    @Test("while the phone vibrates for an alert, what the microphone hears of the buzz is not an alert")
    func ownVibrationIsNotAnAlert() async {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        let vibration = AlertVibration.pattern(for: .critical)
        pipeline.ignoreSounds(whileVibrating: vibration)
        detector.push(SoundObservation(identifier: "telephone_bell_ringing", confidence: 0.9, timestamp: clock.now))
        clock.advance(vibration.totalSeconds + 1)
        detector.push(SoundObservation(identifier: "alarm_clock", confidence: 0.9, timestamp: clock.now))
        // A real smoke alarm in the same moment is never taken for the buzz.
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: clock.now))
        #expect(await eventually { !pipeline.soundAlerts.isEmpty })
        #expect(pipeline.soundAlerts.map(\.event.identifier) == ["smoke_detector"])

        // The ignored ring started no cooldown: a real one right after counts.
        clock.advance(1)
        detector.push(SoundObservation(identifier: "telephone_bell_ringing", confidence: 0.9, timestamp: clock.now))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
    }

    @Test("a clock set back right after the phone vibrated doesn't keep ringing phones and knocks ignored until it catches up")
    func ownVibrationWindowSurvivesClockSetBack() async {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        pipeline.ignoreSounds(whileVibrating: AlertVibration.pattern(for: .critical))
        clock.advance(-3_600)
        detector.push(SoundObservation(identifier: "telephone_bell_ringing", confidence: 0.9, timestamp: clock.now))
        #expect(await eventually { pipeline.soundAlerts.map(\.event.identifier) == ["telephone_bell_ringing"] })
    }

    @Test("a second buzz while the first is still going ignores the late reports of both, not only the second")
    func overlappingVibrationsExtendTheWindow() async {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        let vibration = AlertVibration.pattern(for: .critical)
        let firstBuzz = clock.now
        pipeline.ignoreSounds(whileVibrating: vibration)
        clock.advance(vibration.totalSeconds / 2)
        pipeline.ignoreSounds(whileVibrating: vibration)
        // The classifier reports a little late: a reading of the first buzz
        // arrives after the second began, and one of the second after the
        // first one's own window would have closed.
        detector.push(SoundObservation(identifier: "telephone_bell_ringing", confidence: 0.9, timestamp: firstBuzz + 0.1))
        clock.advance(vibration.totalSeconds + 1)
        detector.push(SoundObservation(identifier: "knock", confidence: 0.9, timestamp: clock.now))
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: clock.now))
        #expect(await eventually { !pipeline.soundAlerts.isEmpty })
        #expect(pipeline.soundAlerts.map(\.event.identifier) == ["smoke_detector"])
    }

    @Test("an evening of sound alerts keeps the newest 30, in order")
    func soundAlertsAreCapped() async {
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        let times = (0...30).map { 100 + Double($0) * (SoundEventPolicy.defaultCooldownSeconds + 5) }
        for time in times {
            detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: time))
        }
        #expect(await eventually { pipeline.soundAlerts.last?.timestamp == times.last })
        #expect(pipeline.soundAlerts.map(\.timestamp) == Array(times.dropFirst()))
        #expect(pipeline.screenSoundAlert?.timestamp == times.last)
    }

    @Test("sound preferences from settings are applied at start")
    func soundPreferencesApplied() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.soundAlerts = SoundAlertPreferences(isEnabled: false)
        await pipeline.start(settings: settings)

        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 100))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(pipeline.soundAlerts.isEmpty)

        pipeline.soundPolicy.preferences.isEnabled = true
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 101))
        #expect(await eventually { pipeline.soundAlerts.count == 1 })
    }

    @Test("with sound alerts off the detector is given no sound, and turning them on gives it the sound again")
    func soundAlertsOffGiveTheDetectorNoSound() async {
        let engine = FakeEngine()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine], soundDetector: detector)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.soundAlerts = SoundAlertPreferences(isEnabled: false)
        await pipeline.start(settings: settings)

        audio.push([Float](repeating: 0.1, count: 1_024))
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { engine.chunksSeen == 2 })
        try? await Task.sleep(for: .milliseconds(200))
        #expect(detector.chunksSeen == 0)

        // A chunk still queued as the switch comes on goes through too.
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen >= 1 })
    }

    @Test("without a detector the pipeline still runs with two audio consumers")
    func noDetector() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { engine.chunksSeen == 1 })
        #expect(pipeline.phase == .listening)
        #expect(pipeline.soundAlerts.isEmpty)
    }
}

@Suite("CaptionPipeline alert hooks")
@MainActor
struct CaptionPipelineAlertHookTests {
    @Test func clearerBangReusesBanner() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var raised = 0
        pipeline.onSoundAlert = { _ in raised += 1 }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "gunshot_gunfire", confidence: 0.7, timestamp: 1000))
        #expect(await eventually { pipeline.bannerSoundAlert != nil })
        let id = pipeline.bannerSoundAlert?.id
        detector.push(SoundObservation(identifier: "gunshot_gunfire", confidence: 0.9, timestamp: 1001))
        #expect(await eventually { pipeline.bannerSoundAlert?.confidence == 0.9 })
        #expect(pipeline.bannerSoundAlert?.id == id)
        #expect(raised == 1)
    }

    @Test("a keyword heard in a line calls the hook once with the line")
    func keywordHook() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא")]
        var calls: [(Int, String)] = []
        pipeline.onKeywordHits = { hits, segment in calls.append((hits.count, segment.text)) }
        await pipeline.start(settings: settings)

        let id = UUID()
        engine.emit(token(id, "סבתא בואי"))
        engine.emit(token(id, "סבתא בואי לאכול", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(calls.count == 1)
        #expect(calls.first?.0 == 1)
        #expect(calls.first?.1 == "סבתא בואי")
    }

    @Test("a sound alert calls the hook")
    func soundHook() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var raised: [String] = []
        pipeline.onSoundAlert = { raised.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.95, timestamp: 1_000))
        #expect(await eventually { raised == ["door_bell"] })
    }

    @Test("a smoke alarm also scored as an alarm clock is one notification, not a second one naming the clock")
    func weakerLabelOfOneReadingNotForwarded() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var raised: [String] = []
        pipeline.onSoundAlert = { raised.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "alarm_clock", confidence: 0.7, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(raised == ["smoke_detector"])

        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 1_030))
        #expect(await eventually { raised == ["smoke_detector", "door_bell"] })
    }

    @Test("a different sound heard in the same reading is announced too, and its next window adds nothing")
    func differentSoundSameReadingAnnounced() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var raised: [String] = []
        pipeline.onSoundAlert = { raised.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(raised == ["smoke_detector", "door_bell"])
        #expect(pipeline.bannerSoundAlert?.event.identifier == "smoke_detector")

        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_001))
        detector.push(SoundObservation(identifier: "baby_crying", confidence: 0.9, timestamp: 1_040))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_040))
        #expect(await eventually { pipeline.soundAlerts.count == 4 })
        #expect(raised == ["smoke_detector", "door_bell", "baby_crying", "door_bell"])
    }

    @Test("a less important sound of one reading is announced but never takes the screen from the stronger one")
    func lesserSoundKeepsScreen() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var raised: [String] = []
        pipeline.onSoundAlert = { raised.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_000))
        #expect(await eventually { raised.count == 2 })
        #expect(pipeline.screenSoundAlert?.event.identifier == "smoke_detector")
        #expect(pipeline.bannerSoundAlert?.event.identifier == "smoke_detector")
    }

    @Test("a lookalike of any sound already taken from the reading is held back")
    func lookalikeOfAnyTakenHeldBack() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var raised: [String] = []
        pipeline.onSoundAlert = { raised.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "alarm_clock", confidence: 0.7, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 3 })
        #expect(raised == ["smoke_detector", "door_bell"])
    }

    @Test("a sound heard with a more important one gets its own cue; the one on screen does not")
    func secondSoundOfAReadingHasOwnCue() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 1 })
        #expect(pipeline.takeOwnCueSoundAlerts().isEmpty)
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(pipeline.screenSoundAlert?.event.identifier == "smoke_detector")
        #expect(pipeline.takeOwnCueSoundAlerts().map(\.event.identifier) == ["door_bell"])
        #expect(pipeline.takeOwnCueSoundAlerts().isEmpty)
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_001))
        detector.push(SoundObservation(identifier: "alarm_clock", confidence: 0.95, timestamp: 1_002))
        #expect(await eventually { pipeline.soundAlerts.last?.event.identifier == "alarm_clock" })
        #expect(pipeline.soundAlerts.count == 3)
        #expect(pipeline.takeOwnCueSoundAlerts().isEmpty)
    }

    @Test("a queued own cue older than a few seconds is dropped, a fresh one is cued once")
    func staleOwnCueDropped() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(pipeline.takeOwnCueSoundAlerts(at: 1_060).isEmpty)
        detector.push(SoundObservation(identifier: "baby_crying", confidence: 0.9, timestamp: 1_040))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_040))
        #expect(await eventually { pipeline.soundAlerts.count == 4 })
        #expect(pipeline.takeOwnCueSoundAlerts(at: 1_002).map(\.event.identifier) == ["door_bell"])
        #expect(pipeline.takeOwnCueSoundAlerts(at: 1_002).isEmpty)
    }

    @Test("own cues buzz once for the most important, and not while a pattern plays")
    func ownCueBuzzPick() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "baby_crying", confidence: 0.9, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 3 })
        let own = pipeline.takeOwnCueSoundAlerts()
        let top = own.map(\.event.importance).max()
        #expect(OwnCueBuzz.pick(from: own, mayBuzz: pipeline.mayBuzz)?.event.importance == top)
        #expect(OwnCueBuzz.pick(from: [], mayBuzz: pipeline.mayBuzz) == nil)
        #expect(!pipeline.isBuzzing)
        pipeline.ignoreSounds(whileVibrating: .pattern(for: .critical), importance: .critical)
        #expect(pipeline.isBuzzing)
        #expect(OwnCueBuzz.pick(from: own, mayBuzz: pipeline.mayBuzz) == nil)
    }

    @Test("a keyword, a speech-resumed hum or a sample buzz does not start while a critical pattern plays; a higher rank still does")
    func startBuzzSkipsWhileHigherRankPlays() {
        let clock = TestClock()
        let (pipeline, _, _) = makePipeline(now: { clock.now })
        let critical = AlertVibration.pattern(for: .critical)
        #expect(pipeline.startBuzz(critical, importance: .critical))
        clock.advance(1)
        #expect(!pipeline.startBuzz(.keyword))
        #expect(!pipeline.startBuzz(.speechResumed))
        #expect(!pipeline.startBuzz(.pattern(for: .high), importance: .high))
        #expect(!pipeline.startBuzz(critical, importance: .critical))
        clock.advance(critical.totalSeconds)
        #expect(pipeline.startBuzz(.keyword))
    }

    @Test("a wall clock set back during a critical pattern does not let a lower alert cut it")
    func startBuzzSurvivesWallClockSetBack() {
        let wall = TestClock()
        let uptime = TestClock()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in FakeEngine() },
            embedder: FakeEmbedder(),
            audioWatchdog: .disabled,
            now: { wall.now },
            buzzClock: { uptime.now }
        )
        let critical = AlertVibration.pattern(for: .critical)
        #expect(pipeline.startBuzz(critical, importance: .critical))
        uptime.advance(1)
        wall.advance(-3_600)
        #expect(!pipeline.startBuzz(.keyword))
        uptime.advance(critical.totalSeconds)
        #expect(pipeline.startBuzz(.keyword))
    }

    @Test("a critical alert replaces a running keyword buzz")
    func startBuzzCriticalReplacesKeyword() {
        let clock = TestClock()
        let (pipeline, _, _) = makePipeline(now: { clock.now })
        #expect(pipeline.startBuzz(.keyword))
        clock.advance(0.1)
        #expect(pipeline.startBuzz(.pattern(for: .critical), importance: .critical))
        clock.advance(0.1)
        #expect(!pipeline.startBuzz(.keyword))
    }

    @Test("a second sound just after a buzz ended is buzzed for; one queued in the future is not cued")
    func ownCueBuzzTailAndClockStep() async {
        let detector = FakeSoundDetector()
        let clock = TestClock()
        let (pipeline, _, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let pattern = AlertVibration.pattern(for: .critical)
        pipeline.ignoreSounds(whileVibrating: pattern, importance: .critical)
        clock.advance(pattern.totalSeconds - 0.1)
        #expect(pipeline.isBuzzing)
        clock.advance(1.1)
        #expect(!pipeline.isBuzzing)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_100))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_100))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        let own = pipeline.takeOwnCueSoundAlerts(at: clock.now)
        #expect(OwnCueBuzz.pick(from: own, mayBuzz: pipeline.mayBuzz)?.event.identifier == "door_bell")

        detector.push(SoundObservation(identifier: "baby_crying", confidence: 0.9, timestamp: 1_200))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_200))
        #expect(await eventually { pipeline.soundAlerts.count == 4 })
        #expect(pipeline.takeOwnCueSoundAlerts(at: clock.now - 3_600).isEmpty)
    }

    @Test("an air raid siren also scored as a police siren is one notification")
    func sirenLabelsOfOneReadingOneNotification() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var raised: [String] = []
        pipeline.onSoundAlert = { raised.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "police_siren", confidence: 0.9, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(raised == ["civil_defense_siren"])
    }
}

@Suite("CaptionPipeline sound detection status")
@MainActor
struct CaptionPipelineSoundStatusTests {
    @Test("the stats say when sound detection is running, and when the classifier stops on its own")
    func soundStatus() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        #expect(pipeline.stats.soundDetectionRunning == false)
        await pipeline.start(settings: .default)
        #expect(pipeline.stats.soundDetectionRunning)

        detector.finish()
        #expect(await eventually { pipeline.stats.soundDetectionRunning == false })
        #expect(pipeline.phase.isListening)
    }

    @Test("stopping captions marks sound detection as not running")
    func stopClears() async {
        let (pipeline, _, _) = makePipeline(soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.stop()
        #expect(pipeline.stats.soundDetectionRunning == false)
    }
}
