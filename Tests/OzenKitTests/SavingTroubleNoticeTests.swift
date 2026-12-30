import Testing
@testable import OzenKit

@Suite("SavingTroubleNotice")
struct SavingTroubleNoticeTests {
    @Test("English title and detail")
    func englishWording() {
        Localization.$override.withValue(.english) {
            #expect(SavingTroubleNotice.title == "Saving on the phone failed")
            #expect(SavingTroubleNotice.detail.contains("iPhone Storage"))
        }
    }

    @Test("the storage menu in the notice names the device it is read on")
    func namesTheDevicesStorageMenu() {
        Localization.$override.withValue(.english) {
            #expect(SavingTroubleNotice.detail.contains("iPhone Storage"))
            DeviceWord.$override.withValue("iPad") {
                #expect(SavingTroubleNotice.detail.contains("iPad Storage"))
                #expect(!SavingTroubleNotice.detail.contains("iPhone"))
            }
        }
    }

    @Test("nothing to say while every save works")
    func quietWhileSaving() {
        var notice = SavingTroubleNotice()
        #expect(!notice.shouldShow)
        notice.update(settingsFailed: false, historyFailed: false)
        #expect(!notice.shouldShow)
        #expect(!notice.isFailing)
    }

    @Test("either kind of failed save shows it")
    func eitherFailureShows() {
        var settings = SavingTroubleNotice()
        settings.update(settingsFailed: true, historyFailed: false)
        #expect(settings.shouldShow)

        var history = SavingTroubleNotice()
        history.update(settingsFailed: false, historyFailed: true)
        #expect(history.shouldShow)
    }

    @Test("dismissed, it stays away while saving keeps failing")
    func dismissedStaysAway() {
        var notice = SavingTroubleNotice()
        notice.update(settingsFailed: false, historyFailed: true)
        notice.dismiss()
        #expect(!notice.shouldShow)
        notice.update(settingsFailed: true, historyFailed: true)
        #expect(!notice.shouldShow)
        #expect(notice.isFailing)
    }

    @Test("once saving works again, a new failure shows it again")
    func newFailureAfterRecoveryShows() {
        var notice = SavingTroubleNotice()
        notice.update(settingsFailed: true, historyFailed: false)
        notice.dismiss()
        notice.update(settingsFailed: false, historyFailed: false)
        #expect(!notice.shouldShow)
        notice.update(settingsFailed: false, historyFailed: true)
        #expect(notice.shouldShow)
    }

    @Test("settings that can't be saved because their file can't be read right now are not blamed on a full phone")
    func unreadableSettingsAreNotAFullPhone() {
        Localization.$override.withValue(.english) {
            var notice = SavingTroubleNotice()
            notice.update(settingsFailed: true, historyFailed: false, settingsUnreadable: true)
            #expect(notice.shouldShow)
            #expect(notice.shownDetail == SavingTroubleNotice.unreadableSettingsDetail)
            #expect(!notice.shownDetail.contains("full"))
            #expect(notice.shownDetail.contains("can’t read its saved settings"))

            notice.update(settingsFailed: true, historyFailed: false)
            #expect(notice.shownDetail == SavingTroubleNotice.detail)

            notice.update(settingsFailed: true, historyFailed: true, settingsUnreadable: true)
            #expect(notice.shownDetail == SavingTroubleNotice.detail)

            notice.update(settingsFailed: false, historyFailed: true, settingsUnreadable: true)
            #expect(notice.shownDetail == SavingTroubleNotice.detail)
        }
    }

    @Test("settings that can't be read show it before anything is saved, with that reason, until a save gets through")
    func unreadableSettingsShowBeforeAnySave() {
        Localization.$override.withValue(.english) {
            var notice = SavingTroubleNotice()
            notice.update(settingsFailed: false, historyFailed: false, settingsUnreadable: true)
            #expect(notice.isFailing)
            #expect(notice.shouldShow)
            #expect(notice.shownDetail == SavingTroubleNotice.unreadableSettingsDetail)

            notice.dismiss()
            notice.update(settingsFailed: true, historyFailed: false, settingsUnreadable: true)
            #expect(!notice.shouldShow)

            notice.update(settingsFailed: false, historyFailed: false)
            #expect(!notice.isFailing)
            notice.update(settingsFailed: false, historyFailed: false, settingsUnreadable: true)
            #expect(notice.shouldShow)

            notice.update(settingsFailed: false, historyFailed: true, settingsUnreadable: true)
            #expect(notice.shownDetail == SavingTroubleNotice.detail)
        }
    }

    @Test("what VoiceOver is told follows the reason on the banner while it stays up, and there is nothing to tell while it is away")
    func spokenFollowsTheShownReason() {
        Localization.$override.withValue(.english) {
            var notice = SavingTroubleNotice()
            #expect(notice.spoken == nil)

            notice.update(settingsFailed: true, historyFailed: false)
            let fullPhone = SavingTroubleNotice.title + ". " + SavingTroubleNotice.detail
            #expect(notice.spoken == fullPhone)

            notice.update(settingsFailed: true, historyFailed: false, settingsUnreadable: true)
            #expect(notice.spoken == SavingTroubleNotice.title + ". " + SavingTroubleNotice.unreadableSettingsDetail)

            notice.update(settingsFailed: true, historyFailed: false)
            #expect(notice.spoken == fullPhone)

            notice.dismiss()
            #expect(notice.spoken == nil)
        }
    }

