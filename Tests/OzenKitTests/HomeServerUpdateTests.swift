import Foundation
import Testing
@testable import OzenKit

@Suite("A home computer with an out-of-date Ozen")
struct HomeServerUpdateTests {
    @Test("no release at all is a server from before it said one, so out of date")
    func missingIsOld() {
        #expect(HomeServerRelease.isOutOfDate(nil))
        #expect(HomeServerRelease.isOutOfDate(""))
        #expect(HomeServerRelease.isOutOfDate("  "))
    }

    @Test("only a release older than the one this app needs is out of date")
    func compares() {
        for old in ["v0.3.128", "v0.4.128", "0.4.1", "v0.4.128-40-g1a2b3c4"] {
            #expect(HomeServerRelease.isOutOfDate(old), "\(old)")
        }
        for current in [HomeServerRelease.oldestCurrent, "v0.4.129-3-g1a2b3c4", "v0.4.130", "v0.5.0", "v1.0.0", "v0.10.0"] {
            #expect(!HomeServerRelease.isOutOfDate(current), "\(current)")
        }
    }

    @Test("a build with no release number to compare is left alone")
    func unknownIsNotJudged() {
        for unknown in ["dev", "1a2b3c4", "v0.4", "v0.x.1", "v99999999999999999999.0.0"] {
            #expect(!HomeServerRelease.isOutOfDate(unknown), "\(unknown)")
        }
    }

    @Test("the notice shows for the computer that answered, while it is the one captions come from")
    func shows() {
        var notice = HomeServerUpdateNotice()
        #expect(!notice.isOutOfDate(address: "10.0.0.5"))
        notice.heard(address: "10.0.0.5", release: nil)
        #expect(notice.isOutOfDate(address: "10.0.0.5"))
        #expect(notice.showsBanner(engine: .homeServer, address: "10.0.0.5"))
        #expect(!notice.showsBanner(engine: .whisperKit, address: "10.0.0.5"))
        #expect(!notice.showsBanner(engine: .homeServer, address: "10.0.0.9"))
    }

    @Test("running the setup again takes the notice down at the next answer")
    func clears() {
        var notice = HomeServerUpdateNotice()
        notice.heard(address: "10.0.0.5", release: nil)
        notice.heard(address: "10.0.0.5", release: HomeServerRelease.oldestCurrent)
        #expect(!notice.isOutOfDate(address: "10.0.0.5"))
        #expect(!notice.showsBanner(engine: .homeServer, address: "10.0.0.5"))
    }

    @Test("it is read out once, not again at every reconnect")
    func announcedOnce() {
        var notice = HomeServerUpdateNotice()
        let beforeAnyAnswer = notice.claimAnnouncement(address: "10.0.0.5")
        notice.heard(address: "10.0.0.5", release: nil)
        let first = notice.claimAnnouncement(address: "10.0.0.5")
        notice.heard(address: "10.0.0.5", release: nil)
        let afterReconnect = notice.claimAnnouncement(address: "10.0.0.5")
        #expect(!beforeAnyAnswer)
        #expect(first)
        #expect(!afterReconnect)
    }

    @Test("behind Settings the banner stays quiet and keeps its turn")
    func quietBehindSettings() {
        var notice = HomeServerUpdateNotice()
        notice.heard(address: "10.0.0.5", release: nil)
        let behindSettings = notice.claimAnnouncement(address: "10.0.0.5", behindSettings: true)
        let afterClosing = notice.claimAnnouncement(address: "10.0.0.5")
        #expect(!behindSettings)
        #expect(afterClosing)
    }

    @Test("closing the banner keeps it closed through reconnects, and Settings still says it")
    func dismissed() {
        var notice = HomeServerUpdateNotice()
        notice.heard(address: "10.0.0.5", release: "v0.1.0")
        notice.dismiss(address: "10.0.0.5")
        notice.heard(address: "10.0.0.5", release: "v0.1.0")
        #expect(!notice.showsBanner(engine: .homeServer, address: "10.0.0.5"))
        #expect(notice.isOutOfDate(address: "10.0.0.5"))
        notice.heard(address: "10.0.0.5", release: "v9.0.0")
        notice.heard(address: "10.0.0.5", release: "v0.1.0")
        #expect(notice.showsBanner(engine: .homeServer, address: "10.0.0.5"))
    }

    @Test("the words say what to do and who to ask, and Help opens the updating steps")
    func words() {
        #expect(HomeServerUpdateNotice.title(in: .english) == "Your home computer’s Ozen is out of date. Download the setup again and run it.")
        #expect(HomeServerUpdateNotice.detail(in: .english) == "If someone else set it up, ask them. On Linux, get the newer files first.")
        #expect(HomeServerUpdateNotice.helpURL.absoluteString == "https://github.com/arbelonson-source/ozen/blob/master/docs/home-computer.md#keeping-it-updated")
        for language in UILanguage.allCases where language != .english {
            #expect(HomeServerUpdateNotice.title(in: language) != HomeServerUpdateNotice.title(in: .english), "\(language)")
            #expect(HomeServerUpdateNotice.detail(in: language) != HomeServerUpdateNotice.detail(in: .english), "\(language)")
            #expect(HomeServerUpdateNotice.helpButton(in: language) != HomeServerUpdateNotice.helpButton(in: .english), "\(language)")
        }
    }
}
