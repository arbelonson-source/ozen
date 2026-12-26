import OzenKit
import Testing
@testable import Ozen

@MainActor
struct OnboardingModelStorageTests {
    @Test func resumedDownloadOnlyNeedsTheMissingFiles() {
        let resumed = OnboardingModelStorage(
            variant: "small", installed: false, onDiskBytes: 300_000_000, availableBytes: 500_000_000
        )
        #expect(resumed.shortfall == nil)
        Localization.$override.withValue(.english) {
            #expect(resumed.detail == "Download of 186\u{00A0}MB")
        }
    }

    @Test func remainingInstallStillReservesRoomForCompilation() {
        let compiling = OnboardingModelStorage(
            variant: "ozen-turbo-hebrew-a3-8bit", installed: false,
            onDiskBytes: 300_000_000, availableBytes: 1_500_000_000
        )
        #expect(compiling.shortfall == 172)
    }

    @Test func installedModelDoesNotAskForMoreSpace() {
        let installed = OnboardingModelStorage(
            variant: "small", installed: true, onDiskBytes: 0, availableBytes: 0
        )
        #expect(installed.shortfall == nil)
        Localization.$override.withValue(.english) {
            #expect(installed.detail == "Already on the phone")
        }
    }
}