    @Test("settings that can't be read, with no save refused yet, are not called a failed save, in English or Hebrew; once a save is refused the old title comes back")
    func unreadableSettingsHaveTheirOwnTitle() {
        Localization.$override.withValue(.english) {
            var notice = SavingTroubleNotice()
            notice.update(settingsFailed: false, historyFailed: false, settingsUnreadable: true)
            #expect(notice.spoken == "Saved settings can’t be read right now. " + SavingTroubleNotice.unreadableSettingsDetail)

            notice.update(settingsFailed: true, historyFailed: false, settingsUnreadable: true)
            #expect(notice.spoken == "Saving on the phone failed. " + SavingTroubleNotice.unreadableSettingsDetail)

            notice.update(settingsFailed: false, historyFailed: true, settingsUnreadable: true)
            #expect(notice.spoken == "Saving on the phone failed. " + SavingTroubleNotice.detail)
        }
        Localization.$override.withValue(.hebrew) {
            var notice = SavingTroubleNotice()
            notice.update(settingsFailed: false, historyFailed: false, settingsUnreadable: true)
            #expect(notice.spoken == "כרגע אי אפשר לקרוא את ההגדרות השמורות. " + SavingTroubleNotice.unreadableSettingsDetail)
        }
    }

    @Test("the banner's title is the one VoiceOver is told, for each reason")
    func shownTitleIsTheSpokenOne() {
        Localization.$override.withValue(.english) {
            var notice = SavingTroubleNotice()
            for (settingsFailed, historyFailed, unreadable) in [(false, false, true), (true, false, true), (true, false, false), (false, true, true)] {
                notice.update(settingsFailed: settingsFailed, historyFailed: historyFailed, settingsUnreadable: unreadable)
                #expect(notice.spoken == notice.shownTitle + ". " + notice.shownDetail)
            }
            notice.update(settingsFailed: false, historyFailed: false, settingsUnreadable: true)
            #expect(notice.shownTitle == SavingTroubleNotice.unreadableSettingsTitle)
        }
    }

    @Test("Dismissing a settings reset keeps later saving alerts visible")
    func resetNotice() {
        Localization.$override.withValue(.english) {
            var notice = SavingTroubleNotice()
            notice.update(settingsFailed: false, historyFailed: false, settingsWereReset: true)
            #expect(notice.shouldShow)
            #expect(!notice.isFailing)
            #expect(notice.spoken == "Settings were reset. Ozen couldn’t open your saved settings. Check voices and alerts. Hidden voices may appear in captions again.")

            notice.update(settingsFailed: true, historyFailed: false, settingsWereReset: true)
            #expect(notice.shownTitle == SavingTroubleNotice.title)
            #expect(notice.shownDetail == SavingTroubleNotice.detail)
            notice.update(settingsFailed: false, historyFailed: false, settingsUnreadable: true, settingsWereReset: true)
            #expect(notice.shownTitle == SavingTroubleNotice.unreadableSettingsTitle)
            #expect(notice.shownDetail == SavingTroubleNotice.unreadableSettingsDetail)
            notice.dismiss()
            #expect(!notice.shouldShow)

            notice.update(settingsFailed: false, historyFailed: false, settingsWereReset: true)
            #expect(notice.shouldShow)
            #expect(notice.shownTitle == SavingTroubleNotice.resetTitle)
            notice.dismiss()
            #expect(!notice.shouldShow)
            notice.update(settingsFailed: false, historyFailed: false, settingsWereReset: true)
            #expect(!notice.shouldShow)

            notice.update(settingsFailed: false, historyFailed: true, settingsWereReset: true)
            #expect(notice.shouldShow)
            #expect(notice.shownTitle == SavingTroubleNotice.title)
            notice.update(settingsFailed: false, historyFailed: false, settingsWereReset: true)
            #expect(!notice.shouldShow)
        }
        Localization.$override.withValue(.hebrew) {
            #expect(SavingTroubleNotice.resetTitle == "ההגדרות אופסו")
            #expect(SavingTroubleNotice.resetDetail == "לא ניתן היה לפתוח את ההגדרות השמורות. כדאי לבדוק את הקולות וההתראות. ייתכן ששוב יופיעו כתוביות של קולות שהוסתרו.")
        }
    }

    @Test("the reason for settings that can't be read is said in Hebrew too")
    func unreadableSettingsInHebrew() {
        Localization.$override.withValue(.hebrew) {
            #expect(SavingTroubleNotice.unreadableSettingsDetail.contains("לקרוא"))
            #expect(SavingTroubleNotice.unreadableSettingsDetail != SavingTroubleNotice.detail)
        }
    }
}
