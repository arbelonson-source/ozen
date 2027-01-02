import Testing
@testable import OzenKit

@Suite("NightAlertsChecklist")
struct NightAlertsChecklistTests {
    @Test("notifications on the Lock Screen with sound are ready regardless of banners")
    func allowed() {
        for authorization in [NightAlertsChecklist.Authorization.authorized, .ephemeral] {
            for alerts in [NightAlertsChecklist.Setting.enabled, .disabled, .notSupported] {
                #expect(NightAlertsChecklist.notificationsAllowed(authorization: authorization, alerts: alerts))
                #expect(NightAlertsChecklist.summary(authorization: authorization, alerts: alerts) == .allSet)
            }
        }
    }

    @Test("notifications refused or never asked for are not done and read Check notifications")
    func notAllowed() {
        for authorization in [NightAlertsChecklist.Authorization.denied, .notDetermined] {
            #expect(!NightAlertsChecklist.notificationsAllowed(authorization: authorization, alerts: .enabled))
            #expect(NightAlertsChecklist.summary(authorization: authorization, alerts: .enabled) == .checkNotifications)
        }
    }

    @Test("turning banners off does not hide a locked phone’s alerts or restore their sound")
    func bannersOff() {
        #expect(NightAlertsChecklist.notifications(authorization: .authorized, alerts: .disabled, lockScreen: .enabled) == .allowed)
        #expect(NightAlertsChecklist.notifications(authorization: .authorized, alerts: .disabled, lockScreen: .enabled, sound: .disabled) == .quiet)
        #expect(NightAlertsChecklist.summary(authorization: .authorized, alerts: .disabled, lockScreen: .enabled, sound: .disabled) == .checkNotifications)
        #expect(NightAlertsChecklist.notifications(authorization: .authorized, alerts: .disabled, lockScreen: .disabled) == .hidden)
    }

    @Test("never asked reads as not asked yet and refused reads as turned off")
    func notificationsState() {
        #expect(NightAlertsChecklist.notifications(authorization: .notDetermined, alerts: .notSupported) == .notAsked)
        #expect(NightAlertsChecklist.notifications(authorization: .notDetermined, alerts: .enabled) == .notAsked)
        #expect(NightAlertsChecklist.notifications(authorization: .denied, alerts: .enabled) == .off)
        #expect(NightAlertsChecklist.notifications(authorization: .denied, alerts: .disabled) == .off)
        #expect(NightAlertsChecklist.notifications(authorization: .authorized, alerts: .enabled) == .allowed)
    }

    @Test("Notification Center alone does not make alerts ready for the night")
    func provisional() {
        for alerts in [NightAlertsChecklist.Setting.enabled, .disabled, .notSupported] {
            #expect(!NightAlertsChecklist.notificationsAllowed(authorization: .provisional, alerts: alerts))
            #expect(NightAlertsChecklist.notifications(authorization: .provisional, alerts: alerts) == .provisional)
            #expect(NightAlertsChecklist.summary(authorization: .provisional, alerts: alerts) == .checkNotifications)
        }
        #expect(NightAlertsChecklist.notifications(authorization: .provisional, alerts: .enabled, ozenAlerts: false) == .offInOzen)
    }

    @Test("notifications hidden on the lock screen cannot reach a locked phone, and say so apart from turned off")
    func lockScreenOff() {
        #expect(!NightAlertsChecklist.notificationsAllowed(authorization: .authorized, alerts: .enabled, lockScreen: .disabled))
        #expect(NightAlertsChecklist.summary(authorization: .authorized, alerts: .enabled, lockScreen: .disabled) == .checkNotifications)
        #expect(NightAlertsChecklist.notifications(authorization: .authorized, alerts: .enabled, lockScreen: .disabled) == .hiddenWhenLocked)
        #expect(NightAlertsChecklist.notifications(authorization: .denied, alerts: .enabled, lockScreen: .disabled) == .off)
        #expect(NightAlertsChecklist.notifications(authorization: .authorized, alerts: .enabled, lockScreen: .notSupported) == .hiddenWhenLocked)
    }

    @Test("notifications without sound or vibration are not All set, and say so apart from hidden and turned off")
    func quiet() {
        #expect(NightAlertsChecklist.notifications(authorization: .authorized, alerts: .enabled, sound: .disabled) == .quiet)
        #expect(NightAlertsChecklist.summary(authorization: .authorized, alerts: .enabled, sound: .disabled) == .checkNotifications)
        #expect(NightAlertsChecklist.notifications(authorization: .authorized, alerts: .enabled, sound: .notSupported) == .quiet)
        #expect(NightAlertsChecklist.notifications(authorization: .authorized, alerts: .enabled, lockScreen: .disabled, sound: .disabled) == .quietUnlockedOnly)
        #expect(NightAlertsChecklist.notifications(authorization: .denied, alerts: .enabled, sound: .disabled) == .off)
        #expect(NightAlertsChecklist.notifications(authorization: .authorized, alerts: .enabled, sound: .disabled, ozenAlerts: false) == .offInOzen)
    }

    @Test("Ozen's own alert on the phone turned off is not All set, even with every phone setting allowed")
    func ozenAlertsOff() {
        #expect(NightAlertsChecklist.notifications(authorization: .authorized, alerts: .enabled, ozenAlerts: false) == .offInOzen)
        #expect(NightAlertsChecklist.notifications(authorization: .notDetermined, alerts: .enabled, ozenAlerts: false) == .offInOzen)
        #expect(NightAlertsChecklist.summary(authorization: .authorized, alerts: .enabled, ozenAlerts: false) == .checkNotifications)
        #expect(NightAlertsChecklist.summary(authorization: .authorized, alerts: .enabled, ozenAlerts: true) == .allSet)
    }

    @Test func mutedDanger() {
        Localization.$override.withValue(.english) {
            var sounds = SoundAlertPreferences(mutedIdentifiers: ["smoke_detector"])
            func ready() -> Bool {
                NightAlertsChecklist.summary(authorization: .authorized, alerts: .enabled, sounds: sounds) == .allSet
            }
            #expect(!ready())
            let summary = NightAlertsChecklist.summary(authorization: .authorized, alerts: .enabled, sounds: sounds)
            #expect(summary == .checkSounds("Alerts are off for: Smoke detector"))
            sounds.setMuted("smoke_detector", false)
            #expect(ready())
            sounds.setMuted("fire", true)
            #expect(!ready())
            sounds.setMuted("fire", false)
            sounds.setMuted("door_bell", true)
            #expect(ready())
            sounds.setMuted("fire", true)
            sounds.isEnabled = false
            #expect(NightAlertsChecklist.warning(sounds) == "Sound alerts are off.")
            sounds.isEnabled = true
            #expect(NightAlertsChecklist.warning(sounds) == "Alerts are off for: Fire")
            sounds.isEnabled = false
            #expect(!ready())
        }
    }

    @Test func localizedCatalog() {
        func smoke(_ language: UILanguage) -> String? {
            Localization.$override.withValue(language) { SoundEventCatalog.event(for: "smoke_detector")?.name }
        }
        #expect(smoke(.english) == "Smoke detector")
        #expect(smoke(.hebrew) == "גלאי עשן")
        #expect(smoke(.english) == "Smoke detector")
        let first = SoundEventCatalog.events
        let reused = first.withUnsafeBufferPointer { a in
            SoundEventCatalog.events.withUnsafeBufferPointer { b in a.baseAddress == b.baseAddress }
        }
        #expect(reused)
    }
}
