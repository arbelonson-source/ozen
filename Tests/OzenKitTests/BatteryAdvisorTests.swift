import Testing
@testable import OzenKit

@Suite("BatteryAdvisor")
struct BatteryAdvisorTests {
    /// Feeds a sequence of readings and returns the warnings produced.
    private func run(_ readings: [(Float?, Bool)], advisor: inout BatteryAdvisor) -> [BatteryWarning?] {
        readings.map { advisor.update(level: $0.0, isPluggedIn: $0.1) }
    }

    @Test("a warned phone that is then plugged in has its notification withdrawn, under a shared identifier")
    func withdrawWhenPluggedIn() {
        var advisor = BatteryAdvisor()
        _ = advisor.update(level: 0.09, isPluggedIn: false)
        #expect(!advisor.shouldWithdraw)
        _ = advisor.update(level: 0.09, isPluggedIn: true)
        #expect(advisor.shouldWithdraw)
        #expect(BatteryWarning.notificationIdentifier == "battery")
        #expect(BatteryWarning.low(percent: 19).notificationContent.identifier == BatteryWarning.notificationIdentifier)
    }

    @Test("a draining phone gets one low warning and one critical warning, not one per percent")
    func drain() {
        var advisor = BatteryAdvisor()
        let levels: [Float] = [0.5, 0.25, 0.2, 0.19, 0.15, 0.11, 0.1, 0.09, 0.05]
        let warnings = run(levels.map { ($0, false) }, advisor: &advisor).compactMap { $0 }
        #expect(warnings == [.low(percent: 20), .critical(percent: 10)])
    }

    @Test("opening the app already at 8% goes straight to critical, with no stale low warning after")
    func startsCritical() {
        var advisor = BatteryAdvisor()
        let warnings = run([(0.08, false), (0.07, false), (0.06, false)], advisor: &advisor)
        #expect(warnings == [.critical(percent: 8), nil, nil])
    }

    @Test("charging silences warnings, and running down again after a charge warns again")
    func chargeCycle() {
        var advisor = BatteryAdvisor()
        _ = advisor.update(level: 0.18, isPluggedIn: false)
        #expect(advisor.update(level: 0.18, isPluggedIn: true) == nil)
        #expect(advisor.update(level: 0.6, isPluggedIn: true) == nil)
        #expect(advisor.update(level: 0.19, isPluggedIn: false) == .low(percent: 19))
    }

    @Test("a loose cable flickering at 9% doesn't send the urgent warning again with every flicker")
    func looseCable() {
        var advisor = BatteryAdvisor()
        let warnings = run([(0.09, false), (0.09, true), (0.09, false), (0.09, true), (0.08, false), (0.12, true), (0.1, false)], advisor: &advisor)
        #expect(warnings.compactMap { $0 } == [.critical(percent: 9)])
        #expect(advisor.update(level: 0.16, isPluggedIn: true) == nil)
        #expect(advisor.update(level: 0.1, isPluggedIn: false) == .critical(percent: 10))
    }

    @Test("a level flickering around the threshold doesn't nag")
    func hysteresis() {
        var advisor = BatteryAdvisor()
        let warnings = run([(0.2, false), (0.21, false), (0.2, false), (0.22, false), (0.19, false)], advisor: &advisor)
        #expect(warnings.compactMap { $0 } == [.low(percent: 20)])
        // Climbing clearly above the margin re-arms it.
        #expect(advisor.update(level: 0.3, isPluggedIn: false) == nil)
        #expect(advisor.update(level: 0.2, isPluggedIn: false) == .low(percent: 20))
    }

    @Test("Returning from a pause or spoken reply restores the current level without another alert")
    func resumeWarning() {
        var advisor = BatteryAdvisor()
        #expect(advisor.update(level: 0.10, isPluggedIn: false) == .critical(percent: 10))
        #expect(advisor.banner(watching: BatteryAdvisor.watches(.paused)) == nil)
        #expect(advisor.update(level: 0.08, isPluggedIn: false) == nil)
        #expect(advisor.banner(watching: BatteryAdvisor.watches(.listening)) == .critical(percent: 8))
        #expect(advisor.warningCount == 1)
    }

    @Test("Dismissal lasts across a pause until a fresh threshold is reached")
    func dismissedWarning() {
        var advisor = BatteryAdvisor()
        _ = advisor.update(level: 0.19, isPluggedIn: false)
        advisor.dismiss()
        #expect(advisor.update(level: 0.17, isPluggedIn: false) == nil)
        #expect(advisor.banner(watching: true) == nil)
        #expect(advisor.update(level: 0.10, isPluggedIn: false) == .critical(percent: 10))
        #expect(advisor.banner(watching: true) == .critical(percent: 10))
        advisor.dismiss()
        #expect(advisor.update(level: 0.09, isPluggedIn: false) == nil)
        #expect(advisor.banner(watching: true) == nil)
        #expect(advisor.warningCount == 2)
    }

    @Test("A resumed banner needs a known low reading off the charger")
    func resumedBatteryReading() {
        var advisor = BatteryAdvisor()
        _ = advisor.update(level: 0.20, isPluggedIn: false)
        let readings: [(Float?, Bool)] = [(nil, false), (0.19, true), (0.21, false)]
        for (level, charging) in readings {
            #expect(advisor.update(level: level, isPluggedIn: charging) == nil)
            #expect(advisor.banner(watching: true) == nil)
        }
        #expect(advisor.update(level: 0.18, isPluggedIn: false) == nil)
        #expect(advisor.banner(watching: true) == .low(percent: 18))
        #expect(advisor.warningCount == 1)
    }

    @Test("an unknown battery level never warns")
    func unknown() {
        var advisor = BatteryAdvisor()
        #expect(advisor.update(level: nil, isPluggedIn: false) == nil)
        #expect(advisor.update(level: -1, isPluggedIn: false) == nil)
    }

    @Test("the phone notification names the level; the 10% one replaces the 20% one and is urgent")
    func notification() {
        let low = BatteryWarning.low(percent: 20).notificationContent
        let critical = BatteryWarning.critical(percent: 9).notificationContent
        #expect(low.title == "הסוללה ב־20%")
        #expect(critical.title == "הסוללה ב־9%")
        #expect(low.identifier == critical.identifier)
        #expect(!low.isUrgent && critical.isUrgent)
        #expect(low.body != critical.body)
        #expect(critical.body.contains("עלול להיכבות"))
    }

    @Test("the phone notification is in English when the app is")
    func englishNotification() {
        Localization.$override.withValue(.english) {
            let low = BatteryWarning.low(percent: 20).notificationContent
            let critical = BatteryWarning.critical(percent: 9).notificationContent
            #expect(low.title == "Battery at 20%")
            #expect(critical.title == "Battery at 9%")
            #expect(low.body.contains("plugging in"))
            #expect(critical.body.contains("Plug it in"))
        }
    }

    @Test("the battery is watched from asking for captions until they are stopped or paused, retries between attempts included")
    func watchedPhases() {
        let failed = PipelinePhase.failed(PipelineFailure(kind: .engineUnavailable, detail: "the home computer is off"))
        let preparing = PipelinePhase.preparingEngine(EnginePreparationProgress(stage: .loadingModel))
        for phase in [PipelinePhase.requestingMicrophonePermission, preparing, .startingAudio, .listening, failed] {
            #expect(BatteryAdvisor.watches(phase), "\(phase)")
        }
        for phase in [PipelinePhase.idle, .paused] {
            #expect(!BatteryAdvisor.watches(phase), "\(phase)")
        }
    }
}
